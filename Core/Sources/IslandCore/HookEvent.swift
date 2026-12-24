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
        guard let payload = try? JSONDecoder().decode(Payload.self, from: json).value else { throw .notAnObject }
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

/// The agent's JSON without what its tools returned: that can be megabytes from outside, and nobody here reads it.
private struct Payload: Decodable {
    private static let results: Set<String> = ["tool_response", "tool_calls"]

    let value: JSONValue

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var fields: [String: JSONValue] = [:]
        for key in container.allKeys where !Self.results.contains(key.stringValue) {
            fields[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
        value = .object(fields)
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
