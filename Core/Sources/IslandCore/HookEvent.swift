import Foundation

public enum AgentKind: String, Codable, Sendable, CaseIterable {
    case claude, codex, antigravity
}

public enum HookEventError: Error, Equatable {
    case notAnObject
    case missingName
}

/// What an agent wrote to the hook's stdin.
public struct HookEvent: Sendable, Equatable {
    public let agent: AgentKind
    public let name: String
    public let payload: JSONValue

    public init(agent: AgentKind, json: Data) throws(HookEventError) {
        guard let payload = try? JSONDecoder().decode(JSONValue.self, from: json), case .object = payload else {
            throw .notAnObject
        }
        // Claude Code and Codex use snake case, Antigravity camel case.
        guard let name = (payload["hook_event_name"] ?? payload["hookEventName"])?.string, !name.isEmpty else {
            throw .missingName
        }
        self.agent = agent
        self.name = name
        self.payload = payload
    }

    /// Antigravity has no event of its own for permissions: it asks before every matching tool.
    public var isPermissionRequest: Bool {
        switch agent {
        case .claude, .codex: name == "PermissionRequest"
        case .antigravity: name == "PreToolUse"
        }
    }

    public var sessionID: String? {
        (payload["session_id"] ?? payload["conversationId"])?.string
    }

    public var cwd: String? {
        payload["cwd"]?.string
    }
}
