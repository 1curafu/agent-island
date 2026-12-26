import Foundation
import IslandCore
import Testing

@MainActor
struct RequestQueueTests {
    /// Time that moves only when told to.
    private final class Clock {
        var now = ContinuousClock.now
        func advance(_ duration: Duration) { now += duration }
    }

    /// What each request was answered, in order.
    private final class Answers {
        var all: [String] = []
        func record(_ name: String) -> (HookDecision) -> Void { { self.all.append("\(name): \($0)") } }
    }

    private let clock = Clock()
    private let answers = Answers()
    private let queue: RequestQueue

    init() {
        let clock = clock
        queue = RequestQueue(now: { clock.now })
    }

    private func message(
        _ event: String, _ command: String?, session: String? = "s", subagent: String? = nil, agent: AgentKind = .claude,
        callID: String? = nil
    ) -> BridgeMessage {
        var payload: [String: JSONValue] = ["cwd": "/work/app"]
        payload["session_id"] = session.map(JSONValue.string)
        payload["agent_id"] = subagent.map(JSONValue.string)
        payload["tool_use_id"] = callID.map(JSONValue.string)
        if let command {
            payload["tool_name"] = "Bash"
            payload["tool_input"] = .object(["command": .string(command)])
        }
        return BridgeMessage(
            id: UUID(), agent: agent, event: event, needsReply: event == "PermissionRequest", payload: .object(payload), origin: Origin()
        )
    }

    /// Adds a request and, like the panel, tells when the current one is on screen.
    @discardableResult
    private func add(_ name: String, session: String? = "s", subagent: String? = nil, agent: AgentKind = .claude) -> UUID {
        let id = UUID()
        let message = message("PermissionRequest", name, session: session, subagent: subagent, agent: agent)
        queue.enqueue(PermissionRequest(message: message, connectionID: id)!, reply: answers.record(name))
        show()
        return id
    }

    private func show() {
        if let request = queue.onScreen { queue.didShow(request.id) }
    }

    @Test func `first in, first shown, answered once`() {
        let (a, b) = (add("a"), add("b"))
        #expect(queue.current?.id == a)
        #expect(queue.items.map(\.id) == [a, b])

        clock.advance(.milliseconds(500))
        #expect(queue.answer(a, .allow))
        #expect(queue.current?.id == b)
        show()
        #expect(!queue.answer(a, .deny(message: nil)))

        clock.advance(.milliseconds(500))
        #expect(queue.answer(b, .deny(message: nil)))
        #expect(queue.current == nil)
        #expect(answers.all == ["a: allow", "b: deny(message: nil)"])
    }

    @Test(arguments: [HookDecision.allow, .deny(message: nil)])
    func `a click in the first half second does nothing`(decision: HookDecision) {
        let a = add("a")
        clock.advance(.milliseconds(499))
        #expect(!queue.answer(a, decision))
        #expect(answers.all.isEmpty)
        #expect(queue.current?.id == a)
        clock.advance(.milliseconds(1))
        #expect(queue.answer(a, decision))
    }

    @Test func `answering in the agent's window works at once`() {
        let a = add("a")
        #expect(queue.answer(a, .deferToAgent))
        #expect(answers.all == ["a: deferToAgent"])
    }

    @Test func `the half second starts again for the next request`() {
        let (a, b) = (add("a"), add("b"))
        clock.advance(.seconds(5))
        #expect(queue.answer(a, .allow))
        show()
        #expect(!queue.answer(b, .allow), "a double click must not allow the next one")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(b, .allow))
    }

    @Test func `the half second starts again when the current request is withdrawn`() {
        let (a, b) = (add("a"), add("b"))
        clock.advance(.seconds(5))
        queue.withdraw(a)
        #expect(queue.current?.id == b)
        show()
        #expect(!queue.answer(b, .allow))
        clock.advance(.milliseconds(500))
        #expect(queue.answer(b, .allow))
        #expect(answers.all == ["b: allow"])
    }

    @Test func `changes behind the current request do not restart it`() {
        let a = add("a")
        clock.advance(.milliseconds(300))
        let b = add("b")
        clock.advance(.milliseconds(200))
        queue.withdraw(b)
        #expect(queue.answer(a, .allow))
        #expect(answers.all == ["a: allow"])
    }

    @Test func `only the request on screen can be allowed or denied`() {
        add("a")
        let b = add("b")
        clock.advance(.seconds(1))
        #expect(!queue.answer(b, .allow))
        #expect(!queue.answer(b, .deny(message: nil)))
        #expect(queue.answer(b, .deferToAgent))
        #expect(answers.all == ["b: deferToAgent"])
    }

    @Test func `a withdrawn request answers nothing`() {
        let a = add("a")
        clock.advance(.seconds(1))
        queue.withdraw(a)
        queue.withdraw(a)
        #expect(queue.current == nil)
        #expect(!queue.answer(a, .allow))
        #expect(!queue.answer(a, .deferToAgent))
        #expect(answers.all.isEmpty)
    }

    @Test func `a locked screen accepts no answer`() {
        let a = add("a")
        clock.advance(.seconds(1))
        queue.isPaused = true
        #expect(!queue.answer(a, .allow))
        #expect(!queue.answer(a, .deny(message: nil)))
        show()
        clock.advance(.seconds(60))
        queue.isPaused = false
        #expect(!queue.answer(a, .allow))
        show()
        clock.advance(.milliseconds(500))
        #expect(queue.answer(a, .allow))
        #expect(answers.all == ["a: allow"])
    }

    // MARK: Quiet mode

    @Test func `in quiet mode nothing comes on screen, and nothing can be answered`() {
        queue.isQuiet = true
        let a = add("a")
        clock.advance(.seconds(60))
        #expect(queue.onScreen == nil && queue.isHeldBack)
        #expect(queue.current?.id == a, "but it waits")
        #expect(!queue.answer(a, .allow))
        #expect(!queue.answer(a, .deny(message: nil)))
        #expect(!queue.startHold(a))
        #expect(!queue.confirm(a))
        #expect(queue.armsAt == nil)
        #expect(answers.all.isEmpty)
    }

    @Test func `asked for, it comes with a new half second and stays until nothing waits`() {
        queue.isQuiet = true
        let (a, b) = (add("a"), add("b"))
        clock.advance(.seconds(60))
        queue.open()
        #expect(queue.onScreen?.id == a && !queue.isHeldBack)
        show()
        #expect(!queue.answer(a, .allow), "too early")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(a, .allow))
        #expect(queue.onScreen?.id == b, "you are looking already")
        show()
        clock.advance(.milliseconds(500))
        #expect(queue.answer(b, .deny(message: nil)))

        add("c")
        #expect(queue.onScreen == nil, "quiet again")
        #expect(answers.all == ["a: allow", "b: deny(message: nil)"])
    }

    @Test func `when it ends, what waits comes with a new half second`() {
        queue.isQuiet = true
        let a = add("a")
        clock.advance(.seconds(60))
        queue.isQuiet = false
        #expect(queue.onScreen?.id == a)
        #expect(!queue.answer(a, .allow))
        show()
        clock.advance(.milliseconds(500))
        #expect(queue.answer(a, .allow))
    }

    @Test func `a film that starts takes an open request away`() {
        let a = add("a")
        clock.advance(.seconds(1))
        queue.isQuiet = true
        #expect(queue.onScreen == nil && queue.armsAt == nil)
        #expect(!queue.answer(a, .allow))
    }

    /// Somebody is in the middle of answering.
    @Test func `the end of quiet mode does not disturb a request you have opened`() {
        queue.isQuiet = true
        let a = addDangerous()
        queue.open()
        show()
        clock.advance(.milliseconds(500))
        #expect(queue.startHold(a))
        keepHold(for: 500)
        queue.isQuiet = false
        keepHold(for: 500)
        #expect(queue.answer(a, .allow))
    }

    @Test func `opening counts only for what waits in quiet mode`() {
        queue.open()
        queue.isQuiet = true
        add("a")
        #expect(queue.onScreen == nil)
        queue.open()
        queue.isPaused = true
        #expect(queue.onScreen == nil, "still nobody can see it")
        queue.isPaused = false
        #expect(queue.onScreen != nil)
    }

    @Test func `what is held back can go back to its agent, and is never allowed by that`() {
        queue.isQuiet = true
        add("a", agent: .codex)
        let b = add("b", agent: .codex)
        add("c", agent: .codex)
        queue.handBack { $0.id != b }
        #expect(answers.all == ["a: deferToAgent", "c: deferToAgent"])
        #expect(queue.items.map(\.id) == [b])

        queue.open()
        queue.handBack { _ in true }
        queue.isQuiet = false
        queue.handBack { _ in true }
        #expect(queue.items.map(\.id) == [b], "not from under your eyes")
    }

    @Test func `Claude Code asks in its terminal anyway, so what is held back goes on waiting here as well`() {
        queue.isQuiet = true
        let a = add("a")
        queue.handBack { _ in true }
        #expect(answers.all.isEmpty && queue.items.map(\.id) == [a])
    }

    @Test func `a panel that has moved to another display is looked at anew`() {
        let a = add("a")
        clock.advance(.seconds(5))
        queue.didMove()
        #expect(!queue.answer(a, .allow), "not on screen there yet")
        queue.didShow(a)
        #expect(!queue.answer(a, .allow))
        clock.advance(.milliseconds(500))
        #expect(queue.answer(a, .allow))
    }

    /// Codex shows nothing in its terminal while we wait, and here nobody could see it either.
    @Test func `without a display every request goes back at once`() {
        add("a")
        add("b")
        queue.hasDisplay = false
        #expect(answers.all == ["a: deferToAgent", "b: deferToAgent"])
        let c = UUID()
        queue.enqueue(PermissionRequest(message: message("PermissionRequest", "c"), connectionID: c)!, reply: answers.record("c"))
        #expect(answers.all.last == "c: deferToAgent" && answers.all.count == 3)
        #expect(queue.items.isEmpty)
        #expect(!queue.answer(c, .allow))

        queue.hasDisplay = true
        let d = add("d")
        clock.advance(.seconds(1))
        #expect(queue.answer(d, .allow))
        #expect(answers.all.last == "d: allow")
    }

    /// Codex may be steered from a phone, and says nothing there while our hook waits.
    @Test func `with nobody at the screen for a while, agents that wait without a word ask themselves`() async throws {
        let queue = RequestQueue(patience: .milliseconds(50), now: { [clock] in clock.now })
        func add(_ name: String, _ agent: AgentKind) {
            queue.enqueue(PermissionRequest(message: message("PermissionRequest", name, agent: agent), connectionID: UUID())!, reply: answers.record(name))
        }
        add("a", .codex)
        add("b", .claude)
        queue.isPaused = true
        #expect(answers.all.isEmpty)
        for _ in 0..<500 where answers.all.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        add("c", .codex)
        add("d", .claude)
        #expect(answers.all == ["a: deferToAgent", "c: deferToAgent"] && queue.items.count == 2)

        queue.isPaused = false
        add("e", .codex)
        // Only a moment away.
        queue.isPaused = true
        queue.isPaused = false
        try await Task.sleep(for: .milliseconds(150))
        #expect(answers.all.count == 2 && queue.items.count == 3)
    }

    @Test func `quitting leaves everything to the agents`() {
        add("a")
        add("b")
        queue.isPaused = true
        queue.deferAll()
        #expect(answers.all == ["a: deferToAgent", "b: deferToAgent"])
        #expect(queue.items.isEmpty)
    }

    @Test func `it tells when the buttons come alive`() {
        #expect(queue.armsAt == nil)
        let start = clock.now
        let a = add("a")
        #expect(queue.armsAt == start + .milliseconds(500))
        queue.isPaused = true
        #expect(queue.armsAt == nil)
        clock.advance(.seconds(3))
        queue.isPaused = false
        #expect(queue.armsAt == nil)
        show()
        #expect(queue.armsAt == start + .milliseconds(3500))
        queue.withdraw(a)
        #expect(queue.armsAt == nil)
    }

    @Test func `the half second starts when the request is on screen, not when it arrives`() {
        let id = UUID()
        queue.enqueue(PermissionRequest(message: message("PermissionRequest", "a"), connectionID: id)!, reply: answers.record("a"))
        clock.advance(.seconds(10))
        #expect(!queue.answer(id, .allow), "nobody has seen it yet")
        #expect(!queue.answer(id, .deny(message: nil)))

        queue.didShow(UUID())
        #expect(queue.armsAt == nil)
        queue.didShow(id)
        clock.advance(.milliseconds(400))
        queue.didShow(id)
        #expect(!queue.answer(id, .allow))
        clock.advance(.milliseconds(100))
        #expect(queue.answer(id, .allow), "showing it again must not start over")
    }

    // MARK: Answered in the agent's own window

    @Test(arguments: ["PostToolUse", "PostToolUseFailure"])
    func `a tool that has run settles its request`(event: String) {
        add("a")
        let b = add("b")
        queue.settle(by: message(event, "a"))
        #expect(answers.all == ["a: deferToAgent"])
        #expect(queue.current?.id == b)
    }

    @Test func `one of two twins is settled at a time`() {
        add("a")
        let second = add("a")
        queue.settle(by: message("PostToolUse", "a"))
        #expect(queue.items.map(\.id) == [second])
    }

    /// Two agents' helpers or one impatient agent can ask for the same thing twice.
    @Test func `the tool allowed here does not settle its twin`() {
        let first = add("a")
        let second = add("a")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(first, .allow))
        queue.settle(by: message("PostToolUse", "a"))
        #expect(queue.items.map(\.id) == [second], "this was the first one running")
        queue.settle(by: message("PostToolUse", "a"))
        #expect(queue.items.isEmpty, "and this the second, allowed in the terminal")
    }

    @Test func `what was allowed here is forgotten when the turn ends`() {
        let first = add("a")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(first, .allow))
        queue.settle(by: message("Stop", nil, session: "other"))
        queue.settle(by: message("Stop", nil))
        add("a")
        queue.settle(by: message("PostToolUse", "a"))
        #expect(queue.items.isEmpty)
    }

    @Test func `a denied tool is not expected to run`() {
        let first = add("a")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(first, .deny(message: nil)))
        add("a")
        queue.settle(by: message("PostToolUse", "a"))
        #expect(queue.items.isEmpty)
    }

    @Test(arguments: ["PostToolBatch", "Stop", "SubagentStop"])
    func `the end of a turn settles everything the agent asked in it`(event: String) {
        add("a")
        add("b")
        queue.settle(by: message(event, nil))
        #expect(answers.all == ["a: deferToAgent", "b: deferToAgent"])
        #expect(queue.items.isEmpty)
    }

    @Test func `other agents' requests stay`() {
        add("a", session: "other")
        add("a", subagent: "helper")
        add("a", agent: .codex)
        add("a", session: nil)
        for event in ["PostToolUse", "PostToolBatch", "Stop"] {
            queue.settle(by: message(event, "a"))
            queue.settle(by: message(event, "a", session: nil))
        }
        #expect(answers.all.isEmpty)
        #expect(queue.items.count == 4)

        queue.settle(by: message("SubagentStop", nil, subagent: "helper"))
        #expect(queue.items.count == 3)
    }

    @Test(arguments: ["PreToolUse", "UserPromptSubmit", "Interrupt", "Notification", "SessionStart", "Whatever"])
    func `events that say nothing about it leave it alone`(event: String) {
        add("a")
        queue.settle(by: message(event, "a"))
        #expect(queue.items.count == 1)
    }

    // MARK: Started, as the agent's transcript tells

    private func started(_ command: String, id: String, session: String = "s", tool: String = "Bash") -> StartedCall {
        StartedCall(line: Data(
            #"{"type":"call-started","sessionId":"\#(session)","toolUseId":"\#(id)","name":"\#(tool)","input":{"command":"\#(command)"}}"#.utf8
        ))!
    }

    @Test func `a command that has started takes its request off the panel, once`() {
        add("a")
        let b = add("b")
        queue.started(started("a", id: "1"))
        queue.started(started("a", id: "1"))
        #expect(answers.all == ["a: deferToAgent"])
        #expect(queue.items.map(\.id) == [b])
        queue.settle(by: message("PostToolUse", "a", callID: "1"))
        #expect(answers.all == ["a: deferToAgent"])
    }

    /// Claude Code leaves out the way into the folder it is in when it asks, and writes it down when it starts.
    @Test func `a start with the way into the current folder is recognised`() {
        for (index, way) in ["cd /work/app && ", "cd '/work/app' && ", #"cd \"/work/app\" && "#, "cd /work/app/ && "].enumerated() {
            add("make")
            queue.started(started(way + "make", id: "\(index)"))
            #expect(queue.items.isEmpty, "\(way)")
        }
        add("make")
        for (index, way) in ["cd /work/other && ", "cd /work/app; ", "cd /work/app && make && "].enumerated() {
            queue.started(started(way + "make", id: "x\(index)"))
            #expect(queue.items.count == 1, "\(way)")
        }
    }

    @Test func `a start that was not recognised does not hide the end`() {
        add("make")
        queue.started(started("cd /work/other && make", id: "t1"))
        #expect(queue.items.count == 1)
        queue.settle(by: message("PostToolUse", "make", callID: "t1"))
        #expect(queue.items.isEmpty)
    }

    @Test func `another command, tool, session or agent has not started it`() {
        add("a")
        add("a", session: nil)
        add("a", session: "c", agent: .codex)
        queue.started(started("b", id: "1"))
        queue.started(started("a", id: "2", session: "other"))
        queue.started(started("a", id: "3", tool: "PowerShell"))
        queue.started(started("a", id: "4", session: "c"))
        #expect(answers.all.isEmpty)
    }

    /// The transcript we watch is the main agent's.
    @Test func `a helper's request waits for its own end`() {
        add("a", subagent: "helper")
        queue.started(started("a", id: "1"))
        #expect(answers.all.isEmpty)
        queue.settle(by: message("PostToolUse", "a", subagent: "helper", callID: "2"))
        #expect(answers.all == ["a: deferToAgent"])
    }

    @Test func `the call allowed here starts and ends without touching its twin`() {
        let first = add("a")
        let second = add("a")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(first, .allow))
        queue.started(started("a", id: "1"))
        queue.settle(by: message("PostToolUse", "a", callID: "1"))
        #expect(queue.items.map(\.id) == [second])
        queue.started(started("a", id: "2"))
        #expect(queue.items.isEmpty, "this one was allowed in the terminal")
    }

    @Test func `the call allowed in the terminal ends without touching its twin`() {
        add("a")
        let second = add("a")
        queue.started(started("a", id: "1"))
        #expect(queue.items.map(\.id) == [second])
        queue.settle(by: message("PostToolUse", "a", callID: "1"))
        #expect(queue.items.map(\.id) == [second])
        queue.settle(by: message("PostToolUse", "a", callID: "2"))
        #expect(queue.items.isEmpty)
    }

    /// The end comes from a hook and the start from a file, so a quick command may seem to end first.
    @Test func `a start noticed after the end does not touch the twin`() {
        add("a")
        let second = add("a")
        queue.settle(by: message("PostToolUse", "a", callID: "1"))
        queue.started(started("a", id: "1"))
        #expect(queue.items.map(\.id) == [second])
        #expect(answers.all == ["a: deferToAgent"])
    }

    @Test func `equal numbers in two sessions are two calls`() {
        add("a", session: "one")
        add("a", session: "two")
        queue.started(started("a", id: "1", session: "one"))
        queue.started(started("a", id: "1", session: "two"))
        #expect(queue.items.isEmpty)
    }

    /// Allowed here, but Esc came first. It must not be taken for the next equal one.
    @Test(arguments: ["Interrupt", "UserPromptSubmit"])
    func `what never ran is forgotten when the agent is stopped or told something new`(event: String) {
        let first = add("a")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(first, .allow))
        queue.settle(by: message(event, nil, session: "other"))
        queue.settle(by: message(event, nil))
        add("a")
        queue.started(started("a", id: "1"))
        #expect(queue.items.isEmpty)
    }

    @Test func `another session's interruption changes nothing`() {
        let first = add("a")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(first, .allow))
        queue.settle(by: message("Interrupt", nil, session: "other"))
        let second = add("a")
        queue.started(started("a", id: "1"))
        #expect(queue.items.map(\.id) == [second])
    }

    // MARK: Dangerous requests

    /// On screen for long enough to be answered.
    private func addDangerous() -> UUID {
        let id = add("rm x")
        clock.advance(.milliseconds(500))
        return id
    }

    private func keepHold(for milliseconds: Int) {
        for passed in stride(from: 0, to: milliseconds, by: 50) {
            clock.advance(.milliseconds(min(50, milliseconds - passed)))
            _ = queue.keepHold()
        }
    }

    @Test func `a dangerous request is allowed only by holding`() {
        let id = addDangerous()
        #expect(!queue.answer(id, .allow))
        #expect(queue.startHold(id))
        #expect(!queue.answer(id, .allow))
        keepHold(for: 899)
        #expect(!queue.answer(id, .allow))
        #expect(answers.all.isEmpty && queue.current?.id == id)
        keepHold(for: 1)
        #expect(queue.answer(id, .allow))
        #expect(answers.all == ["rm x: allow"])
    }

    @Test func `letting go starts the hold from zero`() {
        let id = addDangerous()
        _ = queue.startHold(id)
        keepHold(for: 800)
        queue.endHold()
        #expect(!queue.keepHold())
        keepHold(for: 800)
        #expect(!queue.answer(id, .allow))
        #expect(queue.startHold(id))
        keepHold(for: 800)
        #expect(!queue.answer(id, .allow))
        #expect(answers.all.isEmpty)
    }

    @Test func `a hold does not carry over to the next request`() {
        let first = addDangerous()
        let second = add("rm y")
        _ = queue.startHold(first)
        keepHold(for: 2000)
        queue.withdraw(first)
        show()
        keepHold(for: 2000)
        #expect(!queue.answer(second, .allow))
        #expect(answers.all.isEmpty)
    }

    /// The app was busy: letting go in that time would only be heard of afterwards.
    @Test(arguments: [[201], [100, 300, 100], [2000], [850, 201]])
    func `a hold nobody has watched does not count`(pauses: [Int]) {
        let id = addDangerous()
        _ = queue.startHold(id)
        for pause in pauses {
            if pause > 800, pause < 900 { keepHold(for: pause); continue }
            clock.advance(.milliseconds(pause))
            _ = queue.keepHold()
        }
        #expect(!queue.answer(id, .allow))
        #expect(!queue.keepHold())
        keepHold(for: 900)
        #expect(!queue.answer(id, .allow))
        #expect(answers.all.isEmpty)
    }

    @Test func `a hold that was watched too long ago does not count`() {
        let id = addDangerous()
        _ = queue.startHold(id)
        keepHold(for: 900)
        clock.advance(.milliseconds(201))
        #expect(!queue.answer(id, .allow))
        #expect(answers.all.isEmpty)
    }

    @Test func `a hold does not survive a locked screen`() {
        let id = addDangerous()
        _ = queue.startHold(id)
        queue.isPaused = true
        #expect(!queue.startHold(id))
        queue.isPaused = false
        show()
        keepHold(for: 2000)
        #expect(!queue.answer(id, .allow))
        #expect(answers.all.isEmpty)
    }

    @Test func `no hold for what is not on screen, or not for long enough`() {
        let (first, second) = (add("rm x"), add("rm y"))
        clock.advance(.milliseconds(499))
        #expect(!queue.startHold(first))
        clock.advance(.milliseconds(1))
        #expect(!queue.startHold(second))
        #expect(!queue.startHold(UUID()))
        clock.advance(.seconds(2))
        #expect(!queue.answer(first, .allow))
        #expect(!queue.answer(second, .allow))
        #expect(answers.all.isEmpty)
    }

    // MARK: "Don't ask again"

    /// "touch x", for which the suggestion with the number 1 can be offered.
    @discardableResult
    private func addWithRule() throws -> UUID {
        let id = UUID()
        let event = try HookEvent(agent: .claude, json: Data(Sample.withSuggestions().utf8))
        let message = BridgeMessage(id: UUID(), agent: .claude, event: event.name, needsReply: true, payload: event.payload, origin: Origin())
        queue.enqueue(PermissionRequest(message: message, connectionID: id)!, reply: answers.record("touch"))
        show()
        return id
    }

    @Test func `"always" waits like a plain "allow"`() throws {
        let id = try addWithRule()
        #expect(!queue.answer(id, .allowAlways(rule: 1)), "not in the first half second")
        clock.advance(.milliseconds(500))
        queue.isPaused = true
        #expect(!queue.answer(id, .allowAlways(rule: 1)), "not while the screen is locked")
        queue.isPaused = false
        show()
        #expect(!queue.answer(id, .allowAlways(rule: 1)), "and not right after")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(id, .allowAlways(rule: 1)))
        #expect(answers.all == ["touch: allowAlways(rule: 1)"])
    }

    @Test func `only the rule that is shown can be meant`() throws {
        let id = try addWithRule()
        clock.advance(.milliseconds(500))
        for rule in [0, 2, -1] { #expect(!queue.answer(id, .allowAlways(rule: rule))) }
        #expect(answers.all.isEmpty)
        #expect(queue.answer(id, .allow))
        let plain = add("ls")
        clock.advance(.milliseconds(500))
        #expect(!queue.answer(plain, .allowAlways(rule: 0)))
    }

    @Test func `never for a dangerous request, however long it is held`() {
        let id = add("rm x")
        clock.advance(.milliseconds(500))
        #expect(queue.startHold(id))
        for _ in 0..<20 {
            clock.advance(.milliseconds(100))
            _ = queue.keepHold()
        }
        #expect(!queue.answer(id, .allowAlways(rule: 0)))
        #expect(answers.all.isEmpty)
    }

    @Test func `a call allowed for good is known when it starts, too`() throws {
        let first = try addWithRule(), second = try addWithRule()
        clock.advance(.milliseconds(500))
        #expect(queue.answer(first, .allowAlways(rule: 1)))
        queue.started(started("touch x", id: "1"))
        #expect(queue.items.map(\.id) == [second], "it was the one allowed here, not the one that still waits")
    }

    @Test func `the other answers need no hold`() {
        let first = addDangerous()
        #expect(queue.answer(first, .deny(message: nil)))
        let second = add("rm y")
        #expect(queue.answer(second, .deferToAgent))
        #expect(answers.all == ["rm x: deny(message: nil)", "rm y: deferToAgent"])
    }

    @Test(arguments: [[], [0.3], [0.899], [11.0], [0.5, 0.5], [11, 0.5]])
    func `without a pointer, one press or two at the wrong time do not allow`(pauses: [Double]) {
        let id = addDangerous()
        #expect(!queue.confirm(id))
        for pause in pauses {
            clock.advance(.seconds(pause))
            #expect(!queue.confirm(id))
        }
        #expect(!queue.answer(id, .allow))
        #expect(answers.all.isEmpty)
    }

    @Test(arguments: [0.9, 3, 10])
    func `without a pointer, a second press allows`(pause: Double) {
        let id = addDangerous()
        #expect(!queue.confirm(id))
        clock.advance(.seconds(pause))
        #expect(queue.confirm(id))
        #expect(answers.all == ["rm x: allow"])
    }

    @Test func `a first press counts for nothing else`() {
        let (first, second) = (add("rm x"), add("rm y"))
        #expect(!queue.confirm(first))
        clock.advance(.seconds(1))
        #expect(!queue.confirm(second))
        #expect(!queue.confirm(first))
        queue.withdraw(first)
        show()
        clock.advance(.seconds(1))
        #expect(!queue.confirm(second))
        queue.isPaused = true
        queue.isPaused = false
        show()
        clock.advance(.seconds(1))
        #expect(!queue.confirm(second))
        #expect(answers.all.isEmpty)
    }

    // MARK: Questions with choices

    private static let colours = ChoiceTests.input(ChoiceTests.question("Which colour?", ["Red", "Green"]))

    private func ask(_ input: JSONValue = Self.colours, event: String = "PermissionRequest", session: String? = "s", subagent: String? = nil) -> BridgeMessage {
        var payload: [String: JSONValue] = [
            "cwd": "/work/app", "tool_name": "AskUserQuestion", "tool_input": input, "transcript_path": "/work/s.jsonl",
        ]
        payload["session_id"] = session.map(JSONValue.string)
        payload["agent_id"] = subagent.map(JSONValue.string)
        return BridgeMessage(
            id: UUID(), agent: .claude, event: event, needsReply: event == "PermissionRequest", payload: .object(payload), origin: Origin()
        )
    }

    @discardableResult
    private func addChoice(_ name: String, _ input: JSONValue = Self.colours, isUnfolded: Bool = true) -> UUID {
        let id = UUID()
        queue.enqueue(PermissionRequest(message: ask(input), connectionID: id)!, reply: answers.record(name))
        if isUnfolded { queue.unfold(id) }
        show()
        return id
    }

    @Test func `a choice is answered by picking, once`() {
        let id = addChoice("a")
        #expect(queue.current?.choice?.questions.map(\.text) == ["Which colour?"])
        clock.advance(.seconds(1))
        #expect(queue.answer(id, .answer([[1]])))
        #expect(!queue.answer(id, .answer([[0]])))
        #expect(answers.all == ["a: answer([[1]])"])
    }

    @Test func `a click meant for another window picks nothing`() {
        let id = addChoice("a")
        clock.advance(.milliseconds(499))
        #expect(!queue.answer(id, .answer([[1]])))
        clock.advance(.milliseconds(1))
        #expect(queue.answer(id, .answer([[1]])))
    }

    @Test(arguments: [HookDecision.allow, .allowAlways(rule: 0), .deny(message: nil), .answer([]), .answer([[2]]), .answer([[0, 1]])])
    func `a choice takes nothing but a right pick`(decision: HookDecision) {
        let id = addChoice("a")
        clock.advance(.seconds(1))
        #expect(!queue.answer(id, decision))
        #expect(!queue.confirm(id))
        #expect(answers.all.isEmpty && queue.current?.id == id)
    }

    @Test func `a permission request takes no pick`() {
        let id = add("a")
        clock.advance(.seconds(1))
        #expect(!queue.answer(id, .answer([[0]])))
        #expect(answers.all.isEmpty)
    }

    @Test func `an agent that may not go on is worse off than one that asks`() {
        addChoice("q1")
        addChoice("q2", ChoiceTests.input(ChoiceTests.question("Which size?", ["S", "M"])))
        clock.advance(.seconds(1))
        let a = add("a"), b = add("b")
        #expect(queue.items.map { $0.choice?.questions[0].text ?? $0.headline } == ["a", "b", "Which colour?", "Which size?"])
        // It has just come under the pointer.
        #expect(!queue.answer(a, .allow))
        clock.advance(.seconds(1))
        #expect(queue.answer(a, .allow))
        show()
        clock.advance(.seconds(1))
        #expect(queue.answer(b, .allow))
        // The same for the question that comes back.
        show()
        #expect(!queue.answer(queue.current!.id, .answer([[0]])))
        clock.advance(.seconds(1))
        #expect(queue.answer(queue.current!.id, .answer([[0]])))
        #expect(answers.all == ["a: allow", "b: allow", "q1: answer([[0]])"])
    }

    /// The answer is part of the input then.
    @Test func `a choice made in the agent's window leaves the panel`() {
        addChoice("a")
        guard case .object(var input) = Self.colours else { return }
        input["answers"] = .object(["Which colour?": "Red"])
        input["annotations"] = .object([:])
        queue.settle(by: ask(.object(input), event: "PostToolUse", session: "another"))
        queue.settle(by: ask(.object(input), event: "PostToolUse", subagent: "b"))
        queue.settle(by: ask(ChoiceTests.input(ChoiceTests.question("Which size?", ["S", "M"])), event: "PostToolUse"))
        #expect(answers.all.isEmpty)
        queue.settle(by: ask(.object(input), event: "PostToolUse"))
        #expect(answers.all == ["a: deferToAgent"])
    }

    @Test func `the end of the turn settles a choice as well`() {
        addChoice("a")
        queue.settle(by: message("PostToolBatch", nil))
        #expect(answers.all == ["a: deferToAgent"])
    }

    /// Nobody has told when Claude Code writes that line for a question: it may come before the answer.
    @Test func `the transcript says nothing about a choice`() {
        #expect(PermissionRequest(message: ask(), connectionID: UUID())?.transcriptPath == nil)
    }

    @Test func `a choice that cannot be shown whole goes back at once`() {
        let odd = ChoiceTests.input(ChoiceTests.question("Which?", ["A", "A"]))
        #expect(PermissionRequest(message: ask(odd), connectionID: UUID()) == nil)
        #expect(PermissionRequest(message: ask(), connectionID: UUID())?.danger == nil)
        #expect(PermissionRequest(message: ask(), connectionID: UUID())?.lastingRule == nil)
    }

    // MARK: Behind the eyes

    /// Somebody who is with the agent already sees the question there.
    @Test func `a question need not open, and waits behind the eyes until you ask for it`() {
        queue.mayOpen = { _ in false }
        let id = addChoice("a")
        #expect(queue.onScreen == nil && queue.current?.id == id && queue.behindEyes.map(\.id) == [id])
        clock.advance(.seconds(1))
        #expect(!queue.answer(id, .answer([[0]])))
        queue.open()
        #expect(queue.onScreen?.id == id && queue.behindEyes.isEmpty)
        queue.didShow(id)
        #expect(!queue.answer(id, .answer([[0]])))
        clock.advance(.seconds(1))
        #expect(queue.answer(id, .answer([[0]])))
    }

    /// Claude Code asks for it in its own window as well. Codex shows nothing there while our hook waits.
    @Test func `a permission request need not open where the agent asks for it itself`() {
        queue.mayOpen = { _ in false }
        let claude = add("a")
        #expect(queue.onScreen == nil && queue.behindEyes.map(\.id) == [claude])
        let codex = add("b", agent: .codex)
        #expect(queue.onScreen?.id == codex && queue.behindEyes.map(\.id) == [claude])
        queue.putAway(codex)
        #expect(queue.onScreen?.id == codex)
        clock.advance(.seconds(1))
        #expect(!queue.answer(claude, .allow))
        #expect(queue.answer(codex, .allow))
        queue.open()
        show()
        #expect(!queue.answer(claude, .allow))
        clock.advance(.seconds(1))
        #expect(queue.answer(claude, .allow) && answers.all == ["b: allow", "a: allow"])
    }

    /// You look at its window, and nothing would be there.
    @Test func `one that shows nothing meanwhile asks itself when you are with it`() {
        queue.isInSight = { _ in true }
        add("a", agent: .codex)
        #expect(queue.items.isEmpty && answers.all == ["a: deferToAgent"])
        let claude = add("b")
        #expect(queue.items.map(\.id) == [claude] && answers.all.count == 1)
    }

    @Test func `later puts a question behind the eyes, and the next one comes`() {
        let first = addChoice("a"), second = addChoice("b", ChoiceTests.input(ChoiceTests.question("Which size?", ["S", "M"])))
        clock.advance(.seconds(1))
        queue.putAway(first)
        #expect(queue.onScreen?.id == second && queue.behindEyes.map(\.id) == [first])
        // It has just come under the pointer.
        #expect(!queue.answer(second, .answer([[0]])))
        queue.unfold(second)
        queue.didShow(second)
        clock.advance(.seconds(1))
        #expect(!queue.answer(first, .answer([[0]])))
        #expect(queue.answer(second, .answer([[0]])))
        #expect(queue.onScreen == nil && queue.items.count == 1)
        queue.settle(by: message("PostToolBatch", nil))
        #expect(queue.items.isEmpty && queue.behindEyes.isEmpty)
    }

    /// With all its choices it takes a third of the screen. That is only for those who have asked for it.
    @Test func `a question comes folded, and you unfold it`() {
        let id = addChoice("a", isUnfolded: false)
        #expect(queue.onScreen?.id == id && !queue.isUnfolded(id))
        clock.advance(.seconds(1))
        // Nobody has seen what there is to pick.
        #expect(!queue.answer(id, .answer([[0]])))
        queue.unfold(id)
        #expect(queue.isUnfolded(id))
        // The rows have just come under the pointer.
        #expect(!queue.answer(id, .answer([[0]])))
        queue.didShow(id)
        clock.advance(.seconds(1))
        #expect(queue.answer(id, .answer([[0]])))
        #expect(!queue.isUnfolded(id))
    }

    @Test func `asked for from behind the eyes it is unfolded, and folded again when you put it away`() {
        let id = addChoice("a", isUnfolded: false)
        queue.putAway(id)
        queue.open()
        #expect(queue.onScreen?.id == id && queue.isUnfolded(id))
        queue.putAway(id)
        #expect(!queue.isUnfolded(id))
    }

    /// Opening the app in Finder does that, also while the small question is there.
    @Test func `unfolded in any way, its choices have to be looked at first`() {
        let id = addChoice("a", isUnfolded: false)
        clock.advance(.seconds(1))
        queue.open()
        #expect(queue.isUnfolded(id) && !queue.answer(id, .answer([[0]])))
        queue.didShow(id)
        clock.advance(.milliseconds(499))
        #expect(!queue.answer(id, .answer([[0]])))
        clock.advance(.milliseconds(1))
        // Nothing has changed, so it does not start anew.
        queue.open()
        #expect(queue.answer(id, .answer([[0]])))
    }

    @Test func `it stays unfolded while a permission request goes first`() {
        let id = addChoice("q", isUnfolded: false)
        queue.unfold(id)
        let a = add("a")
        clock.advance(.seconds(1))
        #expect(queue.answer(a, .allow) && queue.onScreen?.id == id && queue.isUnfolded(id))
    }

    @Test func `going to the agent puts away what it asks there as well`() {
        let a = addChoice("a"), b = add("b"), c = add("c", agent: .codex)
        queue.putAway { _ in true }
        #expect(queue.onScreen?.id == c && Set(queue.behindEyes.map(\.id)) == [a, b])
    }

    @Test func `in quiet mode all of them are behind the eyes`() {
        queue.isQuiet = true
        addChoice("a")
        add("b")
        #expect(queue.behindEyes.count == 2 && queue.onScreen == nil)
        queue.open()
        #expect(queue.behindEyes.isEmpty && queue.onScreen != nil)
    }

    // MARK: Access to apps

    /// Claude Code does not take an "allow" for it from a hook. A button that says so would lie, and one day it might not.
    @Test(arguments: [HookDecision.allow, .allowAlways(rule: 0), .answer([[0]])])
    func `access to an app cannot be given here, only refused or left to the agent`(decision: HookDecision) {
        let payload: [String: JSONValue] = [
            "cwd": "/work/app", "session_id": "s", "tool_name": "mcp__computer-use__request_access", "tool_input": .object(["apps": .array(["Notes"])]),
        ]
        let message = BridgeMessage(id: UUID(), agent: .claude, event: "PermissionRequest", needsReply: true, payload: .object(payload), origin: Origin())
        for (last, answer) in [(HookDecision.deny(message: nil), "deny(message: nil)"), (.deferToAgent, "deferToAgent")] {
            let id = UUID()
            queue.enqueue(PermissionRequest(message: message, connectionID: id)!, reply: answers.record("a"))
            show()
            clock.advance(.seconds(1))
            #expect(!queue.answer(id, decision))
            #expect(!queue.confirm(id))
            clock.advance(.seconds(2))
            #expect(!queue.confirm(id))
            #expect(queue.answer(id, last))
            #expect(answers.all.last == "a: " + answer)
        }
        #expect(answers.all.count == 2)
    }

    // MARK: Longer than our hook may wait

    @Test func `what Claude Code still asks in its window is not forgotten`() {
        var wentOn: [UUID] = []
        queue.onExpiry = { wentOn.append($0.id) }
        let early = add("a"), choice = addChoice("q"), late = add("b"), codex = add("c", agent: .codex)
        clock.advance(.seconds(300))
        queue.handle(.closed(early))
        clock.advance(.seconds(265))
        for id in [choice, late, codex] { queue.handle(.closed(id)) }
        #expect(wentOn == [choice, late])
        #expect(queue.items.isEmpty && answers.all.isEmpty)
        queue.handle(.closed(UUID()))
        #expect(wentOn.count == 2)
    }
}
