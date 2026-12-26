import Foundation

/// An agent waits for you, but only its own window can take the answer. Nothing goes back from here, so a notice can never
/// allow anything. Safe to display.
public struct Notice: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable {
        /// The agent has stopped with a question in its last message.
        case question
        /// Choices that the panel cannot show.
        case choice
        case plan
        /// It wants to use an app or the whole screen.
        case access
        /// A request that nobody has answered for so long that our hook had to give up.
        case permission
    }

    public let id: UUID
    public let agent: AgentKind
    public let project: String
    public let kind: Kind
    public let headline: String
    /// One more line, in the agent's words.
    public let note: String?
    /// To find the app to answer in.
    public let origin: Origin
    private let turn: Turn
    private let tool: String?

    public var session: String? { turn.session }

    init?(message: BridgeMessage) {
        turn = Turn(message)
        // Without a session nobody could tell when it is over.
        guard turn.session != nil else { return nil }
        let call = ToolCall(agent: message.agent, payload: message.payload)
        switch (message.agent, message.event, call.name) {
        case (.claude, "Stop", _), (.codex, "Stop", _):
            guard turn.subagent == nil, let text = message.payload["last_assistant_message"]?.string,
                  let (question, context) = LastWords.question(in: text) else { return nil }
            (kind, headline, note) = (.question, question, context)
        case (.claude, "PermissionRequest", Choice.tool?):
            guard Choice(call.input) == nil else { return nil }
            var first = ""
            if case .array(let questions)? = call.input?["questions"] { first = questions.first?["question"]?.string?.prefix(2000).description.words ?? "" }
            (kind, headline, note) = (.choice, first.isEmpty ? "Has a question for you" : first.cut(to: 300), nil)
        case (.claude, "PermissionRequest", "ExitPlanMode"?):
            (kind, headline, note) = (.plan, "Has a plan for you to review", nil)
        case (.claude, "PreToolUse", _):
            guard let access = AppAccess(call, of: message.agent) else { return nil }
            (kind, headline, note) = (.access, access.headline, access.reason)
        default: return nil
        }
        id = message.id
        agent = message.agent
        project = PermissionRequest.folderName(message.payload["cwd"]?.string)?.visibleLine ?? message.agent.name
        origin = message.origin
        tool = call.name
    }

    /// What is left of a request when our hook has given up.
    init?(after request: PermissionRequest) {
        turn = request.turn
        guard turn.session != nil else { return nil }
        // The connection's, and that has ended.
        id = UUID()
        agent = request.agent
        project = request.project
        kind = request.choice == nil ? .permission : .choice
        headline = request.headline.words.cut(to: 300)
        note = request.choice == nil ? "Still waits for your permission" : "Still waits for your answer"
        origin = request.origin
        tool = request.call.name
    }

    /// Whether this later event means that the agent does not wait for this any more.
    func ends(with event: BridgeMessage) -> Bool {
        let other = Turn(event)
        guard turn.isSameSession(as: other) else { return false }
        switch event.event {
        case "UserPromptSubmit", "SessionEnd", "Interrupt": return true
        // The end of the main agent is the end of them all.
        case "Stop": return other.subagent == nil
        case "PostToolBatch", "SubagentStop": return turn == other
        case "PostToolUse", "PostToolUseFailure":
            return turn == other && (kind == .question || tool == ToolCall(agent: event.agent, payload: event.payload).name)
        case "PreToolUse", "PermissionRequest": return turn == other && kind == .question
        default: return false
        }
    }

    /// Of one session's agent only the newest can be waiting.
    func isReplaced(by other: Notice) -> Bool { turn == other.turn }

    func isAbout(_ request: PermissionRequest) -> Bool { turn == request.turn && tool == request.call.name }
}
