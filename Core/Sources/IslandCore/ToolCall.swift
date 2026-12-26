/// The tool an agent wants to use, and with what.
struct ToolCall: Equatable {
    let name: String?
    let input: JSONValue?

    init(agent: AgentKind, payload: JSONValue) {
        switch agent {
        case .claude, .codex:
            name = payload["tool_name"]?.string
            input = payload["tool_input"]
        case .antigravity:
            name = payload["toolCall"]?["name"]?.string
            input = payload["toolCall"]?["args"]
        }
    }

    init(_ started: StartedCall) {
        name = started.tool
        input = started.input
    }
}

/// A tool that changes one file: which fields of its input say what.
struct EditTool {
    let path: String
    /// `nil` when it knows only the new text.
    let old: String?
    let new: String
    /// The new text is all there is in the file afterwards.
    var isWholeFile: Bool { ["content", "Content"].contains(new) }

    init?(_ name: String, of agent: AgentKind) {
        switch (agent, name) {
        case (.claude, "Edit"): (path, old, new) = ("file_path", "old_string", "new_string")
        case (.claude, "Write"): (path, old, new) = ("file_path", nil, "content")
        case (.claude, "NotebookEdit"): (path, old, new) = ("notebook_path", nil, "new_source")
        case (.antigravity, "write_file"): (path, old, new) = ("Path", nil, "Content")
        case (.antigravity, "edit_file"): (path, old, new) = ("Path", nil, "Replacement")
        default: return nil
        }
    }
}
