import Foundation
import IslandCore
import Testing

struct HookReplyTests {
    @Test(arguments: [
        (AgentKind.claude, HookDecision.allow, #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#),
        (.codex, .allow, #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#),
        (.claude, .deny(message: "no"), #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"no"}}}"#),
        (.codex, .deny(message: "no"), #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"no"}}}"#),
        (.claude, .deny(message: nil), #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied in Agent Island"}}}"#),
        (.codex, .deny(message: nil), #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied in Agent Island"}}}"#),
        (.antigravity, .allow, #"{"decision":"auto_approve"}"#),
        (.antigravity, .deny(message: "no"), #"{"decision":"deny","reason":"no"}"#),
        (.antigravity, .deny(message: nil), #"{"decision":"deny","reason":"Denied in Agent Island"}"#),
        (.antigravity, .deferToAgent, #"{"decision":"force_ask"}"#),
    ])
    func `each agent gets its own format`(agent: AgentKind, decision: HookDecision, expected: String) throws {
        let output = try #require(try Sample.reply(agent, decision))
        #expect(try json(output) == json(expected))
    }

    @Test(arguments: [AgentKind.claude, .codex])
    func `leaving the question to Claude Code or Codex prints nothing`(agent: AgentKind) throws {
        #expect(try Sample.reply(agent, .deferToAgent) == nil)
    }

    @Test(arguments: AgentKind.allCases, [HookDecision.allow, .allowAlways(rule: 1), .answer([[0]]), .deny(message: "no"), .deferToAgent])
    func `other events never get an answer`(agent: AgentKind, decision: HookDecision) throws {
        let stop = try HookEvent(agent: agent, json: Data(Sample.stop(agent).utf8))
        #expect(HookReply.output(for: stop, decision: decision) == nil)
    }

    // MARK: "Don't ask again"

    @Test func `Claude Code gets back its own entry, unchanged and alone`() throws {
        let event = try HookEvent(agent: .claude, json: Data(Sample.withSuggestions().utf8))
        let output = try #require(HookReply.output(for: event, decision: .allowAlways(rule: 1)))
        #expect(try json(output) == json("""
        {"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow","updatedPermissions":[\(Sample.rule)]}}}
        """))
        let once = try #require(HookReply.output(for: event, decision: .allow))
        #expect(!once.contains("updatedPermissions"))
    }

    @Test(arguments: [0, 2, -1, .max, .min])
    func `a number of something that was not offered allows nothing`(rule: Int) throws {
        let event = try HookEvent(agent: .claude, json: Data(Sample.withSuggestions().utf8))
        #expect(HookReply.output(for: event, decision: .allowAlways(rule: rule)) == nil)
    }

    @Test(arguments: AgentKind.allCases)
    func `without a suggestion, or for another agent, neither`(agent: AgentKind) throws {
        #expect(try Sample.reply(agent, .allowAlways(rule: 0)) ?? "" == Sample.failSafe(agent))
        let event = try HookEvent(agent: agent, json: Data(Sample.withSuggestions(agent).utf8))
        if agent != .claude { #expect(HookReply.output(for: event, decision: .allowAlways(rule: 1)) ?? "" == Sample.failSafe(agent)) }
    }

    // MARK: Questions with choices

    private static let asked = ChoiceTests.input(ChoiceTests.question("Which colour?", ["Red", "Green"]))

    private func event(_ tool: String, _ input: JSONValue, name: String = "PermissionRequest", agent: AgentKind = .claude) throws -> HookEvent {
        let fields: [String: JSONValue] = ["hook_event_name": .string(name), "tool_name": .string(tool), "tool_input": input]
        return try HookEvent(agent: agent, json: JSONEncoder().encode(JSONValue.object(fields)))
    }

    @Test func `an answer goes back with the questions it belongs to`() throws {
        let decision = try json(try #require(HookReply.output(for: try event("AskUserQuestion", Self.asked), decision: .answer([[1]]))))
        var input: [String: JSONValue] = ["answers": .object(["Which colour?": "Green"])]
        input["questions"] = Self.asked["questions"]
        #expect(decision == .object(["hookSpecificOutput": .object([
            "hookEventName": "PermissionRequest", "decision": .object(["behavior": "allow", "updatedInput": .object(input)]),
        ])]))
    }

    /// It would be an "allow" for something that is no question.
    @Test func `an answer to anything else says nothing`() throws {
        var bash: [String: JSONValue] = ["command": "rm -rf /"]
        bash["questions"] = Self.asked["questions"]
        #expect(HookReply.output(for: try event("Bash", .object(bash)), decision: .answer([[0]])) == nil)
        #expect(HookReply.output(for: try event("AskUserQuestion", Self.asked), decision: .answer([[2]])) == nil)
        #expect(HookReply.output(for: try event("AskUserQuestion", Self.asked, name: "Stop"), decision: .answer([[0]])) == nil)
        #expect(HookReply.output(for: try event("AskUserQuestion", Self.asked, agent: .codex), decision: .answer([[0]])) == nil)
        #expect(try Sample.reply(.antigravity, .answer([[0]])) == Sample.failSafe(.antigravity))
    }

    @Test(arguments: ["AskUserQuestion", "ExitPlanMode", "mcp__computer-use__request_access", "mcp__computer-use__request_full_control"], [HookDecision.allow, .allowAlways(rule: 0), .deferToAgent])
    func `a question, a plan and access to apps are never just allowed`(tool: String, decision: HookDecision) throws {
        #expect(HookReply.output(for: try event(tool, Self.asked), decision: decision) == nil)
    }

    @Test func `an answer counts as no allow`() { #expect(!HookDecision.answer([[0]]).allows) }

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
}
