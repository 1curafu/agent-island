/// Finds out whether an agent has stopped to ask something, from the end of its last message.
///
/// A guess, and a harmless one: a wrong one costs a reminder too many or too few. Works for every language that ends a question
/// with a question mark.
enum LastWords {
    static let maxLength = 4000

    /// - Returns: the question the message ends with, and the sentence before it, safe to display. A list or one more remark may
    ///   follow the question.
    static func question(in message: String) -> (question: String, context: String?)? {
        let blocks = blocks(of: message)
        guard let last = blocks.indices.last else { return nil }
        // The choices, or some words about them, can come after the question.
        let isAfterList = blocks[last].kind == .text && last > 0 && blocks[last - 1].kind == .list
        let places = isAfterList ? [last, last - 1, last - 2] : blocks[last].kind == .list ? [last, last - 1] : [last]
        for index in places where index >= 0 {
            let sentences = sentences(of: blocks[index])
            guard let end = sentences.lastIndex(where: \.isQuestion), index == last || end == sentences.indices.last else { continue }
            var start = end
            while start > 0, end - start < 2, sentences[start - 1].isQuestion { start -= 1 }
            let question = sentences[start...end].map(\.text).joined(separator: " ").words
            let before = start > 0 ? sentences[start - 1].text
                : index > 0 && blocks[index - 1].kind == .text ? Self.sentences(of: blocks[index - 1]).last?.text : nil
            let context = before?.words ?? ""
            return (question.cut(to: 300), context.isEmpty ? nil : context.cut(to: 160))
        }
        return nil
    }

    // MARK: Blocks

    private struct Block {
        enum Kind { case text, heading, list }
        let kind: Kind
        /// The last item of a list.
        var text: Substring
        var isOpen = true
    }

    /// Without code. Items that follow each other are one list, also with empty lines between them.
    private static func blocks(of message: String) -> [Block] {
        let lines = message.suffix(maxLength).split(omittingEmptySubsequences: false) { $0.isNewline }
        let fences = lines.count { isFence($0) }
        // The beginning is missing, and with it the start of the code.
        var isInCode = !fences.isMultiple(of: 2) && message.count >= maxLength
        var blocks: [Block] = []
        for line in lines {
            if isFence(line) {
                isInCode.toggle()
                if !blocks.isEmpty { blocks[blocks.count - 1].isOpen = false }
                continue
            }
            guard !isInCode else { continue }
            var words = line.drop { $0.isWhitespace || $0 == ">" }
            let last = blocks.indices.last
            if words.allSatisfy({ "-*_= ".contains($0) }) {
                if let last { blocks[last].isOpen = false }
            } else if let item = item(words) {
                if let last, blocks[last].kind == .list { blocks[last].text = item } else { blocks.append(Block(kind: .list, text: item)) }
                blocks[blocks.count - 1].isOpen = true
            } else if words.first == "|" {
                if last.map({ blocks[$0].kind }) != .list { blocks.append(Block(kind: .list, text: "")) }
            } else if words.first == "#" {
                words = words.drop { $0 == "#" }
                blocks.append(Block(kind: .heading, text: words, isOpen: false))
            } else if let last, blocks[last].isOpen || blocks[last].kind == .list && line.first?.isWhitespace == true {
                blocks[last].text += " " + words
            } else {
                blocks.append(Block(kind: .text, text: words))
            }
        }
        return blocks
    }

    private static func isFence(_ line: Substring) -> Bool {
        let line = line.drop { $0.isWhitespace || $0 == ">" }
        return line.hasPrefix("```") || line.hasPrefix("~~~")
    }

    /// What stands behind "- " or "2. ".
    private static func item(_ line: Substring) -> Substring? {
        var rest = line
        if let first = rest.first, "-*+•".contains(first) {
            rest.removeFirst()
        } else {
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            rest = rest.dropFirst(digits.count)
            guard (1...3).contains(digits.count), let mark = rest.first, ".)".contains(mark) else { return nil }
            rest.removeFirst()
        }
        return rest.first?.isWhitespace == true ? rest.drop(while: \.isWhitespace) : nil
    }

    // MARK: Sentences

    private struct Sentence {
        let text: String
        let isQuestion: Bool
    }

    private static let marks: Set<Character> = ["?", "？", "؟"]
    /// These end a sentence without a space after them.
    private static let wide: Set<Character> = ["。", "！", "？"]
    private static let ends = marks.union(wide).union([".", "!", "…"])
    private static let closing: Set<Character> = ["\"", "'", "”", "’", "»", "“", ")", "]"]

    private static func sentences(of block: Block) -> [Sentence] {
        let letters = plain(block.text)
        var sentences: [Sentence] = []
        var start = 0, index = 0
        while index < letters.count {
            guard isEnd(letters[index]) else { index += 1; continue }
            let first = index
            while index < letters.count, isEnd(letters[index]) || closing.contains(letters[index].character) { index += 1 }
            let isWide = letters[first..<index].contains { wide.contains($0.character) }
            let next = letters[index...].first { !$0.character.isWhitespace }?.character
            // "v1.2" goes on, and so does "asked «why?» and".
            guard index == letters.count || isWide || letters[index].character.isWhitespace && next?.isLowercase != true else { continue }
            if index < letters.count, index == first + 1, letters[first].character == ".", isAbbreviation(letters[start..<first], before: next) { continue }
            let isQuestion = letters[first..<index].contains { !$0.isQuoted && marks.contains($0.character) }
            sentences.append(Sentence(text: String(letters[start..<index].map(\.character)), isQuestion: isQuestion))
            start = index
        }
        let rest = String(letters[start...].map(\.character))
        // A remark such as "🙂" is no sentence of its own.
        if rest.contains(where: \.isLetter) { sentences.append(Sentence(text: rest, isQuestion: false)) }
        return sentences
    }

    /// What stands before a full stop: "e.g", "J" and the like. "etc" is missing on purpose, it often does end a sentence.
    private static func isAbbreviation(_ letters: ArraySlice<Letter>, before next: Character?) -> Bool {
        let word = String(letters.reversed().prefix { !$0.character.isWhitespace && $0.character != "(" }.reversed().map(\.character)).lowercased()
        if ["no", "nr"].contains(word) { return next?.isNumber == true }
        return word.count == 1 && word.first?.isLetter == true || abbreviations.contains(word)
    }

    private static let abbreviations: Set<String> = [
        "e.g", "i.e", "vs", "mr", "mrs", "dr", "ca", "approx", "z.b", "d.h", "bzw", "т.е", "т.к", "напр", "см", "стр",
    ]

    private static func isEnd(_ letter: Letter) -> Bool { !letter.isQuoted && ends.contains(letter.character) }

    private struct Letter {
        let character: Character
        /// Part of code or of an address: whatever stands there is no punctuation.
        var isQuoted = false
    }

    /// The text without the marks of Markdown.
    private static func plain(_ text: Substring) -> [Letter] {
        let source = Array(text)
        var result: [Letter] = []
        var index = 0
        func end(of mark: Character, from start: Int) -> Int? { source[start...].firstIndex(of: mark) }
        while index < source.count {
            let character = source[index]
            switch character {
            case "`":
                let run = source[index...].prefix { $0 == "`" }.count
                guard let close = end(of: "`", from: index + run) else { index += run; continue }
                result += source[(index + run)..<close].map { Letter(character: $0, isQuoted: true) }
                index = close + source[close...].prefix { $0 == "`" }.count
                continue
            case "[":
                // "[words](address)": only the words.
                if let close = end(of: "]", from: index), close + 1 < source.count, source[close + 1] == "(", let after = end(of: ")", from: close) {
                    result += plain(text.dropFirst(index + 1).prefix(close - index - 1))
                    index = after + 1
                    continue
                }
            case "<":
                if let close = end(of: ">", from: index), source[index..<close].contains(":") {
                    result += source[(index + 1)..<close].map { Letter(character: $0, isQuoted: true) }
                    index = close + 1
                    continue
                }
            case "*", "_":
                let run = source[index...].prefix { $0 == character }.count
                let before = index > 0 ? source[index - 1] : " ", after = index + run < source.count ? source[index + run] : " "
                // Alone it is a sign, and inside a word part of it, as in "my_file" or "2*3".
                let isSign = before.isWhitespace && after.isWhitespace || isPartOfWord(before) && isPartOfWord(after)
                if !isSign { index += run; continue }
            default:
                // An address up to its last sign, which may be the end of the sentence.
                if source[index...].starts(with: "https://") || source[index...].starts(with: "http://") {
                    var address = source[index...].prefix { !$0.isWhitespace }
                    while let last = address.last, ends.contains(last) || closing.contains(last) || last == "*" { address.removeLast() }
                    result += address.map { Letter(character: $0, isQuoted: true) }
                    index += address.count
                    continue
                }
            }
            result.append(Letter(character: character))
            index += 1
        }
        return result
    }

    private static func isPartOfWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
}

extension String {
    /// Says that it goes on where it does.
    func cut(to length: Int) -> String { count > length ? prefix(length - 1) + "…" : self }
}
