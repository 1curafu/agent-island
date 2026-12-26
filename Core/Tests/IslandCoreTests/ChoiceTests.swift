import Foundation
import Testing
@testable import IslandCore

struct ChoiceTests {
    static func question(_ text: String, _ labels: [String], several: Bool? = false, more: [String: JSONValue] = [:]) -> JSONValue {
        var fields: [String: JSONValue] = ["question": .string(text), "header": "Short"]
        fields["multiSelect"] = several.map(JSONValue.bool)
        fields["options"] = .array(labels.map { .object(["label": .string($0), "description": .string("About \($0)")]) })
        return .object(fields.merging(more) { $1 })
    }

    static func input(_ questions: JSONValue...) -> JSONValue { .object(["questions": .array(questions)]) }

    private let colour = Self.question("Which colour?", ["Red", "Green"])
    private let sizes = Self.question("Which sizes?", ["S", "M", "L"], several: true)

    // MARK: What is shown

    @Test func `questions and choices are read as they are`() throws {
        let choice = try #require(Choice(Self.input(colour, sizes)))
        #expect(choice.questions.map(\.text) == ["Which colour?", "Which sizes?"])
        #expect(choice.questions.map(\.allowsSeveral) == [false, true])
        #expect(choice.questions[0].options == [.init(label: "Red", note: "About Red"), .init(label: "Green", note: "About Green")])
    }

    @Test func `without a word about several, one may be chosen`() throws {
        #expect(try #require(Choice(Self.input(Self.question("Which?", ["A", "B"], several: nil)))).questions[0].allowsSeveral == false)
    }

    @Test func `a choice needs no description`() throws {
        let bare = JSONValue.object(["question": "Which?", "options": .array([.object(["label": "A"]), .object(["label": "B", "description": " "])])])
        #expect(try #require(Choice(Self.input(bare))).questions[0].options == [.init(label: "A", note: nil), .init(label: "B", note: nil)])
    }

    @Test func `line breaks become spaces and hidden characters are spelled out`() throws {
        let choice = try #require(Choice(Self.input(Self.question("Which\n one?", ["A\u{202E}", "B"]))))
        #expect(choice.questions[0].text == "Which one?")
        #expect(choice.questions[0].options[0].label == "A⟨U+202E⟩")
    }

    /// For the small panel, which leaves out what leads up to it.
    @Test(arguments: [
        ("All checks pass, no conflicts. Merge it now?", "Merge it now?"), ("Which colour?", "Which colour?"),
        ("Pick a colour", "Pick a colour"), ("Merge it? It cannot be undone.", "Merge it?"),
        ("Delete \u{202E}it?", "Delete ⟨U+202E⟩it?"),
    ])
    func `the question itself`(text: String, question: String) throws {
        #expect(try #require(Choice(Self.input(Self.question(text, ["A", "B"])))).questions[0].inShort == question)
    }

    /// What the panel cannot show whole, or not tell apart, is asked in the agent's window.
    @Test(arguments: [
        nil, "text", .object([:]), .object(["questions": "text"]), .object(["questions": .array([])]),
        input("text"),
        input(question("", ["A", "B"])), input(question(" \n", ["A", "B"])),
        input(question("Which?", ["A"])), input(question("Which?", ["A", ""])),
        input(question("Which?", ["A", "B", "C", "D", "E", "F", "G"])),
        input(question("Which?", ["A", "A"])), input(question("Which?", ["A B", "A  B"])),
        input(question("Which?", ["A", "B"]), question("Which?", ["C", "D"])),
        input(question("1", ["A", "B"]), question("2", ["A", "B"]), question("3", ["A", "B"]), question("4", ["A", "B"]), question("5", ["A", "B"])),
        input(question("Which?", ["A", "B"], more: ["multiSelect": "yes"])),
        input(question("Which?", ["A", "B"], more: ["options": .array(["A", "B"])])),
        input(question("Which?", ["A", "B"], more: ["options": .array([.object(["label": "A", "preview": "┌──┐"]), .object(["label": "B"])])])),
        input(question("Which?", ["A", String(repeating: "b", count: 201)])),
        input(question(String(repeating: "w", count: 1001), ["A", "B"])),
        input(question("Which?", ["A", "B"], more: ["options": .array([.object(["label": "A", "description": .number(5)]), .object(["label": "B"])])])),
    ] as [JSONValue?])
    func `what cannot be shown whole is not offered`(_ input: JSONValue?) {
        #expect(Choice(input) == nil)
    }

    /// Something new that belongs to a question could change what an answer means.
    @Test func `an unknown field of a question or a choice is not passed over`() {
        #expect(Choice(Self.input(Self.question("Which?", ["A", "B"], more: ["warning": "This deletes all"]))) == nil)
        let odd = JSONValue.object(["question": "Which?", "options": .array([.object(["label": "A", "danger": .bool(true)]), .object(["label": "B"])])])
        #expect(Choice(Self.input(odd)) == nil)
    }

    // MARK: What may be answered

    @Test(arguments: [
        ([[0], [0]], true), ([[1], [0, 2]], true), ([[1], [0, 1, 2]], true),
        ([], false), ([[0]], false), ([[0], [0], [0]], false), ([[], [0]], false), ([[0], []], false),
        ([[2], [0]], false), ([[-1], [0]], false), ([[0, 1], [0]], false), ([[0], [3]], false), ([[0], [1, 1]], false), ([[0], [2, 0]], false),
    ] as [([[Int]], Bool)])
    func `one pick for each question, several where they are allowed`(_ picks: [[Int]], _ isRight: Bool) throws {
        #expect(try #require(Choice(Self.input(colour, sizes))).accepts(picks) == isRight)
        #expect((Choice.input(Self.input(colour, sizes), answeredWith: picks) != nil) == isRight)
    }

    @Test func `the answer is the agent's own input with its own words added`() throws {
        var input: [String: JSONValue] = ["questions": .array([colour, sizes])]
        input["metadata"] = .object(["source": "test"])
        let answered = try #require(Choice.input(.object(input), answeredWith: [[1], [0, 2]]))
        input["answers"] = .object(["Which colour?": "Green", "Which sizes?": "S, L"])
        #expect(answered == .object(input))
    }

    /// Shown spelled out, answered as the agent wrote it.
    @Test func `the answer uses the words as they came`() throws {
        let input = Self.input(Self.question("Which\n one?", ["A\u{202E}", "B"]))
        #expect(Choice.input(input, answeredWith: [[0]])?["answers"] == .object(["Which\n one?": "A\u{202E}"]))
    }

    @Test func `an answer that is there already is not mixed with ours`() {
        guard case .object(var fields) = Self.input(colour) else { return }
        fields["answers"] = .object(["Which colour?": "Red"])
        #expect(Choice.input(.object(fields), answeredWith: [[1]]) == nil)
    }

    // MARK: Making up your mind

    private func draft(_ questions: JSONValue...) throws -> ChoiceDraft {
        ChoiceDraft(try #require(Choice(.object(["questions": .array(questions)]))))
    }

    @Test func `one question with one answer is sent by the click`() throws {
        var draft = try draft(colour)
        #expect(draft.sendsAtOnce)
        #expect(draft.pick(2) == nil && draft.pick(-1) == nil)
        #expect(draft.pick(1) == [[1]])
    }

    @Test func `several can be ticked and unticked, and are sent together`() throws {
        var draft = try draft(sizes)
        #expect(!draft.sendsAtOnce && draft.isLast && !draft.canGoOn)
        #expect(draft.goOn() == nil)
        for option in [2, 0, 1, 1] { #expect(draft.pick(option) == nil) }
        #expect(draft.picked == [[0, 2]] && draft.canGoOn)
        #expect(draft.goOn() == [[0, 2]])
    }

    @Test func `questions come one after the other, and you can go back`() throws {
        var draft = try draft(colour, sizes)
        #expect(!draft.sendsAtOnce && !draft.isLast)
        #expect(draft.pick(0) == nil && draft.pick(1) == nil)
        #expect(draft.picked[0] == [1])
        #expect(draft.goOn() == nil && draft.page == 1 && draft.question.text == "Which sizes?" && draft.isLast)
        #expect(draft.goOn() == nil && draft.page == 1)
        _ = draft.pick(1)
        draft.goBack()
        #expect(draft.page == 0 && draft.picked == [[1], [1]])
        draft.goBack()
        #expect(draft.page == 0)
        #expect(draft.goOn() == nil && draft.goOn() == [[1], [1]])
    }
}
