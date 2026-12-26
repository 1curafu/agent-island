import Foundation

public enum AgentKind: String, Codable, Sendable, CaseIterable {
    case claude, codex, antigravity

    /// Its own window asks while our hook waits, and whoever answers first wins. The others show nothing until we have
    /// answered or given up.
    public var asksMeanwhile: Bool { self == .claude }
}

public enum HookEventError: Error, Equatable {
    case notAnObject
    case missingName
    /// What we would show is not what the agent sent.
    case notFaithful
}

/// What an agent wrote to the hook's stdin.
public struct HookEvent: Sendable, Equatable {
    public let agent: AgentKind
    public let name: String
    public let payload: JSONValue

    public init(agent: AgentKind, json: Data) throws(HookEventError) {
        guard let name = try? JSONDecoder().decode(Name.self, from: json).value else { throw .notAnObject }
        guard !name.isEmpty else { throw .missingName }
        self.agent = agent
        self.name = name

        if Self.isPermissionRequest(agent, name) {
            guard let payload = try? JSONDecoder().decode(JSONValue.self, from: json), payload.isFaithful(to: json) else {
                throw .notFaithful
            }
            self.payload = payload
        } else {
            guard let payload = try? JSONDecoder().decode(WithoutTexts.self, from: json).value else { throw .notAnObject }
            self.payload = payload
        }
    }

    /// Antigravity has no event of its own for permissions: it asks before every matching tool.
    public var isPermissionRequest: Bool { Self.isPermissionRequest(agent, name) }

    private static func isPermissionRequest(_ agent: AgentKind, _ name: String) -> Bool {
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

/// Claude Code and Codex use snake case, Antigravity camel case. Empty when there is none.
private struct Name: Decodable {
    let value: String

    private enum Key: String, CodingKey { case snake = "hook_event_name", camel = "hookEventName" }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        let key: Key = container.contains(.snake) ? .snake : .camel
        value = (try? container.decode(String.self, forKey: key)) ?? ""
    }
}

/// The agent's JSON without what its tools returned and what people wrote to it. The first can be megabytes
/// from outside, the second is private, and nobody here reads either.
private struct WithoutTexts: Decodable {
    private static let texts: Set<String> = ["tool_response", "tool_calls", "prompt"]

    let value: JSONValue

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var fields: [String: JSONValue] = [:]
        for key in container.allKeys where !Self.texts.contains(key.stringValue) {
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

private extension JSONValue {
    /// Two things get lost in decoding without an error, and then the panel would show something other than
    /// what runs: of keys that are equal to Swift only one is left, and `Decimal` rounds after 38 digits.
    func isFaithful(to json: Data) -> Bool {
        var keys = 0, digits = 0
        var isInString = false, isEscaped = false
        return json.withUnsafeBytes { bytes in
            for byte in bytes {
                if isInString {
                    if isEscaped { isEscaped = false }
                    else if byte == UInt8(ascii: "\\") { isEscaped = true }
                    else if byte == UInt8(ascii: "\"") { isInString = false }
                    continue
                }
                switch byte {
                case UInt8(ascii: "\""): isInString = true
                case UInt8(ascii: ":"): keys += 1
                case UInt8(ascii: "0")...UInt8(ascii: "9"):
                    digits += 1
                    if digits > 38 { return false }
                    continue
                case UInt8(ascii: "."): continue
                default: break
                }
                digits = 0
            }
            return keys == keyCount
        }
    }

    private var keyCount: Int {
        switch self {
        case .object(let fields): fields.values.reduce(fields.count) { $0 + $1.keyCount }
        case .array(let values): values.reduce(0) { $0 + $1.keyCount }
        default: 0
        }
    }
}
