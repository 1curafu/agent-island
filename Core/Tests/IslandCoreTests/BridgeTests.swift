import Foundation
import IslandCore
import Testing

/// The bridge must never answer "allow" on its own. Every way it can fail ends in the agent's own prompt.
@Suite(.timeLimit(.minutes(1)))
struct BridgeTests {
    private func run(
        _ agent: AgentKind, socket: String, input: BridgeProcess.Input? = nil, deadline: Int = 20
    ) async throws -> BridgeProcess.Result {
        let arguments = ["--agent", agent.rawValue, "--socket", socket, "--deadline", String(deadline)]
        return try await BridgeProcess(arguments: arguments, input: input ?? .text(Sample.request(agent))).result()
    }

    // MARK: No app

    @Test(arguments: AgentKind.allCases)
    func `no app, no socket`(agent: AgentKind) async throws {
        let result = try await run(agent, socket: ScriptedListener.temporaryPath())
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
        #expect(result.seconds < 1)
    }

    @Test(arguments: AgentKind.allCases)
    func `a socket left behind by a dead app`(agent: AgentKind) async throws {
        let path = try ScriptedListener.deadSocket()
        defer { unlink(path) }
        let result = try await run(agent, socket: path)
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
        #expect(result.seconds < 1)
    }

    @Test(arguments: AgentKind.allCases)
    func `a socket path longer than the system allows`(agent: AgentKind) async throws {
        let result = try await run(agent, socket: "/tmp/" + String(repeating: "x", count: 200))
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
    }

    // MARK: A frozen app

    /// A small request fits into the socket's buffer, a large one blocks while being sent.
    @Test(arguments: AgentKind.allCases, [2, 1_000_000])
    func `the app never reads or answers`(agent: AgentKind, size: Int) async throws {
        let listener = try ScriptedListener()
        let request = Sample.request(agent, command: String(repeating: "x", count: size))
        let result = try await run(agent, socket: listener.path, input: .text(request))
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
        #expect((2...3).contains(result.seconds))
    }

    @Test(arguments: AgentKind.allCases)
    func `accepted, then silence until the deadline`(agent: AgentKind) async throws {
        let listener = try ScriptedListener { peer in
            guard let message = peer.readMessage() else { return }
            peer.send(.accepted(id: message.id))
            peer.waitUntilClosed()
        }
        let result = try await run(agent, socket: listener.path, deadline: 3)
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
        #expect((3...4).contains(result.seconds))
    }

    /// Agents end a hook after 600 s, and for Antigravity a hook that was ended means "allow". On a Mac that was busy
    /// beyond all measure a bridge took 19 s longer than it should.
    @Test func `the bridge is done well before the agent's own timeout`() {
        #expect(BridgeRunner.defaultDeadline <= .seconds(570))
    }

    // MARK: What it knows about files

    /// The message as the app gets it.
    private func message(editing path: String) async throws -> (message: BridgeMessage?, result: BridgeProcess.Result) {
        let received = AsyncStream.makeStream(of: BridgeMessage.self)
        let listener = try ScriptedListener { peer in
            defer { received.continuation.finish() }
            guard let message = peer.readMessage() else { return }
            received.continuation.yield(message)
            peer.send(.accepted(id: message.id))
            peer.send(.decision(id: message.id, .deferToAgent))
        }
        let input = JSONValue.object(["file_path": .string(path), "old_string": "b", "new_string": "c"])
        let request = JSONValue.object(["hook_event_name": "PermissionRequest", "tool_name": "Edit", "tool_input": input])
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        let result = try await run(.claude, socket: listener.path, input: .text(json))
        return (await received.stream.first { _ in true }, result)
    }

    @Test func `it tells the app where in the file an edit is`() async throws {
        let path = NSTemporaryDirectory() + UUID().uuidString
        try Data("a\nb\n".utf8).write(to: URL(filePath: path))
        defer { unlink(path) }
        #expect(try await message(editing: path).message?.files?.map(\.lines) == [[2]])
    }

    @Test func `a file that never answers does not keep the request`() async throws {
        let path = NSTemporaryDirectory() + UUID().uuidString
        #expect(mkfifo(path, 0o600) == 0)
        defer { unlink(path) }
        let (message, result) = try await message(editing: path)
        #expect(message?.files?.map(\.lines) == [[]])
        #expect(result.seconds < 1)
    }

    // MARK: Wrong answers

    enum WrongAnswer: CaseIterable, Sendable {
        case closedAtOnce, closedAfterAccepted, garbage, wrongID, acceptedWithWrongID, unknownDecision, otherVersion
        case endlessLine, halfALine, deferred, deferredWithoutAccepted, allowedWithoutAccepted

        func play(_ peer: Peer) {
            guard let id = peer.readMessage()?.id else { return }
            func text(_ line: String) { peer.send(Data(line.utf8)) }
            switch self {
            case .closedAtOnce: return
            case .closedAfterAccepted: peer.send(.accepted(id: id)); return
            case .garbage: peer.send(.accepted(id: id)); text("allow\n")
            case .wrongID: peer.send(.accepted(id: id)); peer.send(.decision(id: UUID(), .allow))
            case .acceptedWithWrongID: peer.send(.accepted(id: UUID())); peer.send(.decision(id: id, .allow))
            case .unknownDecision: peer.send(.accepted(id: id)); text(#"{"v":1,"id":"\#(id)","type":"decision","decision":"yes"}"# + "\n")
            case .otherVersion: peer.send(.accepted(id: id)); text(#"{"v":2,"id":"\#(id)","type":"decision","decision":"allow"}"# + "\n")
            case .endlessLine: peer.send(.accepted(id: id)); peer.send(Data(repeating: UInt8(ascii: "a"), count: 17 * 1024 * 1024))
            case .halfALine: peer.send(.accepted(id: id)); text(#"{"v":1,"id":"\#(id)","type":"decision","decision":"allow"}"#); return
            case .deferred: peer.send(.accepted(id: id)); peer.send(.decision(id: id, .deferToAgent))
            case .deferredWithoutAccepted: peer.send(.decision(id: id, .deferToAgent))
            case .allowedWithoutAccepted: peer.send(.decision(id: id, .allow))
            }
            peer.waitUntilClosed()
        }
    }

    @Test(arguments: WrongAnswer.allCases, AgentKind.allCases)
    func `an answer that is not a clear yes or no`(answer: WrongAnswer, agent: AgentKind) async throws {
        let listener = try ScriptedListener { answer.play($0) }
        let result = try await run(agent, socket: listener.path)
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
        #expect(result.seconds < 2, "it should notice, not run into a time limit")
    }

    // MARK: Right answers

    @Test(arguments: AgentKind.allCases, [HookDecision.allow, .deny(message: "not now")])
    func `the decision comes out in the agent's words`(agent: AgentKind, decision: HookDecision) async throws {
        let listener = try ScriptedListener { peer in
            guard let id = peer.readMessage()?.id, let accepted = try? Wire.encode(AppMessage.accepted(id: id)),
                  let answer = try? Wire.encode(AppMessage.decision(id: id, decision)) else { return }
            peer.send(accepted + answer)
            peer.waitUntilClosed()
        }
        let result = try await run(agent, socket: listener.path)
        #expect(try result.output == Sample.reply(agent, decision))
        #expect(result.status == 0)
    }

    /// - Parameter answer: how the app words it
    private func run(_ agent: AgentKind, answer: String) async throws -> BridgeProcess.Result {
        let listener = try ScriptedListener { peer in
            guard let id = peer.readMessage()?.id, let accepted = try? Wire.encode(AppMessage.accepted(id: id)) else { return }
            peer.send(accepted + Data(#"{"v":1,"id":"\#(id.uuidString)","type":"decision",\#(answer)}\#n"#.utf8))
            peer.waitUntilClosed()
        }
        return try await run(agent, socket: listener.path, input: .text(Sample.withSuggestions(agent)))
    }

    @Test func `"don't ask again" sends Claude Code's own rule back to it`() async throws {
        let result = try await run(.claude, answer: #""decision":"allow","rule":1"#)
        let output = try JSONDecoder().decode(JSONValue.self, from: Data(result.output.utf8))
        let rule = try JSONDecoder().decode(JSONValue.self, from: Data(Sample.rule.utf8))
        #expect(output["hookSpecificOutput"]?["decision"] == .object(["behavior": "allow", "updatedPermissions": .array([rule])]))
        #expect(result.status == 0)
    }

    @Test(arguments: ["0", "2", "-1", "1.5", "\"1\"", "null", "true", "99999999999999999999"])
    func `any other rule allows nothing`(rule: String) async throws {
        let result = try await run(.claude, answer: #""decision":"allow","rule":\#(rule)"#)
        #expect(result.output == Sample.failSafe(.claude))
        #expect(result.status == 0)
    }

    @Test(arguments: [AgentKind.codex, .antigravity])
    func `and for other agents none does`(agent: AgentKind) async throws {
        let result = try await run(agent, answer: #""decision":"allow","rule":1"#)
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
    }

    @Test func `once accepted, a decision may take its time`() async throws {
        let listener = try ScriptedListener { peer in
            guard let id = peer.readMessage()?.id else { return }
            peer.send(.accepted(id: id))
            Thread.sleep(forTimeInterval: 2.6)
            peer.send(.decision(id: id, .allow))
            peer.waitUntilClosed()
        }
        let result = try await run(.claude, socket: listener.path)
        #expect(result.output.contains(#""behavior":"allow""#))
    }

    @Test(arguments: AgentKind.allCases)
    func `the app gets the event as it came, and where it came from`(agent: AgentKind) async throws {
        let (messages, continuation) = AsyncStream.makeStream(of: BridgeMessage.self)
        let listener = try ScriptedListener { peer in
            if let message = peer.readMessage() { continuation.yield(message) }
        }
        let bridge = try BridgeProcess(
            arguments: ["--agent", agent.rawValue, "--socket", listener.path, "--deadline", "20"], input: .text(Sample.request(agent))
        )
        _ = await bridge.result()
        continuation.finish()
        var received: BridgeMessage?
        for await message in messages { received = message }
        let message = try #require(received)
        let event = try HookEvent(agent: agent, json: Data(Sample.request(agent).utf8))
        #expect(message.agent == agent)
        #expect(message.event == event.name)
        #expect(message.payload == event.payload)
        #expect(message.needsReply)
        #expect(message.origin.parentPIDs.first == getpid())
        #expect(message.origin.parentPIDs.count <= 8)
    }

    // MARK: Strange input

    @Test(arguments: AgentKind.allCases, ["not json", "", "[]", "{}"])
    func `input that is not an event`(agent: AgentKind, input: String) async throws {
        let listener = try ScriptedListener()
        let result = try await run(agent, socket: listener.path, input: .text(input))
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
        #expect(result.seconds < 1)
    }

    @Test(arguments: AgentKind.allCases)
    func `input that never ends`(agent: AgentKind) async throws {
        let listener = try ScriptedListener()
        let result = try await run(agent, socket: listener.path, input: .unfinished(Sample.request(agent)))
        #expect(result.output == Sample.failSafe(agent))
        #expect(result.status == 0)
        #expect((5...6).contains(result.seconds))
    }

    @Test(arguments: [[], ["--agent"], ["--agent", "zed"], ["--agent", "claude", "--agent", "zed"]])
    func `an agent we do not know gets the reply that is safe for all`(arguments: [String]) async throws {
        let result = try await BridgeProcess(arguments: arguments, input: .text(Sample.request(.claude))).result()
        #expect(result.output == #"{"decision":"force_ask"}"#)
        #expect(result.status == 0)
    }

    // MARK: Events that need no answer

    @Test(arguments: AgentKind.allCases, [0, 1_000_000])
    func `a status event never prints and never waits`(agent: AgentKind, padding: Int) async throws {
        let listener = try ScriptedListener()
        let result = try await run(agent, socket: listener.path, input: .text(Sample.stop(agent, padding: padding)))
        #expect(result.output.isEmpty)
        #expect(result.status == 0)
        #expect(result.seconds < 1)
    }

    @Test(arguments: AgentKind.allCases)
    func `a status event without the app never prints`(agent: AgentKind) async throws {
        let result = try await run(agent, socket: ScriptedListener.temporaryPath(), input: .text(Sample.stop(agent)))
        #expect(result.output.isEmpty)
        #expect(result.status == 0)
    }

    // MARK: The agent is gone

    @Test(arguments: BridgeProcess.Channel.allCases)
    func `a killed agent does not leave the bridge waiting`(channel: BridgeProcess.Channel) async throws {
        let (accepted, continuation) = AsyncStream.makeStream(of: Void.self)
        let listener = try ScriptedListener { peer in
            guard let id = peer.readMessage()?.id else { return continuation.finish() }
            peer.send(.accepted(id: id))
            continuation.finish()
            peer.waitUntilClosed()
        }
        let bridge = try BridgeProcess(
            arguments: ["--agent", "claude", "--socket", listener.path, "--deadline", "20"],
            input: .text(Sample.request(.claude)), channel: channel
        )
        Task { await bridge.waitForExit(); continuation.finish() }
        for await _ in accepted {}
        bridge.closeOutput()
        #expect(await bridge.result().seconds < 3)
    }
}
