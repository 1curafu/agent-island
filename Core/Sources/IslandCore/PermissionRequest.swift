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
    /// Set when this has to be held to be allowed.
    public let danger: Danger?
    /// What "Don't ask again" would tell the agent, if it can be offered.
    public let lastingRule: LastingRule?
    /// Where the agent runs, to find the app to answer in.
    public let origin: Origin
    /// Where Claude Code writes down that this call has started. Only the main agent's calls are found there.
    public let transcriptPath: String?
    private let call: ToolCall
    private let turn: Turn

    /// Beyond this nobody reviews anything on a panel, and laying it out would freeze the app.
    private static let maxBytes = 100_000

    /// - Returns: `nil` when this cannot be decided with yes or no here; the caller leaves it to the agent.
    public init?(message: BridgeMessage, connectionID: UUID) {
        let call = ToolCall(message)
        guard let tool = call.name, !tool.isEmpty, !["AskUserQuestion", "ExitPlanMode"].contains(tool) else { return nil }
        let cwd = message.payload["cwd"]?.string
        let (headline, body, note, subject) = Self.describe(tool, call.input, by: message.agent, cwd: cwd)
        guard headline.utf8.count + (body?.utf8.count ?? 0) <= Self.maxBytes else { return nil }
        let shown = headline.visible
        self.headline = shown
        self.body = body?.visible
        // Again, because spelling out makes a text longer.
        guard self.headline.utf8.count + (self.body?.utf8.count ?? 0) <= Self.maxBytes else { return nil }

        id = connectionID
        agent = message.agent
        project = Self.folderName(cwd)?.visibleLine ?? message.agent.name
        self.note = note
        danger = switch subject {
        case .command(let command): Danger(command: command, in: cwd, headline: shown) { headline.visible(locating: $0).places }
        case .file(let file): Danger(editing: [file], isPatch: false, in: cwd, headline: shown)
        case .patch(let patch): Danger(editing: Danger.files(ofPatch: patch), isPatch: true, in: cwd, headline: shown)
        case .unreadable: Danger(unreadable: shown)
        case .other: nil
        }
        lastingRule = LastingRule.offered(agent: message.agent, payload: message.payload, danger: danger)
        origin = message.origin
        self.call = call
        turn = Turn(message)
        transcriptPath = turn.isMainClaude ? message.payload["transcript_path"]?.string.flatMap(Self.transcript) : nil
    }

    /// Any program of this user can send a path, so nothing else is opened.
    private static func transcript(_ path: String) -> String? {
        path.hasPrefix("/") && path.hasSuffix(".jsonl") ? path : nil
    }

    /// Whether this later event of the same agent means that the request was answered there.
    func isSettled(by event: BridgeMessage) -> Bool {
        guard turn.session != nil, turn == Turn(event) else { return false }
        if event.isAboutOneTool { return call == ToolCall(event) }
        return ["PostToolBatch", "Stop", "SubagentStop"].contains(event.event)
    }

    /// Whether this is the call that has started.
    func isStarted(by started: StartedCall) -> Bool {
        turn.isMainClaude && turn.session == started.session && call == ToolCall(started)
    }

    /// Whether this event means that a call allowed before it and not started yet will never run.
    func isGivenUp(by event: BridgeMessage) -> Bool {
        ["Interrupt", "UserPromptSubmit"].contains(event.event) && turn.isSameSession(as: Turn(event))
    }

    public enum Length: Sendable, Equatable { case lines(Int), characters(Int) }

    /// How much there is to read in these texts. Lines only while they are about as long as they look:
    /// "4 lines" must not stand for one that fills the panel ten times.
    public static func length(of texts: [String]) -> Length {
        let lines = texts.flatMap { $0.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) }
        if lines.count > 3, lines.allSatisfy({ $0.count <= 120 }) { return .lines(lines.count) }
        return .characters(texts.reduce(0) { $0 + $1.unicodeScalars.count })
    }

    /// What decides whether a request is dangerous.
    private enum Subject {
        case command(String), file(String), patch(String), other
        /// A command, but not one we can read.
        case unreadable
    }

    private typealias Description = (headline: String, body: String?, note: String, subject: Subject)

    /// Fields are looked up by agent and tool, never by guessing: what is shown has to be what runs.
    /// Arguments we do not know to be harmless go into the body.
    private static func describe(
        _ tool: String, _ input: JSONValue?, by agent: AgentKind, cwd: String?
    ) -> Description {
        var subject = Subject.other
        switch (agent, tool) {
        case (.claude, "Bash"), (.codex, "Bash"):
            guard let command = (input?["command"] ?? "").string else {
                subject = .unreadable
                break
            }
            let rest = arguments(input, except: ["command", "description", "timeout"])
            return (command.orEmptyMark, rest, input?["description"]?.string?.note ?? "Run a command", .command(command))
        case (.antigravity, "run_command"):
            guard let command = (input?["CommandLine"] ?? "").string else {
                subject = .unreadable
                break
            }
            let rest = arguments(input, except: ["CommandLine", "toolSummary", "WaitMsBeforeAsync"])
            return (command.orEmptyMark, rest, "Run a command", .command(command))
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
            let rest = arguments(input, except: ["command", "description"])
            return ("Patch", lines(patch, rest), input?["description"]?.string?.note ?? "Edit files", .patch(patch))
        case (.claude, "WebFetch"):
            guard let address = input?["url"]?.string else { break }
            return (address.visibleLine, arguments(input, except: ["url", "prompt"]), "Open a page", .other)
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.dropFirst("mcp__".count).split(separator: "__", maxSplits: 1)
                return (parts.joined(separator: " · ").visibleLine, arguments(input), "Use a connected tool", .other)
            }
        }
        return (tool.visibleLine, arguments(input), "Use a tool", subject)
    }

    private static func describeEdit(
        _ input: JSONValue?, path: String, old: String? = nil, new: String, cwd: String?
    ) -> Description? {
        guard let file = input?[path]?.string else { return nil }
        let before = old.flatMap { input?[$0]?.string }
        let after = input?[new]?.string
        let change = lines(before?.prefixingLines("- "), after?.prefixingLines("+ "))
        // Without an old text the new one is the whole file.
        let text = change ?? (old == nil && after != nil ? "(empty)" : nil)
        let shown = [path, before == nil ? nil : old, after == nil ? nil : new].compactMap { $0 }
        return (shorten(file, in: cwd).visibleLine, lines(text, arguments(input, except: Set(shown))), "Edit a file", .file(file))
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

/// One run of a tool, from its start to its end. The request for it does not carry this yet.
struct CallID: Equatable {
    private let session: String?
    private let id: String

    init?(_ event: BridgeMessage) {
        guard let id = event.payload["tool_use_id"]?.string else { return nil }
        session = event.payload["session_id"]?.string
        self.id = id
    }

    init(_ call: StartedCall) {
        session = call.session
        id = call.callID
    }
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

    var isMainClaude: Bool { agent == .claude && session != nil && subagent == nil }

    func isSameSession(as other: Turn) -> Bool {
        session != nil && agent == other.agent && session == other.session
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

    init(_ started: StartedCall) {
        name = started.tool
        input = started.input
    }
}

private extension String {
    var orEmptyMark: String { allSatisfy(\.isWhitespace) ? "(empty command)" : self }

    /// `nil` for an empty text.
    func prefixingLines(_ mark: String) -> String? {
        guard !isEmpty else { return nil }
        // By scalar: Swift counts "\r\n" as one character that is not equal to "\n".
        return unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            .map { mark + String($0) }.joined(separator: "\n")
    }

    /// One short line, or `nil` when there is nothing to say.
    var note: String? {
        // Only the start is read; agents can send megabytes.
        let start = unicodeScalars.prefix(1000)
        // French and Japanese have spaces of their own. This text is not run, so they are just spaces.
        let plain = start.map { $0.properties.generalCategory == .spaceSeparator ? " " : String($0) }.joined()
        let words = plain.visible.split { $0.isWhitespace }.joined(separator: " ")
        guard !words.isEmpty else { return nil }
        let isCut = start.endIndex < unicodeScalars.endIndex
        return words.count > 120 || isCut ? words.prefix(119) + "…" : words
    }
}
