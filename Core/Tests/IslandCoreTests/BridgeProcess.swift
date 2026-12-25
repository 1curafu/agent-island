import Foundation
import IslandCore

/// The real `island-hook` program, started the way an agent starts it.
final class BridgeProcess: Sendable {
    struct Result: Sendable {
        let output: String
        let status: Int32
        let seconds: Double
    }

    enum Input: Sendable {
        case text(String)
        /// Written, but the pipe stays open.
        case unfinished(String)
    }

    /// Agents connect the hook's stdout through a pipe (Codex) or a socket pair (Claude Code).
    enum Channel: CaseIterable, Sendable { case pipe, socketPair }

    private static let program = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: ".build/debug/island-hook")

    let processID: Int32
    private let output: FileHandle
    private let input: FileHandle
    private let exit: Task<(status: Int32, seconds: Double), Never>

    init(arguments: [String], input text: Input, channel: Channel = .pipe) throws {
        let process = Process()
        process.executableURL = Self.program
        process.arguments = arguments

        let stdin = Pipe()
        process.standardInput = stdin
        let childEnd: FileHandle
        switch channel {
        case .pipe:
            let stdout = Pipe()
            (output, childEnd) = (stdout.fileHandleForReading, stdout.fileHandleForWriting)
        case .socketPair:
            var ends: [Int32] = [0, 0]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw POSIXError(.EMFILE) }
            output = FileHandle(fileDescriptor: ends[0], closeOnDealloc: true)
            childEnd = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        }
        process.standardOutput = childEnd

        let (exits, continuation) = AsyncStream.makeStream(of: (status: Int32, seconds: Double).self)
        let start = ContinuousClock.now
        // The time is taken here: a task would first wait until the other tests leave it a thread.
        process.terminationHandler = {
            continuation.yield(($0.terminationStatus, start.duration(to: .now) / .seconds(1)))
            continuation.finish()
        }
        try process.run()
        try? childEnd.close()

        processID = process.processIdentifier
        input = stdin.fileHandleForWriting
        exit = Task {
            for await end in exits { return end }
            return (-1, .infinity)
        }

        // The program may exit without reading everything.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        let writer = input
        Thread.detachNewThread {
            switch text {
            case .text(let text):
                try? writer.write(contentsOf: Data(text.utf8))
                try? writer.close()
            case .unfinished(let text):
                try? writer.write(contentsOf: Data(text.utf8))
            }
        }
    }

    func result() async -> Result {
        let (status, seconds) = await exit.value
        let data = (try? output.readToEnd()) ?? Data()
        return Result(output: String(decoding: data, as: UTF8.self), status: status, seconds: seconds)
    }

    func waitForExit() async { _ = await exit.value }

    /// What happens when the agent that started the hook is killed.
    func closeOutput() { try? output.close() }

    func kill() { Darwin.kill(processID, SIGKILL) }
}

enum Sample {
    static func request(_ agent: AgentKind, command: String = "ls") -> String {
        switch agent {
        case .claude, .codex:
            #"{"hook_event_name":"PermissionRequest","session_id":"s","cwd":"/work/app","tool_name":"Bash","tool_input":{"command":"\#(command)"}}"#
        case .antigravity:
            #"{"hookEventName":"PreToolUse","conversationId":"c","toolCall":{"name":"run_command","args":{"CommandLine":"\#(command)"}}}"#
        }
    }

    static func stop(_ agent: AgentKind, padding: Int = 0) -> String {
        let key = agent == .antigravity ? "hookEventName" : "hook_event_name"
        return #"{"\#(key)":"Stop","text":"\#(String(repeating: "x", count: padding))"}"#
    }

    /// A command with what Claude Code suggests for it. Only the entry with the number 1 may be offered.
    static func withSuggestions(_ agent: AgentKind = .claude) -> String {
        String(request(agent, command: "touch x").dropLast()) + #","permission_suggestions":[\#(wide),\#(rule)]}"#
    }
    static let wide = #"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"git *"}],"behavior":"allow","destination":"localSettings"}"#
    static let rule = #"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"touch x"}],"behavior":"allow","destination":"localSettings"}"#

    static func reply(_ agent: AgentKind, _ decision: HookDecision) throws -> String? {
        HookReply.output(for: try HookEvent(agent: agent, json: Data(request(agent).utf8)), decision: decision)
    }

    /// What the agent sees when nothing was decided: it asks in its own window.
    static func failSafe(_ agent: AgentKind) -> String {
        agent == .antigravity ? #"{"decision":"force_ask"}"# : ""
    }
}

extension BridgeMessage {
    /// A request as the bridge would send it, unless told what it has found out about the files.
    init(asking agent: AgentKind, _ payload: [String: JSONValue], files: [FileFacts]? = nil) {
        let name = agent == .antigravity ? "PreToolUse" : "PermissionRequest"
        let event = try? HookEvent(agent: agent, json: JSONEncoder().encode(JSONValue.object(["hook_event_name": .string(name)].merging(payload) { $1 })))
        self.init(
            id: UUID(), agent: agent, event: "PermissionRequest", needsReply: true, payload: .object(payload), origin: Origin(),
            files: files ?? event.map { FileFacts.gather(for: $0, within: .seconds(10)) }
        )
    }
}
