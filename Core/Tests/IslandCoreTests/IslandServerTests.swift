import Foundation
import IslandCore
import Testing

/// The real server and the real bridge program, talking over a real socket.
@Suite(.timeLimit(.minutes(1)))
struct IslandServerTests {
    private let folder = URL(filePath: ScriptedListener.temporaryPath())
    private var path: String { folder.appending(path: "island.sock").path(percentEncoded: false) }

    private func bridge(_ agent: AgentKind = .claude, input: String? = nil) throws -> BridgeProcess {
        try BridgeProcess(
            arguments: ["--agent", agent.rawValue, "--socket", path, "--deadline", "20"], input: .text(input ?? Sample.request(agent))
        )
    }

    private func cleanUp(_ server: IslandServer) {
        server.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    private func nextMessage(_ events: AsyncStream<ServerEvent>) async throws -> (BridgeMessage, BridgeConnection) {
        for await event in events {
            if case .message(let message, let connection) = event { return (message, connection) }
        }
        throw CancellationError()
    }

    @Test(arguments: AgentKind.allCases, [HookDecision.allow, .deny(message: "no"), .deferToAgent])
    func `an answer reaches the agent`(agent: AgentKind, decision: HookDecision) async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let bridge = try bridge(agent)
        let (message, connection) = try await nextMessage(events)
        #expect(message.agent == agent)
        #expect(message.needsReply)
        connection.accept()
        connection.reply(decision)
        let expected = HookReply.output(agent: agent, isPermissionRequest: true, decision: decision) ?? ""
        #expect(await bridge.result().output == expected)
    }

    @Test func `twins get their own answers`() async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        // One after the other, so that we know whose connection is whose. Then both wait at once.
        let first = try bridge()
        let (_, firstConnection) = try await nextMessage(events)
        firstConnection.accept()
        let second = try bridge()
        let (_, secondConnection) = try await nextMessage(events)
        secondConnection.accept()

        secondConnection.reply(.deny(message: "second"))
        firstConnection.reply(.allow)
        #expect(await first.result().output.contains(#""behavior":"allow""#))
        #expect(await second.result().output.contains(#""message":"second""#))
    }

    @Test func `only the first answer counts`() async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let bridge = try bridge()
        let (_, connection) = try await nextMessage(events)
        connection.accept()
        connection.reply(.deny(message: "first"))
        connection.reply(.allow)
        connection.accept()
        #expect(await bridge.result().output.contains(#""message":"first""#))
    }

    @Test func `a killed bridge is reported`() async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let bridge = try bridge()
        let (_, connection) = try await nextMessage(events)
        connection.accept()
        let start = ContinuousClock.now
        bridge.kill()
        guard case .closed(let id)? = await events.first(where: { _ in true }) else { Issue.record("no .closed"); return }
        #expect(id == connection.id)
        #expect(start.duration(to: .now) < .seconds(1))
        connection.reply(.allow)
    }

    @Test(arguments: AgentKind.allCases)
    func `stopping sends every waiting agent to its own prompt`(agent: AgentKind) async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let bridge = try bridge(agent)
        let (_, connection) = try await nextMessage(events)
        connection.accept()
        server.stop()
        let result = await bridge.result()
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.seconds < 2)
        #expect(await events.first(where: { _ in true }) == nil)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func `it can start again after a stop`() async throws {
        let server = IslandServer(socketPath: path)
        _ = try server.start()
        server.stop()
        let events = try server.start()
        defer { cleanUp(server) }
        let bridge = try bridge()
        let (_, connection) = try await nextMessage(events)
        connection.accept()
        connection.reply(.allow)
        #expect(await bridge.result().output.contains("allow"))
    }

    @Test func `a socket left by a crash is replaced`() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dead = try ScriptedListener.deadSocket()
        try FileManager.default.moveItem(atPath: dead, toPath: path)

        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }
        let bridge = try bridge()
        let (_, connection) = try await nextMessage(events)
        connection.accept()
        connection.reply(.allow)
        #expect(await bridge.result().output.contains("allow"))
    }

    @Test func `a second copy steps back and the first keeps working`() async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let second = IslandServer(socketPath: path)
        #expect(throws: ServerError.alreadyRunning) { try second.start() }
        second.stop()

        let bridge = try bridge()
        let (_, connection) = try await nextMessage(events)
        connection.accept()
        connection.reply(.allow)
        #expect(await bridge.result().output.contains("allow"))
    }

    @Test func `nobody else can reach the socket`() throws {
        // As if the folder had been made by something less careful.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let server = IslandServer(socketPath: path)
        _ = try server.start()
        defer { cleanUp(server) }
        func mode(_ path: String) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        }
        #expect(try mode(folder.path(percentEncoded: false)) == 0o700)
        #expect(try mode(path) == 0o600)
    }

    @Test func `a path longer than the system allows`() {
        let server = IslandServer(socketPath: NSTemporaryDirectory() + String(repeating: "x", count: 120) + "/island.sock")
        #expect(throws: ServerError.pathTooLong) { try server.start() }
    }

    /// The server works on a thread with a small stack.
    private static func nested(_ depth: Int) -> String {
        let payload = String(repeating: #"{"a":"#, count: depth) + "1" + String(repeating: "}", count: depth)
        return #"{"v":1,"id":"\#(UUID())","agent":"claude","event":"Stop","needsReply":false,"origin":{"parentPIDs":[]},"payload":\#(payload)}"# + "\n"
    }

    @Test(arguments: ["garbage\n", "{\"v\":1", "", "\n\n\n", #"{"v":2,"id":"x"}"# + "\n", nested(400), nested(100_000)])
    func `a broken client does not disturb the others`(text: String) async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let waiting = try bridge()
        let (_, connection) = try await nextMessage(events)
        connection.accept()

        try sendAndHangUp(text)

        let later = try bridge(.codex)
        let (message, laterConnection) = try await nextMessage(events)
        #expect(message.agent == .codex, "the broken client must not become a message")
        laterConnection.accept()
        laterConnection.reply(.deny(message: "no"))
        connection.reply(.allow)
        #expect(await waiting.result().output.contains("allow"))
        #expect(await later.result().output.contains("deny"))
    }

    @Test func `a large request arrives whole`() async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let command = String(repeating: "x", count: 3_000_000)
        let bridge = try bridge(input: Sample.request(.claude, command: command))
        let (message, connection) = try await nextMessage(events)
        #expect(message.payload["tool_input"]?["command"]?.string?.count == command.count)
        connection.accept()
        connection.reply(.allow)
        #expect(await bridge.result().output.contains("allow"))
    }

    @Test func `status events arrive too`() async throws {
        let server = IslandServer(socketPath: path)
        let events = try server.start()
        defer { cleanUp(server) }

        let bridge = try bridge(input: Sample.stop(.claude))
        let (message, _) = try await nextMessage(events)
        #expect(message.event == "Stop")
        #expect(!message.needsReply)
        #expect(await bridge.result().output.isEmpty)
    }

    private func sendAndHangUp(_ text: String) throws {
        let client = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(client) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(client, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(connected == 0)
        Peer(descriptor: client).send(Data(text.utf8))
    }
}
