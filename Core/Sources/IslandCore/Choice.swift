/// Questions Claude Code asks with choices to pick from. Everything here is safe to display.
///
/// Made only when all of it can be shown and told apart. What is left out here is asked in the agent's own window.
public struct Choice: Sendable, Equatable {
    public struct Question: Sendable, Equatable {
        public let text: String
        /// Only the question in it, without what leads up to it.
        public var inShort: String { LastWords.question(in: text)?.question ?? text }
        public let options: [Option]
        /// Several may be picked.
        public let allowsSeveral: Bool
    }

    public struct Option: Sendable, Equatable {
        public let label: String
        public let note: String?
    }

    public let questions: [Question]

    static let tool = "AskUserQuestion"
    private static let maxBytes = 20_000

    init?(_ input: JSONValue?) {
        guard let questions = Self.questions(in: input), (1...4).contains(questions.count) else { return nil }
        self.questions = questions.compactMap(Question.init)
        guard self.questions.count == questions.count, Set(self.questions.map(\.text)).count == questions.count else { return nil }
    }

    /// Whether these are picks for every question, by number and in ascending order.
    public func accepts(_ picks: [[Int]]) -> Bool {
        picks.count == questions.count && zip(picks, questions).allSatisfy { picks, question in
            !picks.isEmpty && (question.allowsSeveral || picks.count == 1) && picks.allSatisfy(question.options.indices.contains)
                && zip(picks, picks.dropFirst()).allSatisfy(<)
        }
    }

    /// What Claude Code gets back: its own input, and in it the labels that were picked, as it wrote them.
    /// - Returns: `nil` when the picks do not belong to these questions.
    static func input(_ input: JSONValue?, answeredWith picks: [[Int]]) -> JSONValue? {
        guard let choice = Choice(input), choice.accepts(picks), case .object(var fields)? = input, fields["answers"] == nil,
              let questions = questions(in: input) else { return nil }
        var answers: [String: JSONValue] = [:]
        for (question, picks) in zip(questions, picks) {
            guard let text = question["question"]?.string, case .array(let options)? = question["options"] else { return nil }
            let labels = picks.compactMap { options[$0]["label"]?.string }
            guard labels.count == picks.count else { return nil }
            answers[text] = .string(labels.joined(separator: ", "))
        }
        fields["answers"] = .object(answers)
        return .object(fields)
    }

    private static func questions(in input: JSONValue?) -> [JSONValue]? {
        if case .array(let questions)? = input?["questions"] { questions } else { nil }
    }

    /// Words to read, or `nil` when there are none or too many.
    fileprivate static func words(_ value: JSONValue?, upTo limit: Int) -> String? {
        guard let text = value?.string, text.utf8.count <= maxBytes else { return nil }
        let words = text.words
        return words.isEmpty || words.count > limit ? nil : words
    }
}

/// What has been picked so far. The questions come one at a time.
public struct ChoiceDraft: Sendable, Equatable {
    public let choice: Choice
    public private(set) var page = 0
    /// For each question.
    public private(set) var picked: [Set<Int>]

    public init(_ choice: Choice) {
        self.choice = choice
        picked = choice.questions.map { _ in [] }
    }

    public var question: Choice.Question { choice.questions[page] }
    public var isLast: Bool { page == choice.questions.count - 1 }
    /// There is nothing to go on to and nothing to tick: a click is the answer.
    public var sendsAtOnce: Bool { choice.questions.count == 1 && !question.allowsSeveral }
    public var canGoOn: Bool { !picked[page].isEmpty }

    /// - Returns: the answer, when this click is it.
    public mutating func pick(_ option: Int) -> [[Int]]? {
        guard question.options.indices.contains(option) else { return nil }
        if question.allowsSeveral {
            picked[page].formSymmetricDifference([option])
        } else {
            picked[page] = [option]
        }
        return sendsAtOnce ? answer : nil
    }

    /// To the next question.
    /// - Returns: the answer, when this was the last one.
    public mutating func goOn() -> [[Int]]? {
        guard canGoOn else { return nil }
        if isLast { return answer }
        page += 1
        return nil
    }

    public mutating func goBack() { page = max(page - 1, 0) }

    private var answer: [[Int]] { picked.map { $0.sorted() } }
}

// A field we do not know could be something that has to be seen before choosing, like the preview some choices have.
private extension Choice.Question {
    init?(_ question: JSONValue) {
        guard case .object(let fields) = question, Set(fields.keys).isSubset(of: ["question", "header", "options", "multiSelect"]),
              let text = Choice.words(fields["question"], upTo: 1000), case .array(let options)? = fields["options"],
              (2...6).contains(options.count) else { return nil }
        switch fields["multiSelect"] {
        case .bool(let value)?: allowsSeveral = value
        case nil: allowsSeveral = false
        default: return nil
        }
        self.text = text
        self.options = options.compactMap(Choice.Option.init)
        guard self.options.count == options.count, Set(self.options.map(\.label)).count == options.count else { return nil }
    }
}

private extension Choice.Option {
    init?(_ option: JSONValue) {
        guard case .object(let fields) = option, Set(fields.keys).isSubset(of: ["label", "description"]),
              let label = Choice.words(fields["label"], upTo: 200) else { return nil }
        self.label = label
        switch fields["description"] {
        case .string(let text)? where !text.words.isEmpty:
            guard let note = Choice.words(.string(text), upTo: 1000) else { return nil }
            self.note = note
        case .string?, nil: note = nil
        default: return nil
        }
    }
}
