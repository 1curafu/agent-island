import Foundation
import System

/// Everything the bridge does between the agent's event and the text for its stdout.
///
/// The one rule: whatever goes wrong here allows nothing. Every early return is the agent's own prompt.
public enum BridgeRunner {
    /// Hooks are installed with a timeout of 600 s, and we have to be done before it, also on a very busy Mac.
    public static let defaultDeadline = Duration.seconds(570)

    /// - Returns: what to print, `nil` for nothing.
    public static func run(arguments: [String], input: FileDescriptor, output: FileDescriptor) -> String? {
        let start = ContinuousClock.now
        let options = Options(arguments)
        // Claude Code and Codex refuse this as invalid and ask themselves; Antigravity needs it.
        guard let agent = options.agent else { return HookReply.antigravityFailSafe }

        guard let json = try? readToEnd(input, deadline: start + min(options.deadline, .seconds(5))),
              let event = try? HookEvent(agent: agent, json: json) else {
            return HookReply.failSafe(for: agent)
        }

        let origin = Origin.current(for: event)
        // Our variables tell of the program that called us, not of a window that was found in another way.
        let calledOverSSH = origin.parentPIDs.first == getppid() && getenv("SSH_CONNECTION") != nil
        if event.isPermissionRequest, asksItself(agent, from: origin, calledOverSSH: calledOverSSH, processes: RunningProcess.all()) {
            return HookReply.failSafe(for: agent)
        }
        let message = BridgeMessage(
            id: UUID(), agent: agent, event: event.name, needsReply: event.isPermissionRequest,
            payload: event.payload, origin: origin, files: event.isPermissionRequest ? FileFacts.gather(for: event) : nil
        )
        guard event.isPermissionRequest else {
            try? send(message, to: options.socketPath, deadline: .now + .milliseconds(300)).close()
            return nil
        }
        let decision = try? ask(message, options: options, deadline: start + options.deadline, output: output)
        return HookReply.output(for: event, decision: decision ?? .deferToAgent)
    }

    /// Over SSH you sit at another computer, and an agent that waits for us without a word would only seem to hang.
    static func asksItself(
        _ agent: AgentKind, from origin: Origin, calledOverSSH: Bool, processes: @autoclosure () -> [RunningProcess]
    ) -> Bool {
        !agent.asksMeanwhile && RunningProcess.isElsewhere(origin.parentPIDs, calledOverSSH: calledOverSSH, in: processes())
    }

    /// The app has two seconds to take the request and until the deadline to answer it.
    private static func ask(
        _ message: BridgeMessage, options: Options, deadline: ContinuousClock.Instant, output: FileDescriptor
    ) throws -> HookDecision {
        let handshake = min(ContinuousClock.now + .seconds(2), deadline)
        let app = try send(message, to: options.socketPath, deadline: handshake)
        defer { try? app.close() }
        var lines = LineReader(app, maxBytes: Wire.maxLineBytes)

        guard let first = try lines.next(deadline: handshake),
              try Wire.decode(AppMessage.self, from: first) == .accepted(id: message.id) else { return .deferToAgent }

        // When the agent is killed nobody reads our output: hang up, and the panel closes.
        let reader = isPipeOrSocket(output) ? output : nil
        guard let second = try lines.next(deadline: deadline, whileOpen: reader),
              case .decision(message.id, let decision) = try Wire.decode(AppMessage.self, from: second) else { return .deferToAgent }
        return decision
    }

    private static func send(
        _ message: BridgeMessage, to path: String, deadline: ContinuousClock.Instant
    ) throws -> FileDescriptor {
        let line = try Wire.encode(message)
        guard line.count <= Wire.maxLineBytes else { throw SocketError.lineTooLong }
        let app = try UnixSocket.connect(path: path)
        do {
            try UnixSocket.write(line, to: app, deadline: deadline)
            return app
        } catch {
            try? app.close()
            throw error
        }
    }

    private static func readToEnd(_ input: FileDescriptor, deadline: ContinuousClock.Instant) throws -> Data {
        var json = Data()
        while json.count <= Wire.maxLineBytes {
            try UnixSocket.wait(for: POLLIN, on: input, deadline: deadline)
            guard let chunk = try input.readAvailable() else { continue }
            if chunk.isEmpty { return json }
            json.append(chunk)
        }
        throw SocketError.lineTooLong
    }
}

/// Only arguments, never the environment: a project can set the environment its agent runs in.
private struct Options {
    var agent: AgentKind?
    var socketPath = Wire.socketPath
    var deadline = BridgeRunner.defaultDeadline

    init(_ arguments: [String]) {
        var rest = arguments[...]
        while let name = rest.popFirst() {
            switch name {
            case "--agent":
                agent = rest.popFirst().flatMap(AgentKind.init)
            case "--socket":
                socketPath = rest.popFirst() ?? socketPath
            case "--deadline":
                if let seconds = rest.popFirst().flatMap(Double.init), (0...86_400).contains(seconds) {
                    deadline = .seconds(seconds)
                }
            default:
                break
            }
        }
    }
}

extension Origin {
    static func current(for event: HookEvent) -> Origin {
        let environment = ProcessInfo.processInfo.environment
        var parents: [Int32] = []
        var process = getppid()
        while process > 1, parents.count < 16 {
            parents.append(process)
            guard let next = parent(of: process) else { break }
            process = next
        }
        let origin = Origin(
            termProgram: environment["TERM_PROGRAM"], bundleIdentifier: environment["__CFBundleIdentifier"],
            parentPIDs: parents
        )
        // Only these lead to a window: a request, and the end of a turn, where the agent may ask something.
        guard event.agent == .codex, event.isPermissionRequest || event.name == "Stop" else { return origin }
        // The system names folders without symbolic links, as "/private/tmp".
        let folder = event.cwd.flatMap { realpath($0, nil) }.map { path in
            defer { free(path) }
            return String(cString: path)
        }
        return origin.pastCodexService(folder: folder, processes: RunningProcess.all(), folderOf: RunningProcess.workFolder(of:))
    }

    public static func program(of process: Int32) -> String? { RunningProcess.path(of: process) }

    public static func parent(of process: Int32) -> Int32? {
        // The short form is the one the system also gives out about processes of other users.
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(process, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(bitPattern: info.pbsi_ppid)
    }
}

private func isPipeOrSocket(_ descriptor: FileDescriptor) -> Bool {
    var info = stat()
    guard fstat(descriptor.rawValue, &info) == 0 else { return false }
    return [S_IFIFO, S_IFSOCK].contains(info.st_mode & S_IFMT)
}
