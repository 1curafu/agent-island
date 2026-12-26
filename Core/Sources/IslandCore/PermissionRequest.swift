import Foundation

/// What the panel shows. Everything here is safe to display: hidden characters are spelled out.
public struct PermissionRequest: Sendable, Equatable, Identifiable {
    /// The connection the answer goes back over.
    public let id: UUID
    public let agent: AgentKind
    public let project: String
    /// What is being decided: the command, path or address.
    public let headline: String
    /// What else has to be read before deciding.
    public let content: Content?
    /// One line of explanation, sometimes in the agent's own words. It never replaces the headline.
    public let note: String
    /// Set when this has to be held to be allowed.
    public let danger: Danger?
    /// What "Don't ask again" would tell the agent, if it can be offered.
    public let lastingRule: LastingRule?
    /// Set when this is a question. Then it is answered by picking, and never allowed or denied.
    public let choice: Choice?
    /// It can be refused here, but allowed only in the agent's own window.
    public let goesOnInWindow: Bool
    /// Where the agent runs, to find the app to answer in.
    public let origin: Origin
    /// Where Claude Code writes down that this call has started. Only the main agent's calls are found there.
    public let transcriptPath: String?
    let call: ToolCall
    let turn: Turn
    private let folder: String?

    public enum Content: Sendable, Equatable {
        case text(String)
        /// `rest`: what the tool was given besides the change.
        case diff([DiffLine], rest: String?)

        /// To say how much there is to read.
        public var texts: [String] {
            switch self {
            case .text(let text): [text]
            case .diff(let lines, let rest): lines.map(\.text) + (rest.map { [$0] } ?? [])
            }
        }

        var byteCount: Int {
            switch self {
            case .text(let text): text.utf8.count
            case .diff(let lines, let rest): lines.reduce(rest?.utf8.count ?? 0) { $0 + $1.text.utf8.count + 1 }
            }
        }
    }

    /// Beyond this nobody reviews anything on a panel, and laying it out would freeze the app.
    static let maxBytes = 100_000

    /// - Returns: `nil` when this cannot be decided here; the caller leaves it to the agent.
    public init?(message: BridgeMessage, connectionID: UUID) {
        let call = ToolCall(agent: message.agent, payload: message.payload)
        choice = message.agent == .claude && call.name == Choice.tool ? Choice(call.input) : nil
        guard let tool = call.name, !tool.isEmpty, choice != nil || !Self.isQuestion(call) else { return nil }
        let cwd = message.payload["cwd"]?.string
        let files = message.files ?? []
        let question = choice.map { Description($0.questions[0].text, nil, "", .other) }
        guard let (headline, content, note, subject) = try? question ?? Self.describe(tool, call.input, by: message.agent, cwd: cwd, files: files),
              (try? Self.check(headline)) != nil else { return nil }
        let shown = headline.visible
        // Again, because spelling out makes a text longer.
        guard shown.utf8.count + (content?.byteCount ?? 0) <= Self.maxBytes else { return nil }
        self.headline = shown

        id = connectionID
        agent = message.agent
        project = Self.folderName(cwd)?.visibleLine ?? message.agent.name
        self.note = note
        danger = switch subject {
        case .command(let command): Danger(command: command, in: cwd, headline: shown) { headline.visible(locating: $0).places }
        case .foreign(let command): Danger(command: command, in: cwd, headline: shown) { headline.visible(locating: $0).places } ?? Danger(unreadable: shown)
        case .file(let file, let text): Danger(editing: [file], text: text, isPatch: false, facts: files, in: cwd, headline: shown)
        case .patch(let patch): Danger(
            editing: Patch.possibleFiles(in: patch), deleted: Patch.deletedFiles(in: patch), text: Patch.addedText(in: patch), isPatch: true,
            facts: files, in: cwd, headline: shown
        )
        case .unreadable: Danger(unreadable: shown)
        case .other: nil
        }
        if danger != nil, case .file = subject, note != Self.plainEdit, case .diff(let lines, let rest) = content {
            // The warning takes the place of the note.
            self.content = .diff([DiffLine(kind: .remark, number: nil, text: note)] + lines, rest: rest)
        } else {
            self.content = content
        }
        goesOnInWindow = AppAccess(call, of: message.agent) != nil
        lastingRule = goesOnInWindow ? nil : LastingRule.offered(agent: message.agent, payload: message.payload, danger: danger)
        origin = message.origin
        self.call = call
        folder = cwd
        turn = Turn(message)
        // Nobody has told when the start of a question is written down. It may be before the answer.
        transcriptPath = turn.isMainClaude && choice == nil ? message.payload["transcript_path"]?.string.flatMap(Self.transcript) : nil
    }

    /// Neither yes nor no is an answer to these.
    static func isQuestion(_ call: ToolCall) -> Bool { [Choice.tool, "ExitPlanMode"].contains(call.name) }

    /// Any program of this user can send a path, so nothing else is opened.
    private static func transcript(_ path: String) -> String? {
        path.hasPrefix("/") && path.hasSuffix(".jsonl") ? path : nil
    }

    /// Whether this later event of the same agent means that the request was answered there.
    func isSettled(by event: BridgeMessage) -> Bool {
        guard turn.session != nil, turn == Turn(event) else { return false }
        if event.isAboutOneTool {
            let other = ToolCall(agent: event.agent, payload: event.payload)
            // With the answers in it the input is another one.
            return call == other || choice != nil && other.name == Choice.tool && choice == Choice(other.input)
        }
        return ["PostToolBatch", "Stop", "SubagentStop"].contains(event.event)
    }

    /// Whether this is the call that has started.
    func isStarted(by started: StartedCall) -> Bool {
        guard turn.isMainClaude, choice == nil, turn.session == started.session else { return false }
        let other = ToolCall(started)
        // The way into the folder it is in already is left out when Claude Code asks, but not when it writes down the start.
        return call == other || folder.flatMap(other.without) == call
    }

    /// A question that stands in the agent's own window all the time, so that nobody misses it when it is not shown here.
    var isAskedInWindow: Bool { choice != nil || goesOnInWindow }

    /// Whether this can be the answer at all, whenever it comes.
    func takes(_ decision: HookDecision) -> Bool {
        switch decision {
        case .deferToAgent: true
        case .answer(let picks): choice?.accepts(picks) ?? false
        case .deny: choice == nil
        case .allow: choice == nil && !goesOnInWindow
        // Only the rule on the panel can be meant, and a dangerous request has none.
        case .allowAlways(let rule): choice == nil && !goesOnInWindow && lastingRule?.index == rule
        }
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

    private struct TooLong: Error {}

    /// Comparing texts and making them safe to display takes time, so this comes first.
    private static func check(_ texts: String?...) throws(TooLong) {
        if texts.reduce(0, { $0 + ($1?.utf8.count ?? 0) }) > maxBytes { throw TooLong() }
    }

    /// What decides whether a request is dangerous.
    private enum Subject {
        case command(String), file(String, text: String), patch(String), other
        /// In a language of which we know only a few words, so any command could be dangerous.
        case foreign(String)
        /// A command, but not one we can read.
        case unreadable
    }

    private typealias Description = (headline: String, content: Content?, note: String, subject: Subject)

    private static let plainEdit = "Edit a file"

    /// Fields are looked up by agent and tool, never by guessing: what is shown has to be what runs.
    /// Arguments we do not know to be harmless go into the content.
    private static func describe(
        _ tool: String, _ input: JSONValue?, by agent: AgentKind, cwd: String?, files: [FileFacts]
    ) throws(TooLong) -> Description {
        var subject = Subject.other
        if let edit = EditTool(tool, of: agent), let description = try describe(edit, input, cwd: cwd, fact: files.first) { return description }
        if let access = AppAccess(ToolCall(name: tool, input: input), of: agent) {
            // All of it is in the window where it is decided.
            return (access.headline, nil, access.reason ?? "", .other)
        }
        switch (agent, tool) {
        // "Monitor" can also listen to an address. Then it has no command.
        case (.claude, "Bash"), (.codex, "Bash"), (.claude, "PowerShell"),
             (.claude, "Monitor") where input?["command"] != nil:
            guard let command = (input?["command"] ?? "").string else {
                subject = .unreadable
                break
            }
            let rest = try arguments(input, except: ["command", "description", "timeout", "timeout_ms"])
            let note = input?["description"]?.string?.note ?? "Run a command"
            return (command.orEmptyMark, rest, note, tool == "PowerShell" ? .foreign(command) : .command(command))
        case (.antigravity, "run_command"):
            guard let command = (input?["CommandLine"] ?? "").string else {
                subject = .unreadable
                break
            }
            let rest = try arguments(input, except: ["CommandLine", "toolSummary", "WaitMsBeforeAsync"])
            return (command.orEmptyMark, rest, "Run a command", .command(command))
        case (.codex, "apply_patch"):
            guard let patch = input?["command"]?.string else { break }
            let rest = try arguments(input, except: ["command", "description"])
            try check(patch)
            let content = Diff.lines(patch: patch, facts: files).map { Content.diff($0, rest: rest?.text) }
                ?? .text([patch.visible, rest?.text].compactMap { $0 }.joined(separator: "\n"))
            return ("Patch", content, input?["description"]?.string?.note ?? "Edit files", .patch(patch))
        case (.claude, "WebFetch"):
            guard let address = input?["url"]?.string else { break }
            return (address.visibleLine, try arguments(input, except: ["url", "prompt"]), "Open a page", .other)
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.dropFirst("mcp__".count).split(separator: "__", maxSplits: 1)
                return (parts.joined(separator: " · ").visibleLine, try arguments(input), "Use a connected tool", .other)
            }
        }
        return (tool.visibleLine, try arguments(input), "Use a tool", subject)
    }

    private static func describe(_ tool: EditTool, _ input: JSONValue?, cwd: String?, fact: FileFacts?) throws(TooLong) -> Description? {
        guard let file = input?[tool.path]?.string else { return nil }
        let fact = fact?.path == file ? fact : nil
        let before = tool.old.flatMap { input?[$0]?.string }
        let after = input?[tool.new]?.string
        try check(before, after)
        let isEverywhere = tool.old != nil && input?["replace_all"] == .bool(true)
        // Without an old text the new one is the whole file, except for a cell of a notebook.
        let isWhole = tool.isWholeFile || tool.old != nil && before == "" && fact?.exists == false

        let note = if isWhole {
            switch fact?.exists {
            case true?: "Replace the whole file"
            case false?: "Create a file"
            case nil: "Write a file"
            }
        } else if isEverywhere, fact?.matches != 1 {
            plainEdit + (fact?.matches.map { ", \($0) places" } ?? ", every place")
        } else {
            plainEdit
        }
        let shown = [tool.path, before == nil ? nil : tool.old, after == nil ? nil : tool.new, isEverywhere ? "replace_all" : nil]
        let rest = try arguments(input, except: Set(shown.compactMap { $0 }))
        var lines = Diff.lines(old: before ?? "", new: after ?? "", from: isWhole ? 1 : fact?.line)
        if lines.isEmpty, tool.old == nil, after != nil { lines = [DiffLine(kind: .remark, number: nil, text: "(empty)")] }
        return (shorten(file, in: cwd).visibleLine, lines.isEmpty ? rest : .diff(lines, rest: rest?.text), note, .file(file, text: after ?? ""))
    }

    /// Switched off, these change nothing.
    private static let flags: Set<String> = ["replace_all", "run_in_background", "dangerouslyDisableSandbox", "persistent"]

    private static func arguments(_ input: JSONValue?, except shown: Set<String> = []) throws(TooLong) -> Content? {
        guard var input, input != .null else { return nil }
        if case .object(let fields) = input {
            let rest = fields.filter { key, value in !shown.contains(key) && !(flags.contains(key) && value == .bool(false)) }
            guard !rest.isEmpty else { return nil }
            input = .object(rest)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(input) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        try check(text)
        return .text(text.visible)
    }

    /// A path with ".." stays as it is: if a folder in it is a link, tidying it up would name another file.
    private static func shorten(_ path: String, in cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty, !path.split(separator: "/").contains("..") else { return path }
        let folder = cwd.hasSuffix("/") ? cwd : cwd + "/"
        let rest = path.dropFirst(folder.count)
        return path.hasPrefix(folder) && !rest.isEmpty ? String(rest) : path
    }

    static func folderName(_ cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        return cwd.split(separator: "/").last.map(String.init) ?? "/"
    }
}

private extension PermissionRequest.Content {
    var text: String? { if case .text(let text) = self { text } else { nil } }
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
struct Turn: Equatable {
    let agent: AgentKind
    let session: String?
    let subagent: String?

    init(_ message: BridgeMessage) {
        agent = message.agent
        session = message.payload["session_id"]?.string
        subagent = message.payload["agent_id"]?.string
    }

    /// The session, when this is not one of its subagents.
    var mainSession: String? { subagent == nil ? session : nil }

    var isMainClaude: Bool { agent == .claude && session != nil && subagent == nil }

    func isSameSession(as other: Turn) -> Bool {
        session != nil && agent == other.agent && session == other.session
    }
}

private extension String {
    var orEmptyMark: String { allSatisfy(\.isWhitespace) ? "(empty command)" : self }

    /// One short line, or `nil` when there is nothing to say.
    var note: String? {
        // Only the start is read; agents can send megabytes.
        let start = unicodeScalars.prefix(1000)
        let words = String(String.UnicodeScalarView(start)).words
        guard !words.isEmpty else { return nil }
        let isCut = start.endIndex < unicodeScalars.endIndex
        return words.count > 120 || isCut ? words.prefix(119) + "…" : words
    }
}
