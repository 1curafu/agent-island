import Foundation
import Testing
@testable import IslandCore

private func event(
    _ name: String, session: String? = "s", subagent: String? = nil, agent: AgentKind = .claude, tool: String? = nil, input: JSONValue? = nil,
    says text: String? = nil, app: String = "T"
) -> BridgeMessage {
    var payload: [String: JSONValue] = ["cwd": "/work/app"]
    payload["session_id"] = session.map(JSONValue.string)
    payload["agent_id"] = subagent.map(JSONValue.string)
    payload["tool_name"] = tool.map(JSONValue.string)
    payload["tool_input"] = input
    payload["last_assistant_message"] = text.map(JSONValue.string)
    return BridgeMessage(
        id: UUID(), agent: agent, event: name, needsReply: name == "PermissionRequest", payload: .object(payload), origin: Origin(termProgram: app)
    )
}

private let access = "mcp__computer-use__request_access"

struct NoticeTests {
    @Test(arguments: [AgentKind.claude, .codex])
    func `an agent that ends with a question`(agent: AgentKind) throws {
        let notice = try #require(Notice(message: event("Stop", agent: agent, says: "Done. Merge it?")))
        #expect(notice.kind == .question && notice.agent == agent && notice.project == "app")
        #expect(notice.headline == "Merge it?" && notice.note == "Done.")
        #expect(notice.origin.termProgram == "T")
    }

    @Test func `a choice that cannot be made on the panel`() throws {
        let odd = ChoiceTests.input(ChoiceTests.question("Which\none?", ["A", "A"]))
        let notice = try #require(Notice(message: event("PermissionRequest", tool: "AskUserQuestion", input: odd)))
        #expect(notice.kind == .choice && notice.headline == "Which one?")
        let empty = try #require(Notice(message: event("PermissionRequest", tool: "AskUserQuestion", input: .null)))
        #expect(empty.kind == .choice && empty.headline == "Has a question for you")
    }

    @Test func `a plan`() throws {
        let notice = try #require(Notice(message: event("PermissionRequest", tool: "ExitPlanMode", input: .object(["plan": "# Plan"]))))
        #expect(notice.kind == .plan && notice.headline == "Has a plan for you to review" && notice.note == nil)
    }

    @Test(arguments: [
        (JSONValue.array(["TextEdit"]), "Wants to use TextEdit"), (.array(["TextEdit", "Safari"]), "Wants to use TextEdit and Safari"),
        (.array(["A", "B", "C"]), "Wants to use A, B and C"), (.array(["A", "B", "C", "D", "E"]), "Wants to use A, B, C, D and E"),
        (.array([.object(["displayName": "TextEdit"])]), "Wants to use TextEdit"), (.array([.object(["name": "TextEdit"])]), "Wants to use TextEdit"),
        (.array([.number(1)]), "Wants to use an app"), (.array([]), "Wants to use an app"), (.null, "Wants to use an app"),
        (.array(["Text\u{202E}Edit"]), "Wants to use Text⟨U+202E⟩Edit"),
    ])
    func `access to apps`(apps: JSONValue, headline: String) throws {
        let notice = try #require(Notice(message: event("PreToolUse", tool: access, input: .object(["apps": apps, "reason": "To write a note"]))))
        #expect(notice.kind == .access && notice.headline == headline && notice.note == "To write a note")
    }

    @Test func `access to the whole screen`() throws {
        let notice = try #require(Notice(message: event("PreToolUse", tool: "mcp__computer-use__request_full_control", input: .object([:]))))
        #expect(notice.kind == .access && notice.headline == "Wants to control the whole screen" && notice.note == nil)
    }

    @Test func `everything else is none`() {
        for other in [
            event("Stop", says: "Done."), event("Stop"), event("Stop", session: nil, says: "Merge it?"), event("Stop", subagent: "b", says: "Merge it?"),
            event("SubagentStop", says: "Merge it?"), event("Stop", agent: .antigravity, says: "Merge it?"),
            event("PermissionRequest", tool: "Bash", input: .object(["command": "ls"])),
            event("PermissionRequest", tool: "AskUserQuestion", input: ChoiceTests.input(ChoiceTests.question("Which?", ["A", "B"]))),
            event("PreToolUse", tool: "AskUserQuestion"), event("PreToolUse", tool: "Bash"), event("PostToolUse", tool: access), event("PreToolUse", agent: .codex, tool: access),
        ] { #expect(Notice(message: other) == nil) }
    }

    // MARK: The end

    private let question = Notice(message: event("Stop", says: "Merge it?"))!
    private let wish = Notice(message: event("PreToolUse", tool: access, input: .null))!
    private let subagentsWish = Notice(message: event("PreToolUse", subagent: "b", tool: access, input: .null))!

    @Test(arguments: ["UserPromptSubmit", "SessionEnd", "Interrupt"])
    func `you go on, or the session ends`(name: String) {
        for notice in [question, wish, subagentsWish] {
            #expect(notice.ends(with: event(name)))
            #expect(!notice.ends(with: event(name, session: "other")))
            #expect(!notice.ends(with: event(name, session: nil)))
            #expect(!notice.ends(with: event(name, agent: .codex)))
        }
    }

    @Test(arguments: ["PreToolUse", "PermissionRequest", "PostToolUse", "PostToolUseFailure", "PostToolBatch", "Stop"])
    func `an agent that works again has no question any more`(name: String) {
        #expect(question.ends(with: event(name, tool: "Bash", says: "Done.")))
        #expect(!question.ends(with: event(name, subagent: "b", tool: "Bash")))
    }

    /// Another tool can run beside it.
    @Test func `access is over when it has been decided`() {
        #expect(!wish.ends(with: event("PostToolUse", tool: "Bash")))
        #expect(!wish.ends(with: event("PermissionRequest", tool: "Bash")))
        #expect(!wish.ends(with: event("PostToolUse", subagent: "b", tool: access)))
        #expect(wish.ends(with: event("PostToolUse", tool: access)))
        #expect(wish.ends(with: event("PostToolUseFailure", tool: access)))
        #expect(wish.ends(with: event("PostToolBatch")))
        #expect(wish.ends(with: event("Stop")))
        #expect(subagentsWish.ends(with: event("SubagentStop", subagent: "b")))
        #expect(subagentsWish.ends(with: event("Stop")))
        #expect(!subagentsWish.ends(with: event("PostToolBatch")))
    }

    @Test func `other events say nothing`() {
        #expect(!question.ends(with: event("SubagentStop", subagent: "b")))
        #expect(!question.ends(with: event("Notification")))
        #expect(!question.ends(with: event("SessionStart")))
    }
}

@MainActor
struct NoticesTests {
    private let notices = Notices(delay: { _ in .zero })

    private func ask(_ text: String = "Merge it?", session: String = "s", app: String = "T") {
        notices.handle(event("Stop", session: session, says: text, app: app))
    }

    @Test func `it opens, goes back into the eyes and can be opened again`() throws {
        ask()
        let id = try #require(notices.onScreen?.id)
        notices.putAway(id)
        #expect(notices.onScreen == nil && notices.items.map(\.id) == [id])
        notices.open()
        #expect(notices.onScreen?.id == id)
        notices.goTo(id)
        #expect(notices.onScreen == nil && notices.items.isEmpty)
    }

    @Test func `one after another`() throws {
        ask("One?", session: "1")
        ask("Two?", session: "2")
        #expect(notices.onScreen?.headline == "One?" && notices.behindOnScreen == 1)
        notices.putAway(try #require(notices.onScreen?.id))
        #expect(notices.onScreen?.headline == "Two?" && notices.items.count == 2 && notices.behindOnScreen == 0)
    }

    @Test func `a session has one, the newest`() {
        ask("One?")
        ask("Two?")
        #expect(notices.items.map(\.headline) == ["Two?"] && notices.onScreen?.headline == "Two?")
        ask("Done.")
        #expect(notices.items.isEmpty)
    }

    @Test func `in quiet mode only the eyes tell of it`() {
        notices.isQuiet = { true }
        ask()
        #expect(notices.onScreen == nil && notices.items.count == 1)
        notices.open()
        #expect(notices.onScreen != nil)
        notices.putAwayAll()
        #expect(notices.onScreen == nil && notices.items.count == 1)
    }

    /// A script's agent ends right after its last words, and access that you have given before is there at once.
    @Test func `what ends in the first moment never appears`() async throws {
        let slow = Notices(delay: { $0 == .question ? .milliseconds(60) : .milliseconds(30) })
        slow.handle(event("Stop", says: "Merge it?"))
        slow.handle(event("SessionEnd"))
        slow.handle(event("PreToolUse", session: "2", tool: access))
        slow.handle(event("PostToolUse", session: "2", tool: access))
        slow.handle(event("Stop", session: "3", says: "Merge it?"))
        #expect(slow.items.isEmpty)
        try await Task.sleep(for: .milliseconds(300))
        #expect(slow.items.count == 1)
    }

    // MARK: Where you are

    /// Apps are known by a number, as processes are.
    private func be(in app: String?) {
        notices.appOf = { $0.termProgram.map { Int32($0.utf8.reduce(0) { $0 + Int($1) }) } }
        notices.appInFront = { app.map { Int32($0.utf8.reduce(0) { $0 + Int($1) }) } }
    }

    @Test func `in the agent's app already it does not open`() {
        be(in: "T")
        ask()
        #expect(notices.onScreen == nil && notices.items.count == 1)
        ask(session: "2", app: "other")
        #expect(notices.onScreen?.session == "2")
    }

    /// The owner's word: in the app that asks, nothing slides out. But one of another session is news there.
    @Test func `another session of the same app does not open either, but it calls`() {
        be(in: "T")
        notices.handle(event("UserPromptSubmit", session: "1", app: "T"))
        ask(session: "1")
        ask(session: "2")
        #expect(notices.onScreen == nil && notices.items.count == 2)
        #expect(notices.items.map(notices.isInSight) == [true, false])
    }

    @Test func `the same holds for requests`() {
        be(in: "T")
        let asked = PermissionRequest(message: event("PermissionRequest", session: "1", tool: "Bash", input: .object(["command": "ls"])), connectionID: UUID())!
        #expect(notices.isInApp(asked))
        // Nobody knows yet which session you are in.
        #expect(!notices.isInSight(asked))
        notices.handle(event("UserPromptSubmit", session: "2", app: "T"))
        #expect(notices.isInApp(asked) && !notices.isInSight(asked))
        notices.handle(event("UserPromptSubmit", session: "1", app: "T"))
        #expect(notices.isInApp(asked) && notices.isInSight(asked))
        be(in: "other")
        #expect(!notices.isInApp(asked) && !notices.isInSight(asked))
    }

    @Test func `a subagent's prompt is not yours`() {
        be(in: "T")
        notices.handle(event("UserPromptSubmit", session: "1", app: "T"))
        notices.handle(event("UserPromptSubmit", session: "2", subagent: "b", app: "T"))
        ask(session: "2")
        #expect(notices.items.map(notices.isInSight) == [false])
    }

    @Test func `going to the agent's app puts away all of that app`() throws {
        be(in: "other")
        ask(session: "1")
        ask(session: "2")
        ask(session: "3", app: "third")
        be(in: "T")
        notices.appCameToFront()
        #expect(notices.onScreen?.session == "3" && notices.behindOnScreen == 0 && notices.items.count == 3)
        be(in: "other")
        notices.open()
        // To answer the first one there.
        notices.goTo(try #require(notices.onScreen?.id))
        be(in: "T")
        #expect(notices.onScreen?.session == "2" && !notices.isInSight(notices.items[0]))
    }

    @Test func `the eyes close once somebody has been with that agent for a while`() {
        be(in: "T")
        ask(session: "1")
        ask(session: "2", app: "other")
        notices.wasSeen(for: .seconds(19))
        #expect(notices.items.count == 2)
        notices.wasSeen(for: .seconds(1))
        #expect(notices.items.map(\.session) == ["2"])
    }

    /// You may not have looked at that one. But it does not wait all day either.
    @Test func `beside another session of the same app it takes five minutes`() {
        be(in: "T")
        notices.handle(event("UserPromptSubmit", session: "1", app: "T"))
        ask(session: "2")
        for _ in 0..<149 { notices.wasSeen(for: .seconds(2)) }
        #expect(notices.items.count == 1)
        for _ in 0..<2 { notices.wasSeen(for: .seconds(2)) }
        #expect(notices.items.isEmpty)
    }

    @Test func `an agent whose app has ended waits no more`() {
        ask(session: "1")
        ask(session: "2")
        let first = notices.items[0].id
        notices.removeAll { $0.id == first }
        #expect(notices.items.count == 1 && notices.onScreen?.id == notices.items[0].id)
    }

    /// The panel leads there by itself then, and need not say so once more.
    @Test func `allowing access takes you to the agent`() {
        be(in: "other")
        notices.handle(event("PreToolUse", session: "1", tool: access, input: .null))
        ask(session: "2")
        #expect(notices.onScreen?.session == "1")
        notices.goTo(PermissionRequest(message: event("PermissionRequest", session: "1", tool: access, input: .null), connectionID: UUID())!)
        #expect(notices.onScreen?.session == "2" && notices.items.count == 2)
        // One wish, told of twice.
        let wish = PermissionRequest(message: event("PermissionRequest", session: "1", tool: access, input: .null), connectionID: UUID())!
        #expect(notices.items(besides: [wish]).map(\.session) == ["2"] && notices.items(besides: []).count == 2)
        be(in: "T")
        notices.wasSeen(for: .seconds(20))
        #expect(notices.items.map(\.session) == ["2"])
    }

    // MARK: A request that our hook could not wait for any longer

    private func request(_ tool: String, _ input: JSONValue) -> PermissionRequest {
        PermissionRequest(message: event("PermissionRequest", tool: tool, input: input), connectionID: UUID())!
    }

    @Test func `it goes on in the agent's window, and the eyes with it`() {
        notices.wentOn(request("AskUserQuestion", ChoiceTests.input(ChoiceTests.question("Which one?", ["A", "B"]))))
        #expect(notices.items.map(\.kind) == [.choice] && notices.items[0].headline == "Which one?")
        notices.handle(event("PostToolUse", tool: "AskUserQuestion"))
        #expect(notices.items.isEmpty)
        notices.wentOn(request("Bash", .object(["command": "npm\ntest"])))
        #expect(notices.items.map(\.kind) == [.permission] && notices.items[0].headline == "npm test")
        #expect(notices.items[0].note == "Still waits for your permission")
        notices.handle(event("PostToolUse", tool: "Read"))
        #expect(notices.items.count == 1)
        notices.handle(event("PostToolBatch"))
        #expect(notices.items.isEmpty)
    }
}
