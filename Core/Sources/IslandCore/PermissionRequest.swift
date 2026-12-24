import Foundation

/// What the panel shows. Everything here is safe to display: hidden characters are spelled out.
public struct PermissionRequest: Sendable, Equatable, Identifiable {
    /// The connection the answer goes back over.
    public let id: UUID
    public let agent: AgentKind
    public let project: String
    /// What is being decided: the command, path or address.
    public let headline: String
    public let body: String?
    /// One line of explanation, sometimes in the agent's own words. It never replaces the headline.
    public let note: String
    /// Where the agent runs, to find the app to answer in.
    public let origin: Origin
    private let call: ToolCall
    private let turn: Turn

    /// Beyond this nobody reviews anything on a panel, and laying it out would freeze the app.
    private static let maxBytes = 100_000

    /// - Returns: `nil` when this cannot be decided with yes or no here; the caller leaves it to the agent.
    public init?(message: BridgeMessage, connectionID: UUID) {
        let call = ToolCall(message)
        guard let tool = call.name, !tool.isEmpty, !["AskUserQuestion", "ExitPlanMode"].contains(tool) else { return nil }
        let cwd = message.payload["cwd"]?.string
        let (headline, body, note) = Self.describe(tool, call.input, by: message.agent, cwd: cwd)
        guard headline.utf8.count + (body?.utf8.count ?? 0) <= Self.maxBytes else { return nil }

        id = connectionID
        agent = message.agent
        project = Self.folderName(cwd)?.visibleLine ?? message.agent.name
        self.headline = headline.visible
        self.body = body?.visible
        self.note = note
        origin = message.origin
        self.call = call
        turn = Turn(message)
    }

    /// Whether this later event of the same agent means that the request was answered there.
    func isSettled(by event: BridgeMessage) -> Bool {
        guard turn.session != nil, turn == Turn(event) else { return false }
        if event.isAboutOneTool { return call == ToolCall(event) }
        return ["PostToolBatch", "Stop", "SubagentStop"].contains(event.event)
    }

    /// Headline and body together.
    public var lineCount: Int {
        [headline, body].compactMap { $0 }.reduce(0) { $0 + $1.unicodeScalars.count { $0 == "\n" } + 1 }
    }

    /// Fields are looked up by agent and tool, never by guessing: what is shown has to be what runs.
    /// Arguments we do not know to be harmless go into the body.
    private static func describe(
        _ tool: String, _ input: JSONValue?, by agent: AgentKind, cwd: String?
    ) -> (headline: String, body: String?, note: String) {
        switch (agent, tool) {
        case (.claude, "Bash"), (.codex, "Bash"):
            guard let command = (input?["command"] ?? "").string else { break }
            let rest = arguments(input, except: ["command", "description", "timeout"])
            return (command.orEmptyMark, rest, input?["description"]?.string?.note ?? "Run a command")
        case (.antigravity, "run_command"):
            guard let command = (input?["CommandLine"] ?? "").string else { break }
            let rest = arguments(input, except: ["CommandLine", "toolSummary", "WaitMsBeforeAsync"])
            return (command.orEmptyMark, rest, "Run a command")
        case (.claude, "Edit"):
            if let edit = describeEdit(input, path: "file_path", old: "old_string", new: "new_string", cwd: cwd) { return edit }
        case (.claude, "Write"):
            if let edit = describeEdit(input, path: "file_path", new: "content", cwd: cwd) { return edit }
        case (.claude, "NotebookEdit"):
            if let edit = describeEdit(input, path: "notebook_path", new: "new_source", cwd: cwd) { return edit }
        case (.antigravity, "write_file"):
            if let edit = describeEdit(input, path: "Path", new: "Content", cwd: cwd) { return edit }
        case (.antigravity, "edit_file"):
            if let edit = describeEdit(input, path: "Path", new: "Replacement", cwd: cwd) { return edit }
        case (.codex, "apply_patch"):
            guard let patch = input?["command"]?.string else { break }
            return ("Patch", lines(patch, arguments(input, except: ["command"])), "Edit files")
        case (.claude, "WebFetch"):
            guard let address = input?["url"]?.string else { break }
            return (address.visibleLine, arguments(input, except: ["url", "prompt"]), "Open a page")
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.dropFirst("mcp__".count).split(separator: "__", maxSplits: 1)
                return (parts.joined(separator: " · ").visibleLine, arguments(input), "Use a connected tool")
            }
        }
        return (tool.visibleLine, arguments(input), "Use a tool")
    }

    private static func describeEdit(
        _ input: JSONValue?, path: String, old: String? = nil, new: String, cwd: String?
    ) -> (headline: String, body: String?, note: String)? {
        guard let file = input?[path]?.string else { return nil }
        let before = old.flatMap { input?[$0]?.string }
        let after = input?[new]?.string
        let change = lines(before?.prefixingLines("- "), after?.prefixingLines("+ "))
        // Without an old text the new one is the whole file.
        let text = change ?? (old == nil && after != nil ? "(empty)" : nil)
        let shown = [path, before == nil ? nil : old, after == nil ? nil : new].compactMap { $0 }
        return (shorten(file, in: cwd).visibleLine, lines(text, arguments(input, except: Set(shown))), "Edit a file")
    }

    private static func lines(_ parts: String?...) -> String? {
        let present = parts.compactMap { $0 }
        return present.isEmpty ? nil : present.joined(separator: "\n")
    }

    /// Switched off, these change nothing.
    private static let flags: Set<String> = ["replace_all", "run_in_background", "dangerouslyDisableSandbox"]

    private static func arguments(_ input: JSONValue?, except shown: Set<String> = []) -> String? {
        guard var input, input != .null else { return nil }
        if case .object(let fields) = input {
            let rest = fields.filter { key, value in !shown.contains(key) && !(flags.contains(key) && value == .bool(false)) }
            guard !rest.isEmpty else { return nil }
            input = .object(rest)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(input)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// A path with ".." stays as it is: if a folder in it is a link, tidying it up would name another file.
    private static func shorten(_ path: String, in cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty, !path.split(separator: "/").contains("..") else { return path }
        let folder = cwd.hasSuffix("/") ? cwd : cwd + "/"
        let rest = path.dropFirst(folder.count)
        return path.hasPrefix(folder) && !rest.isEmpty ? String(rest) : path
    }

    private static func folderName(_ cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        return cwd.split(separator: "/").last.map(String.init) ?? "/"
    }
}

extension AgentKind {
    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }
}

extension BridgeMessage {
    /// The tool it names has run, so somebody allowed it.
    var isAboutOneTool: Bool { event == "PostToolUse" || event == "PostToolUseFailure" }
}

/// Who asked. A subagent shares the session with the main agent but works on its own.
private struct Turn: Equatable {
    let agent: AgentKind
    let session: String?
    let subagent: String?

    init(_ message: BridgeMessage) {
        agent = message.agent
        session = message.payload["session_id"]?.string
        subagent = message.payload["agent_id"]?.string
    }
}

private struct ToolCall: Equatable {
    let name: String?
    let input: JSONValue?

    init(_ message: BridgeMessage) {
        let payload = message.payload
        switch message.agent {
        case .claude, .codex:
            name = payload["tool_name"]?.string
            input = payload["tool_input"]
        case .antigravity:
            name = payload["toolCall"]?["name"]?.string
            input = payload["toolCall"]?["args"]
        }
    }
}

extension String {
    /// Nothing stays hidden: characters that are invisible or reorder the text appear as ⟨U+202E⟩.
    var visible: String { spelledOut(keeping: ["\n", "\t"]) }

    /// The same for text that has no business containing line breaks, such as a path.
    var visibleLine: String { spelledOut(keeping: []) }

    fileprivate var orEmptyMark: String { allSatisfy(\.isWhitespace) ? "(empty command)" : self }

    /// `nil` for an empty text.
    fileprivate func prefixingLines(_ mark: String) -> String? {
        guard !isEmpty else { return nil }
        // By scalar: Swift counts "\r\n" as one character that is not equal to "\n".
        return unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { mark + String($0) }.joined(separator: "\n")
    }

    /// One short line, or `nil` when there is nothing to say.
    fileprivate var note: String? {
        let words = visible.split { $0.isWhitespace }.joined(separator: " ")
        guard !words.isEmpty else { return nil }
        return words.count > 120 ? words.prefix(119) + "…" : words
    }

    private func spelledOut(keeping allowed: Set<Unicode.Scalar>) -> String {
        var result = String.UnicodeScalarView()
        let scalars = Array(unicodeScalars)
        for (index, scalar) in scalars.enumerated() {
            let previous = index > 0 ? scalars[index - 1] : nil
            let next = index + 1 < scalars.count ? scalars[index + 1] : nil
            if allowed.contains(scalar) || !scalar.isHidden || scalar.isPartOfGlyph(after: previous, before: next) {
                result.append(scalar)
            } else {
                let hex = String(scalar.value, radix: 16, uppercase: true)
                let zeros = String(repeating: "0", count: max(0, 4 - hex.count))
                result.append(contentsOf: "⟨U+\(zeros)\(hex)⟩".unicodeScalars)
            }
        }
        return String(result)
    }
}

private extension Unicode.Scalar {
    var isHidden: Bool {
        switch properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: properties.isDefaultIgnorableCodePoint
        }
    }

    /// Joiners inside emoji and scripts that need them, and the "draw this as an emoji" mark.
    func isPartOfGlyph(after previous: Unicode.Scalar?, before next: Unicode.Scalar?) -> Bool {
        switch self {
        case "\u{200C}", "\u{200D}":
            guard let previous, let next else { return false }
            return !previous.isASCII && !next.isASCII
        case "\u{FE0E}", "\u{FE0F}":
            return previous?.properties.isEmoji ?? false
        default:
            return false
        }
    }
}
