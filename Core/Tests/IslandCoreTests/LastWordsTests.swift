import Testing
@testable import IslandCore

struct LastWordsTests {
    @Test(arguments: [
        ("Shall I merge it?", "Shall I merge it?", nil),
        ("All checks pass. Shall I merge it?", "Shall I merge it?", "All checks pass."),
        ("Все проверки прошли.\n\nСливать PR 6 или сначала посмотришь сам?", "Сливать PR 6 или сначала посмотришь сам?", "Все проверки прошли."),
        ("Fertig. Soll ich es veröffentlichen?", "Soll ich es veröffentlichen?", "Fertig."),
        ("完了しました。公開しますか？", "公開しますか？", "完了しました。"),
        ("انتهيت. هل أنشره؟", "هل أنشره؟", "انتهيت."),
        ("Listo. ¿Lo publico?", "¿Lo publico?", "Listo."),
        // More words after it do not take the question back.
        ("Shall I start? If so, I need the address.", "Shall I start?", nil),
        // Two in a row belong together.
        ("Done. Merge now? Or wait for the review?", "Merge now? Or wait for the review?", "Done."),
        ("Version 0.2.0 is ready. Release v0.2.0?", "Release v0.2.0?", "Version 0.2.0 is ready."),
    ] as [(String, String, String?)])
    func `the question an agent ends with, and what it says before`(text: String, question: String, context: String?) throws {
        let found = try #require(LastWords.question(in: text))
        #expect(found.question == question)
        #expect(found.context == context)
    }

    @Test(arguments: [
        "", " \n ", "Done.", "I will begin when you say so.",
        // Asked and answered earlier in the message.
        "Why did it fail? The port was taken.\n\nI use another one now.",
        "What is left?\n\nNothing. Everything is merged.",
        // Not said by the agent, or not said at all.
        "It asked «why?» and went on.", "Open https://example.com/?a=b", "Open <https://example.com/?>", "The pattern is `a?`", "See [the docs](https://example.com/?).",
        "This is what it runs:\n\n```sh\nread -p 'Sure? '\n```", "```\nWhich one?",
    ])
    func `no question`(text: String) {
        #expect(LastWords.question(in: text) == nil)
    }

    /// The choices come after the question then.
    @Test(arguments: [
        "Which one do you want?\n\n1. The small one\n2. The large one",
        "Which one do you want?\n\n- **Small**: quick\n\n- **Large**: thorough",
        "Which one do you want?\n- Small\n- Large",
        "Which one do you want?\n\n1. Small\n2. Large\n\nI would take the small one.",
        "**Which one do you want?**\n\n* Small\n* Large\n",
    ])
    func `a list at the end belongs to the question before it`(text: String) {
        #expect(LastWords.question(in: text)?.question == "Which one do you want?")
    }

    @Test(arguments: [
        ("**Shall I** merge `main`?", "Shall I merge main?"), ("## Merge it?", "Merge it?"), ("> Merge it?", "Merge it?"),
        ("- Merge it?", "Merge it?"), ("2. Merge it?", "Merge it?"), ("Merge [PR 6](https://example.com/6)?", "Merge PR 6?"),
        ("*Merge it?*", "Merge it?"), ("Merge it? 🙂", "Merge it?"), ("Merge my_file_name?", "Merge my_file_name?"),
        ("Is 2 * 3 * 4 right?", "Is 2 * 3 * 4 right?"), ("Is 2*3 right?", "Is 2*3 right?"), ("Merge\nit\nnow?", "Merge it now?"),
    ])
    func `marks of Markdown are not read out`(text: String, question: String) {
        #expect(LastWords.question(in: text)?.question == question)
    }

    @Test func `questions in a list count as well, also with a remark after them`() {
        #expect(LastWords.question(in: "Before I start:\n1. Which database?\n2. Which port?")?.question == "Which port?")
        #expect(LastWords.question(in: "Before I start:\n1. Which database?\n2. Which port?\n\nLet me know!")?.question == "Which port?")
    }

    @Test(arguments: [
        "Should I use a database, e.g. Postgres?", "Should I use A, i.e. the old way?", "Soll ich A nehmen bzw. Option B?", "Soll ich z.B. Postgres nehmen?",
        "Взять готовое, т.е. Postgres?", "Взять базу, напр. Postgres?", "Should I ask J. Smith?", "Is it Claude vs. Codex?", "Merge No. 6?",
    ])
    func `an abbreviation does not end a sentence`(text: String) {
        #expect(LastWords.question(in: text)?.question == text)
    }

    @Test func `hidden characters are spelled out`() {
        #expect(LastWords.question(in: "Delete \u{202E}it?")?.question == "Delete ⟨U+202E⟩it?")
    }

    @Test func `long ones are cut, and say so`() throws {
        let long = String(repeating: "word ", count: 200)
        let found = try #require(LastWords.question(in: "\(long)end. Is \(long)right?"))
        #expect(found.question.count == 300 && found.question.hasSuffix("…"))
        #expect(try #require(found.context).count == 160 && found.context?.hasSuffix("…") == true)
    }

    @Test func `a long message takes no time`() {
        let start = ContinuousClock.now
        for text in [String(repeating: "?", count: 200_000), String(repeating: "[", count: 200_000), String(repeating: "`a ", count: 70_000), String(repeating: "a? B", count: 50_000)] {
            _ = LastWords.question(in: text)
        }
        #expect(ContinuousClock.now - start < .seconds(1))
    }
}
