/// Claude Code wants to use apps on this Mac, or the whole screen. Its tool for that does nothing but ask, in the agent's own
/// window, so allowing the tool allows no access yet.
struct AppAccess {
    /// Safe to display.
    let headline: String
    /// In the agent's words.
    let reason: String?
    /// The fields of its input that can be read off the two.
    let shown: Set<String>

    private static let screen = "mcp__computer-use__request_full_control"
    private static let apps: Set<String> = ["mcp__computer-use__request_access", "mcp__computer-use__request_teach_access"]

    init?(_ call: ToolCall, of agent: AgentKind) {
        guard agent == .claude, let tool = call.name else { return nil }
        let reason = call.input?["reason"]?.string.map { $0.prefix(1000).description.words } ?? ""
        self.reason = reason.isEmpty ? nil : reason.cut(to: 160)
        var shown: Set<String> = call.input?["reason"]?.string == nil ? [] : ["reason"]
        if tool == Self.screen {
            headline = "Wants to control the whole screen"
        } else if Self.apps.contains(tool) {
            var (names, isAll) = Self.names(call.input?["apps"])
            if isAll { shown.insert("apps") }
            // Which of them exactly is part of the question in the agent's window.
            for (name, fields) in Self.extras {
                let flags = fields.filter { if case .bool? = call.input?[$0] { true } else { false } }
                shown.formUnion(flags)
                if flags.contains(where: { call.input?[$0] == .bool(true) }) { names.append(name) }
            }
            headline = "Wants to use " + (names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1])
        } else {
            return nil
        }
        self.shown = shown
    }

    private static let extras = [("the clipboard", ["clipboardRead", "clipboardWrite"]), ("system shortcuts", ["systemKeyCombos"])]

    private static func names(_ apps: JSONValue?) -> (names: [String], isAll: Bool) {
        guard case .array(let apps)? = apps, !apps.isEmpty else { return (["an app"], apps == nil) }
        let all = apps.compactMap { ($0.string ?? $0["displayName"]?.string ?? $0["name"]?.string)?.prefix(200).description.words }
        guard all.count == apps.count, !all.contains("") else { return (["an app"], false) }
        let names = all.map { $0.cut(to: 60) }
        guard names.count <= 8 else { return (names.prefix(7) + ["\(names.count - 7) more"], false) }
        // Only plain names: an object could say more than its name.
        return (names, names == all && apps.allSatisfy { $0.string != nil })
    }
}
