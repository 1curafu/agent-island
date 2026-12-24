import Foundation
import IslandCore
import Testing

/// The real bridge program, the real server and the real queue; only the panel is played by the test.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EndToEndTests {
    private let folder = URL(filePath: ScriptedListener.temporaryPath())
    private let queue = RequestQueue(armDelay: .zero)

    /// Starts the server, connects it to the queue as the app does, and cleans up afterwards.
    private func withApp(_ body: (_ socket: String) async throws -> Void) async throws {
        let socket = folder.appending(path: "island.sock").path(percentEncoded: false)
        let server = IslandServer(socketPath: socket)
        let events = try server.start()
        let queue = queue
        let app = Task { for await event in events { queue.handle(event) } }
        defer {
            app.cancel()
            server.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        try await body(socket)
    }

    private func bridge(_ socket: String, _ input: String, agent: AgentKind = .claude) throws -> BridgeProcess {
        try BridgeProcess(arguments: ["--agent", agent.rawValue, "--socket", socket, "--deadline", "20"], input: .text(input))
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    @Test(arguments: [HookDecision.allow, .deny(message: nil), .deferToAgent])
    func `an answer on the panel reaches the agent`(decision: HookDecision) async throws {
        try await withApp { socket in
            let bridge = try bridge(socket, Sample.request(.claude, command: "make"))
            try await wait { queue.current != nil }
            let request = try #require(queue.current)
            #expect(request.headline == "make")
            // Longer than the bridge gives an app that has not said "accepted".
            try await Task.sleep(for: .seconds(2.2))
            queue.didShow(request.id)
            #expect(queue.answer(request.id, decision))
            #expect(await bridge.result().output == HookReply.output(agent: .claude, isPermissionRequest: true, decision: decision) ?? "")
            #expect(queue.items.isEmpty)
        }
    }

    @Test(arguments: AgentKind.allCases)
    func `a question the panel cannot ask goes back at once`(agent: AgentKind) async throws {
        try await withApp { socket in
            let question = Sample.request(agent).replacing(agent == .antigravity ? "run_command" : "Bash", with: "AskUserQuestion")
            let result = try await bridge(socket, question, agent: agent).result()
            #expect(result.output == Sample.failSafe(agent))
            #expect(result.seconds < 1)
            #expect(queue.items.isEmpty)
        }
    }

    @Test func `a killed agent takes its request with it`() async throws {
        try await withApp { socket in
            let bridge = try bridge(socket, Sample.request(.claude))
            try await wait { queue.current != nil }
            bridge.kill()
            try await wait { queue.items.isEmpty }
        }
    }

    @Test func `a request answered in the terminal leaves the panel`() async throws {
        try await withApp { socket in
            let waiting = try bridge(socket, Sample.request(.claude))
            try await wait { queue.current != nil }
            let news = try bridge(socket, Sample.request(.claude).replacing("PermissionRequest", with: "PostToolUse"))
            #expect(await news.result().output.isEmpty)
            #expect(await waiting.result().output.isEmpty)
            #expect(queue.items.isEmpty)
        }
    }
}
