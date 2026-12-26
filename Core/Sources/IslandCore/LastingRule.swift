import Foundation

/// A rule Claude Code suggests with a request, and that "Don't ask again" may send back to it.
///
/// Claude Code also suggests to switch its mode or to open a folder. That allows more than the panel shows, so only rules
/// about the very thing that is asked for are offered, and only when all of what they allow can be read off them.
public struct LastingRule: Sendable, Equatable {
    /// Its place among the suggestions of the request. The app sends back nothing else.
    public let index: Int
    /// What it allows, in Claude Code's words.
    public let texts: [String]
    /// Forgotten with the session, and not kept in the project's settings.
    public let isForSession: Bool

    public init(index: Int, texts: [String], isForSession: Bool) {
        self.index = index
        self.texts = texts
        self.isForSession = isForSession
    }

    private static let maxLength = 120

    /// - Returns: the first suggestion that can be offered.
    static func offered(agent: AgentKind, payload: JSONValue, danger: Danger?) -> LastingRule? {
        guard agent == .claude, danger == nil, let tool = payload["tool_name"]?.string,
              case .array(let suggestions)? = payload["permission_suggestions"] else { return nil }
        for (index, suggestion) in suggestions.prefix(20).enumerated() {
            if let rule = LastingRule(suggestion, at: index, for: tool, in: payload["cwd"]?.string) { return rule }
        }
        return nil
    }

    private init?(_ suggestion: JSONValue, at index: Int, for tool: String, in folder: String?) {
        // A field we do not know could make it mean more than what is shown.
        guard case .object(let fields) = suggestion, Set(fields.keys) == ["type", "rules", "behavior", "destination"],
              fields["type"] == "addRules", fields["behavior"] == "allow", case .array(let rules)? = fields["rules"],
              (1...3).contains(rules.count) else { return nil }
        switch fields["destination"]?.string {
        case "session": isForSession = true
        case "localSettings": isForSession = false
        default: return nil
        }
        var texts: [String] = []
        for rule in rules {
            guard let text = Self.text(of: rule, for: tool, in: folder), text.visibleLine == text else { return nil }
            texts.append(text)
        }
        guard texts.reduce(0, { $0 + $1.count }) <= Self.maxLength else { return nil }
        self.index = index
        self.texts = texts
    }

    /// - Returns: what the rule allows, or `nil` when it must not be offered.
    private static func text(of rule: JSONValue, for tool: String, in folder: String?) -> String? {
        guard case .object(let fields) = rule, fields["toolName"]?.string == tool else { return nil }
        if tool == "Bash" {
            guard fields.count == 2, let command = fields["ruleContent"]?.string, isHarmless(command, in: folder) else { return nil }
            return command
        }
        // Rules for such a tool have no content, or they never apply.
        guard fields.count == 1, tool.hasPrefix("mcp__"), !tool.contains("*") else { return nil }
        let parts = tool.dropFirst("mcp__".count).split(separator: "__", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        return parts.joined(separator: " · ")
    }

    /// Without a "*" a rule stands for one command, and with one at the end for all that start like it. A "*" anywhere else
    /// stands for any text, also for other programs and options.
    private static func isHarmless(_ command: String, in folder: String?) -> Bool {
        guard command.count <= maxLength, !command.allSatisfy(\.isWhitespace) else { return false }
        guard command.contains("*") else { return !Danger.isFound(in: command, folder: folder) }
        guard command.hasSuffix(" *") || command.hasSuffix(":*") else { return false }
        return !Danger.couldFollow(prefix: String(command.dropLast(2)))
    }
}

extension HookEvent {
    /// The suggestion with this number, if it is the one the panel has offered. Judged here once more: the app only names it.
    func suggestion(offeredAs number: Int) -> JSONValue? {
        let message = BridgeMessage(id: UUID(), agent: agent, event: name, needsReply: true, payload: payload, origin: Origin())
        guard PermissionRequest(message: message, connectionID: message.id)?.lastingRule?.index == number,
              case .array(let suggestions)? = payload["permission_suggestions"], suggestions.indices.contains(number) else { return nil }
        return suggestions[number]
    }
}
