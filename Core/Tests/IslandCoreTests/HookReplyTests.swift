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

    @Test(arguments: AgentKind.allCases, [HookDecision.allow, .allowAlways(rule: 1), .deny(message: "no"), .deferToAgent])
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

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
}
