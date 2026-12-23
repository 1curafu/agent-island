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

    @discardableResult
    private func add(_ name: String) -> UUID {
        let id = UUID()
        let message = BridgeMessage(
            id: UUID(), agent: .claude, event: "PermissionRequest", needsReply: true,
            payload: .object(["tool_name": "Bash", "tool_input": .object(["command": .string(name)])]), origin: Origin()
        )
        queue.enqueue(PermissionRequest(message: message, connectionID: id)!, reply: answers.record(name))
        return id
    }

    @Test func `first in, first shown, answered once`() {
        let (a, b) = (add("a"), add("b"))
        #expect(queue.current?.id == a)
        #expect(queue.items.map(\.id) == [a, b])

        clock.advance(.milliseconds(500))
        #expect(queue.answer(a, .allow))
        #expect(queue.current?.id == b)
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
        #expect(!queue.answer(b, .allow), "a double click must not allow the next one")
        clock.advance(.milliseconds(500))
        #expect(queue.answer(b, .allow))
    }

    @Test func `the half second starts again when the current request is withdrawn`() {
        let (a, b) = (add("a"), add("b"))
        clock.advance(.seconds(5))
        queue.withdraw(a)
        #expect(queue.current?.id == b)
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
        clock.advance(.seconds(60))
        queue.isPaused = false
        #expect(!queue.answer(a, .allow))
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
        #expect(queue.armsAt == start + .milliseconds(3500))
        queue.withdraw(a)
        #expect(queue.armsAt == nil)
    }
}
