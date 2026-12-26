import Foundation
import Testing
@testable import IslandCore

private func event(
    _ name: String, session: String? = "s", subagent: String? = nil, agent: AgentKind = .claude, tool: String? = nil, input: JSONValue? = nil,
    says text: String? = nil
) -> BridgeMessage {
    var payload: [String: JSONValue] = ["cwd": "/work/app"]
    payload["session_id"] = session.map(JSONValue.string)
    payload["agent_id"] = subagent.map(JSONValue.string)
    payload["tool_name"] = tool.map(JSONValue.string)
    payload["tool_input"] = input
    payload["last_assistant_message"] = text.map(JSONValue.string)
    return BridgeMessage(
        id: UUID(), agent: agent, event: name, needsReply: name == "PermissionRequest", payload: .object(payload), origin: Origin(termProgram: "T")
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
        (.array(["A", "B", "C"]), "Wants to use A, B and C"), (.array(["A", "B", "C", "D", "E"]), "Wants to use A, B, C and 2 more"),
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

    private func ask(_ text: String = "Merge it?", session: String = "s") async {
        notices.handle(event("Stop", session: session, says: text))
        await appear()
    }

    private func appear() async { for _ in 0..<20 { await Task.yield() } }

    @Test func `it opens, goes back into the eyes and can be opened again`() async throws {
        await ask()
        let id = try #require(notices.onScreen?.id)
        notices.putAway(id)
        #expect(notices.onScreen == nil && notices.items.map(\.id) == [id])
        notices.open()
        #expect(notices.onScreen?.id == id)
        notices.remove(id)
        #expect(notices.onScreen == nil && notices.items.isEmpty)
    }

    @Test func `one after another`() async throws {
        await ask("One?", session: "1")
        await ask("Two?", session: "2")
        #expect(notices.onScreen?.headline == "One?")
        notices.putAway(try #require(notices.onScreen?.id))
        #expect(notices.onScreen?.headline == "Two?" && notices.items.count == 2)
    }

    @Test func `a session has one, the newest`() async {
        await ask("One?")
        await ask("Two?")
        #expect(notices.items.map(\.headline) == ["Two?"] && notices.onScreen?.headline == "Two?")
        await ask("Done.")
        #expect(notices.items.isEmpty)
    }

    @Test func `where it may not open, only the eyes tell of it`() async {
        notices.mayOpen = { _ in false }
        await ask()
        #expect(notices.onScreen == nil && notices.items.count == 1)
        notices.open()
        #expect(notices.onScreen != nil)
    }

    @Test func `quiet mode puts away what is open`() async {
        await ask()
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

    @Test func `the eyes close once somebody has been in the agent's app for a while`() async {
        await ask(session: "1")
        await ask(session: "2")
        let first = notices.items[0].id
        notices.wasSeen(for: .seconds(12)) { $0.id == first }
        notices.wasSeen(for: .seconds(6)) { $0.id == first }
        #expect(notices.items.count == 2)
        notices.wasSeen(for: .seconds(2)) { $0.id == first }
        #expect(notices.items.count == 1 && notices.items[0].id != first)
    }

    @Test func `an agent whose app has ended waits no more`() async {
        await ask(session: "1")
        await ask(session: "2")
        let first = notices.items[0].id
        notices.removeAll { $0.id == first }
        #expect(notices.items.count == 1 && notices.onScreen?.id == notices.items[0].id)
    }
}
