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
        let output = try #require(HookReply.output(agent: agent, isPermissionRequest: true, decision: decision))
        #expect(try json(output) == json(expected))
    }

    @Test(arguments: [AgentKind.claude, .codex])
    func `leaving the question to Claude Code or Codex prints nothing`(agent: AgentKind) {
        #expect(HookReply.output(agent: agent, isPermissionRequest: true, decision: .deferToAgent) == nil)
    }

    @Test(arguments: AgentKind.allCases, [HookDecision.allow, .deny(message: "no"), .deferToAgent])
    func `other events never get an answer`(agent: AgentKind, decision: HookDecision) {
        #expect(HookReply.output(agent: agent, isPermissionRequest: false, decision: decision) == nil)
    }

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
}
