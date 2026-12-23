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

    /// Beyond this nobody reviews anything on a panel, and laying it out would freeze the app.
    private static let maxBytes = 100_000

    /// - Returns: `nil` when this cannot be decided with yes or no here; the caller leaves it to the agent.
    public init?(message: BridgeMessage, connectionID: UUID) {
        let call = ToolCall(message)
        guard let tool = call.name, !tool.isEmpty, !["AskUserQuestion", "ExitPlanMode"].contains(tool) else { return nil }
        let cwd = message.payload["cwd"]?.string
        let (headline, body, note) = Self.describe(tool, call.input, cwd: cwd)
        guard headline.utf8.count + (body?.utf8.count ?? 0) <= Self.maxBytes else { return nil }

        id = connectionID
        agent = message.agent
        project = Self.folderName(cwd)?.visibleLine ?? message.agent.name
        self.headline = headline.visible
        self.body = body?.visible
        self.note = note
    }

    /// Headline and body together.
    public var lineCount: Int {
        [headline, body].compacted().reduce(0) { $0 + $1.split(separator: "\n", omittingEmptySubsequences: false).count }
    }

    private static func describe(
        _ tool: String, _ input: JSONValue?, cwd: String?
    ) -> (headline: String, body: String?, note: String) {
        switch tool {
        case "Bash", "run_command":
            let command = input?["command"] ?? input?["CommandLine"] ?? ""
            guard let text = command.string else { break }
            let isEmpty = text.allSatisfy(\.isWhitespace)
            return (isEmpty ? "(empty command)" : text, nil, input?["description"]?.string?.note ?? "Run a command")
        case "Edit", "Write", "NotebookEdit", "write_file", "edit_file":
            guard let path = (input?["file_path"] ?? input?["notebook_path"] ?? input?["Path"])?.string else { break }
            return (shorten(path, in: cwd).visibleLine, nil, "Edit a file")
        case "apply_patch":
            guard let patch = (input?["command"] ?? input?["input"] ?? input?["patch"])?.string else { break }
            return ("Patch", patch, "Edit files")
        case "WebFetch":
            guard let address = input?["url"]?.string else { break }
            return (address.visibleLine, nil, "Open a page")
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.dropFirst("mcp__".count).split(separator: "__", maxSplits: 1)
                return (parts.joined(separator: " · ").visibleLine, arguments(input), "Use a connected tool")
            }
        }
        return (tool.visibleLine, arguments(input), "Use a tool")
    }

    private static func arguments(_ input: JSONValue?) -> String? {
        guard let input, input != .null, input != .object([:]) else { return nil }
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

private struct ToolCall {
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

private extension Array {
    func compacted<Wrapped>() -> [Wrapped] where Element == Wrapped? { compactMap { $0 } }
}
