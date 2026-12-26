/// Claude Code wants to use apps on this Mac, or the whole screen.
///
/// Only a person may say yes to that, and only in the agent's own window: Claude Code ignores an "allow" of a hook for it, and
/// goes on asking. A "deny" counts. So it can be refused here, but never allowed.
struct AppAccess {
    /// Safe to display.
    let headline: String
    /// In the agent's words.
    let reason: String?

    private static let screen = "mcp__computer-use__request_full_control"
    private static let apps: Set<String> = ["mcp__computer-use__request_access", "mcp__computer-use__request_teach_access"]
    private static let extras = [("the clipboard", ["clipboardRead", "clipboardWrite"]), ("system shortcuts", ["systemKeyCombos"])]

    init?(_ call: ToolCall, of agent: AgentKind) {
        guard agent == .claude, let tool = call.name else { return nil }
        if tool == Self.screen {
            headline = "Wants to control the whole screen"
        } else if Self.apps.contains(tool) {
            let extras = Self.extras.filter { $0.1.contains { call.input?[$0] == .bool(true) } }.map(\.0)
            let names = Self.names(call.input?["apps"]) + extras
            headline = "Wants to use " + (names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1])
        } else {
            return nil
        }
        let reason = call.input?["reason"]?.string?.prefix(1000).description.words ?? ""
        self.reason = reason.isEmpty ? nil : reason.cut(to: 160)
    }

    private static func names(_ apps: JSONValue?) -> [String] {
        guard case .array(let apps)? = apps, !apps.isEmpty else { return ["an app"] }
        let names = apps.compactMap { ($0.string ?? $0["displayName"]?.string ?? $0["name"]?.string)?.prefix(200).description.words.cut(to: 60) }
        guard names.count == apps.count, !names.contains("") else { return ["an app"] }
        return names.count <= 8 ? names : names.prefix(7) + ["\(names.count - 7) more"]
    }
}
