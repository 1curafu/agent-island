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
        _ event: String, _ command: String?, session: String? = "s", subagent: String? = nil, agent: AgentKind = .claude
    ) -> BridgeMessage {
        var payload: [String: JSONValue] = [:]
        payload["session_id"] = session.map(JSONValue.string)
        payload["agent_id"] = subagent.map(JSONValue.string)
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
        if let current = queue.current { queue.didShow(current.id) }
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

    @Test(arguments: ["PreToolUse", "UserPromptSubmit", "Notification", "SessionStart", "Whatever"])
    func `events that say nothing about it leave it alone`(event: String) {
        add("a")
        queue.settle(by: message(event, "a"))
        #expect(queue.items.count == 1)
    }
}
