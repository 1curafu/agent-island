import Foundation

public enum HookDecision: Sendable, Equatable {
    case allow
    /// Allows it and tells the agent not to ask again. The number is the place of the rule among the suggestions of the request.
    case allowAlways(rule: Int)
    case deny(message: String?)
    /// Answers a `Choice`: for each question the numbers of what was picked.
    case answer([[Int]])
    /// Allows nothing: the agent asks in its own window.
    case deferToAgent

    public var allows: Bool {
        switch self {
        case .allow, .allowAlways: true
        case .deny, .answer, .deferToAgent: false
        }
    }
}

/// A decision in the words of the agent that asked.
public enum HookReply {
    /// The text for the hook's stdout; `nil` means print nothing.
    public static func output(for event: HookEvent, decision: HookDecision) -> String? {
        // Codex reports any output on its other events as a failed hook.
        guard event.isPermissionRequest else { return nil }

        switch event.agent {
        case .claude, .codex:
            let call = ToolCall(agent: event.agent, payload: event.payload)
            let mayBeAllowed = !PermissionRequest.isQuestion(call) && AppAccess(call, of: event.agent) == nil
            switch decision {
            case .allow where mayBeAllowed: return permissionRequest(["behavior": "allow"])
            case .deny(let message): return permissionRequest(["behavior": "deny", "message": .string(message ?? defaultMessage)])
            case .allowAlways(let rule) where mayBeAllowed:
                // The entry comes from what the agent has sent. Nothing else can get into its settings.
                guard let entry = event.suggestion(offeredAs: rule) else { return nil }
                return permissionRequest(["behavior": "allow", "updatedPermissions": .array([entry])])
            case .answer(let picks):
                // Put together from what the agent has sent, and only for the tool that does nothing but ask.
                guard event.agent == .claude, call.name == Choice.tool, let input = Choice.input(call.input, answeredWith: picks) else { return nil }
                return permissionRequest(["behavior": "allow", "updatedInput": input])
            case .allow, .allowAlways, .deferToAgent: return nil
            }
        case .antigravity:
            switch decision {
            case .allow: return text(["decision": "auto_approve"]) ?? antigravityFailSafe
            case .deny(let message): return text(["decision": "deny", "reason": .string(message ?? defaultMessage)]) ?? antigravityFailSafe
            // Never "ask" and never silence: in Auto mode both let the command run.
            case .deferToAgent, .allowAlways, .answer: return antigravityFailSafe
            }
        }
    }

    /// For what cannot even be read: the agent asks in its own window.
    static func failSafe(for agent: AgentKind) -> String? { agent == .antigravity ? antigravityFailSafe : nil }

    static let antigravityFailSafe = #"{"decision":"force_ask"}"#
    private static let defaultMessage = "Denied in Agent Island"

    private static func permissionRequest(_ decision: [String: JSONValue]) -> String? {
        text(["hookSpecificOutput": .object(["hookEventName": "PermissionRequest", "decision": .object(decision)])])
    }

    private static func text(_ fields: [String: JSONValue]) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(JSONValue.object(fields))).map { String(decoding: $0, as: UTF8.self) }
    }
}
