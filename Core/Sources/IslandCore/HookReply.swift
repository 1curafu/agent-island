import Foundation

public enum HookDecision: Sendable, Equatable {
    case allow
    case deny(message: String?)
    /// Allows nothing: the agent asks in its own window.
    case deferToAgent
}

/// A decision in the words of the agent that asked.
public enum HookReply {
    /// The text for the hook's stdout; `nil` means print nothing.
    public static func output(agent: AgentKind, isPermissionRequest: Bool, decision: HookDecision) -> String? {
        // Codex reports any output on its other events as a failed hook.
        guard isPermissionRequest else { return nil }

        switch agent {
        case .claude, .codex:
            switch decision {
            case .allow: return permissionRequest(["behavior": "allow"])
            case .deny(let message): return permissionRequest(["behavior": "deny", "message": .string(message ?? defaultMessage)])
            case .deferToAgent: return nil
            }
        case .antigravity:
            switch decision {
            case .allow: return text(["decision": "auto_approve"]) ?? antigravityFailSafe
            case .deny(let message): return text(["decision": "deny", "reason": .string(message ?? defaultMessage)]) ?? antigravityFailSafe
            // Never "ask" and never silence: in Auto mode both let the command run.
            case .deferToAgent: return antigravityFailSafe
            }
        }
    }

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
