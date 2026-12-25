/// One word of a command line, as the shell understands it: without quotes, but with a place kept for everything
/// that is only known when it runs.
struct ShellWord {
    /// Bytes that no text contains, for what is not known.
    enum Unknown {
        static let variable: UInt8 = 1, output: UInt8 = 2, process: UInt8 = 4
        /// Stands for these three if somebody writes them into a command.
        static let replacement: UInt8 = 3
        static func contains(_ byte: UInt8) -> Bool { byte == variable || byte == output || byte == process }
    }

    struct Variable {
        /// `nil` for the likes of "$1" and "${a%b}".
        let name: String?
        let isQuoted: Bool
        /// What runs in "$(…)", when that is not more than two commands.
        var output: [ShellCommand] = []
    }

    var bytes: [UInt8] = []
    /// Where each byte stands in the command the panel shows.
    var places: [Int] = []
    /// One for each unknown byte, in order.
    var variables: [Variable] = []
    /// All of it in the command the panel shows, with its quotes.
    var range = 0..<0
    /// Which bytes were quoted, in order. "''" leaves an empty range.
    private(set) var quotes: [Range<Int>] = []
    /// Contains "*", "?", "[" or "{", which stand for something else.
    var hasPattern = false

    var text: String { String(decoding: bytes, as: UTF8.self) }
    var isKnown: Bool { !bytes.contains(where: Unknown.contains) }
    /// A word with quotes is no keyword, and what is quoted no name of a variable.
    var firstQuoted: Int? { quotes.first?.lowerBound }

    /// These bytes, with the variables and quotes among them.
    func part(_ range: Range<Int>) -> ShellWord {
        var word = self
        let before = bytes[..<range.lowerBound].count(where: Unknown.contains)
        let start = range.lowerBound
        word.bytes = Array(bytes[range])
        word.places = Array(places[range])
        word.variables = Array(variables.dropFirst(before).prefix(word.bytes.count(where: Unknown.contains)))
        word.quotes = quotes.filter { $0.lowerBound <= range.upperBound && $0.upperBound >= start }
            .map { max($0.lowerBound, start) - start..<min($0.upperBound, range.upperBound) - start }
        return word
    }

    func dropping(_ count: Int) -> ShellWord { part(min(count, bytes.count)..<bytes.count) }

    static func + (first: ShellWord, second: ShellWord) -> ShellWord {
        var word = first
        word.bytes += second.bytes
        word.places += second.places
        word.variables += second.variables
        word.quotes += second.quotes.map { $0.lowerBound + first.bytes.count..<$0.upperBound + first.bytes.count }
        return word
    }

    /// - Returns: `nil` when `mark` is not in it.
    func replacing(_ mark: [UInt8], with other: ShellWord) -> ShellWord? {
        guard !mark.isEmpty, bytes.count >= mark.count else { return nil }
        var word = self
        (word.bytes, word.places, word.variables, word.quotes) = ([], [], [], [])
        var variable = variables.makeIterator(), index = 0, isFound = false
        while index < bytes.count {
            if bytes[index] == mark[0], bytes[index...].starts(with: mark) {
                word.bytes += other.bytes
                word.places += other.bytes.map { _ in places[index] }
                word.variables += other.variables
                index += mark.count
                isFound = true
            } else {
                word.bytes.append(bytes[index])
                word.places.append(places[index])
                if Unknown.contains(bytes[index]), let known = variable.next() { word.variables.append(known) }
                index += 1
            }
        }
        return isFound ? word : nil
    }

    /// "a{b,c}" as "ab" and "ac". Of "{1..9}" only is known that it stands for something.
    /// - Returns: `nil` when they are too many.
    var withoutBraces: [ShellWord]? {
        guard hasPattern, bytes.contains(where: { $0 == "{" }), hasUnquoted("{") else { return [self] }
        guard bytes.count <= 300, quotes.count <= 300 else { return nil }
        var waiting = [self], done: [ShellWord] = []
        while let word = waiting.popLast() {
            guard let (range, commas) = word.braces else {
                done.append(word)
                continue
            }
            let before = word.part(0..<range.lowerBound), after = word.part(range.upperBound..<word.bytes.count)
            if commas.isEmpty {
                var middle = ShellWord()
                middle.append(unknown: Unknown.variable, isQuoted: false, at: word.places[range.lowerBound])
                waiting.append(before + middle + after)
            }
            let edges = [range.lowerBound] + commas + [range.upperBound - 1]
            for (start, end) in zip(edges, edges.dropFirst()).reversed() where !commas.isEmpty {
                waiting.append(before + word.part(start + 1..<end) + after)
            }
            guard waiting.count + done.count <= 128 else { return nil }
        }
        // A shell leaves out what is empty, unless there are quotes.
        return done.filter { !$0.bytes.isEmpty || $0.firstQuoted != nil }.map { word in
            var word = word
            word.hasPattern = word.hasUnquoted("*?[{")
            return word
        }
    }

    private func hasUnquoted(_ signs: String) -> Bool {
        var rest = quotes[...]
        for (index, byte) in bytes.enumerated() {
            while let quote = rest.first, quote.upperBound <= index { rest.removeFirst() }
            if signs.utf8.contains(byte), !(rest.first?.contains(index) ?? false) { return true }
        }
        return false
    }

    /// The first pair of braces that stands for something: with a comma in it, or with "..".
    private var braces: (range: Range<Int>, commas: [Int])? {
        var signs = bytes
        for quote in quotes { for index in quote { signs[index] = 0 } }
        for start in signs.indices where signs[start] == "{" {
            var depth = 0, commas: [Int] = [], hasDots = false
            for index in start..<signs.count {
                switch signs[index] {
                case "{": depth += 1
                case "}": depth -= 1
                case "," where depth == 1: commas.append(index)
                case "." where depth == 1 && signs[index - 1] == ".": hasDots = true
                default: break
                }
                if depth == 0 {
                    if !commas.isEmpty || hasDots { return (start..<index + 1, commas) }
                    break
                }
            }
        }
        return nil
    }

    /// What was added since then was in quotes.
    mutating func quote(from start: Int) {
        if let last = quotes.last, last.upperBound == start {
            quotes[quotes.count - 1] = last.lowerBound..<bytes.count
        } else {
            quotes.append(start..<bytes.count)
        }
    }

    mutating func removeQuotes() { quotes = [] }

    /// "(a|b)" and the like in a pattern of zsh.
    mutating func append(anythingAt place: Int) {
        bytes.append(UInt8(ascii: "*"))
        places.append(place)
        hasPattern = true
    }

    mutating func append(unknown byte: UInt8, name: String? = nil, isQuoted: Bool = true, output: ArraySlice<ShellCommand> = [], at place: Int) {
        bytes.append(byte)
        places.append(place)
        variables.append(Variable(name: name, isQuoted: isQuoted, output: output.count > 2 ? [] : Array(output)))
    }

    /// Whether it stands for the same. The output of two commands looks alike until it is known.
    func isSame(as other: ShellWord) -> Bool {
        func outputs(_ word: ShellWord) -> [ObjectIdentifier] { word.variables.flatMap(\.output).map(ObjectIdentifier.init) }
        return bytes == other.bytes && hasPattern == other.hasPattern && outputs(self) == outputs(other)
    }

    /// "NAME=" or "NAME+=" and what follows, where a shell looks for it. Of "NAME[…]=" only the name is known.
    var assignment: (name: String, value: ShellWord, isAddition: Bool)? {
        guard let equals = bytes.firstIndex(of: UInt8(ascii: "=")) else { return nil }
        if let bracket = bytes[..<equals].firstIndex(of: UInt8(ascii: "[")), bracket <= firstQuoted ?? bracket,
            let end = closingBracket(of: bracket),
            bytes[(end + 1)...].starts(with: Array("=".utf8)) || bytes[(end + 1)...].starts(with: Array("+=".utf8)) {
            let name = bytes[..<bracket]
            guard let first = name.first, !first.isDigit, name.allSatisfy(\.isNamePart) else { return nil }
            var value = ShellWord()
            value.append(unknown: Unknown.output, isQuoted: false, at: places.first ?? 0)
            return (String(decoding: name, as: UTF8.self), value, false)
        }
        guard equals <= firstQuoted ?? equals else { return nil }
        return textAssignment
    }

    private func closingBracket(of start: Int) -> Int? {
        var depth = 0
        for index in start..<bytes.count {
            if bytes[index] == "[" { depth += 1 }
            if bytes[index] == "]" { depth -= 1 }
            if depth == 0 { return index }
        }
        return nil
    }

    /// "NAME[", which is no name of a program. What could not be read as an assignment is not harmless for that.
    var looksLikeArray: Bool {
        let name = bytes.prefix(while: \.isNamePart)
        return hasPattern && !name.isEmpty && name.count < bytes.count && bytes[name.count] == "["
    }

    /// The same for a program like "env", which does not see any quotes.
    var textAssignment: (name: String, value: ShellWord, isAddition: Bool)? {
        guard let equals = bytes.firstIndex(of: UInt8(ascii: "=")), equals > 0 else { return nil }
        let isAddition = bytes[equals - 1] == UInt8(ascii: "+")
        let name = bytes[..<(isAddition ? equals - 1 : equals)]
        guard let first = name.first, !first.isDigit, name.allSatisfy(\.isNamePart) else { return nil }
        var value = dropping(equals + 1)
        value.removeQuotes()
        return (String(decoding: name, as: UTF8.self), value, isAddition)
    }
}

/// One program that is started, with everything the shell gives it.
final class ShellCommand {
    enum Input {
        case none
        /// From the command before the "|", if that is a simple one and the first.
        case pipe(ShellCommand?)
        /// Written into the command itself: "<<" and "<<<".
        case text(ShellWord)
        case file
    }

    var input: Input
    var words: [ShellWord] = []
    /// `nil` when the value cannot be known.
    var assignments: [(name: String, value: ShellWord?)] = []
    /// "for name in values".
    var loop: (name: String, values: [ShellWord])?
    /// The files after ">".
    var targets: [ShellWord] = []
    /// With ">>", so there is something in them already.
    var isAppending = false

    init(input: Input) { self.input = input }
}

/// Reads a command line far enough to tell which programs it starts, also inside of "$(…)", loops and here-documents.
/// Not everything a shell can do is understood. What is not is said, and never passed over.
struct ShellParser {
    /// In the order they are written. What a word contains comes before the command the word belongs to.
    private(set) var commands: [ShellCommand] = []
    /// `false` after an open quote, too many levels and the like. `commands` then holds what came before.
    private(set) var isUnderstood = true
    /// There is more inside of each other than is followed.
    private(set) var isTooDeep = false
    /// Functions the command makes. One can be called like a program that everybody knows.
    private(set) var functions: Set<String> = []

    static let maxLevel = 8

    private let bytes: [UInt8]
    private let places: [Int]?
    private var index = 0
    private var limit: Int
    private var level: Int
    private var blocks = 0
    private var failedSums = 0
    private var documents: [(command: ShellCommand, end: [UInt8], isIndented: Bool, isQuoted: Bool)] = []

    /// - Parameter places: where each byte stands in the command the panel shows; `nil` when this is that command.
    init(_ bytes: [UInt8], places: [Int]? = nil, level: Int = 0) {
        self.bytes = bytes
        self.places = places
        self.level = level
        limit = bytes.count
    }

    mutating func parse() {
        if level > Self.maxLevel { return giveUp(isTooDeep: true) }
        list(until: .end, input: .none)
    }

    // MARK: Lists of commands

    private enum End: Equatable {
        case end, parenthesis, keyword(String)
        /// Of one branch of a "case".
        case branch
    }

    /// - Returns: whether it ended with the keyword that closes the whole "case".
    @discardableResult
    private mutating func list(until end: End, input: ShellCommand.Input) -> Bool {
        var current = input
        var last: ShellCommand?
        while true {
            skipBlanks()
            guard let byte = peek() else {
                if end != .end { isUnderstood = false }
                return false
            }
            switch byte {
            case "\n":
                index += 1
                readDocuments()
                current = input
            case ";":
                index += 1
                current = input
                guard peek() == ";" || end == .branch && peek() == "&" else { continue }
                while peek() == ";" || peek() == "&" { index += 1 }
                if end == .branch { return false }
            case "&" where peek(1) != ">":
                index += peek(1) == "&" ? 2 : 1
                current = input
            case "|":
                if peek(1) == "|" {
                    index += 2
                    current = input
                } else {
                    index += peek(1) == "&" ? 2 : 1
                    // Only the first of a pipeline is remembered. A long chain would use up the stack when it goes.
                    if case .pipe = last?.input { last = nil }
                    current = .pipe(last)
                }
                last = nil
            case "#":
                skipLine()
            case ")":
                index += 1
                if end == .parenthesis { return false }
                isUnderstood = false
            case "(":
                index += 1
                if peek() == "(", sum() { continue }
                nested { $0.list(until: .parenthesis, input: current) }
                last = nil
            default:
                guard let word = nextWord() else {
                    // "> file" can stand before the program, too.
                    last = command(startingWith: nil, input: current)
                    continue
                }
                guard word.firstQuoted == nil, let keyword = Keyword(word.bytes) else {
                    last = command(startingWith: word, input: current)
                    continue
                }
                last = nil
                switch keyword {
                case .skipped: continue
                case .closing(let text):
                    if end == .keyword(text) { return false }
                    if end == .branch, text == "esac" { return true }
                    isUnderstood = false
                case .opening(let closing):
                    block { $0.list(until: .keyword(closing), input: current) }
                case .loop:
                    loopVariable()
                    block { $0.list(until: .keyword("done"), input: current) }
                case .choice:
                    block { $0.branches(input: current) }
                case .test:
                    test()
                case .function:
                    functionNames()
                }
            }
        }
    }

    private enum Keyword {
        case skipped, opening(String), closing(String), loop, choice, test, function

        init?(_ bytes: [UInt8]) {
            guard bytes.count <= 8 else { return nil }
            switch String(decoding: bytes, as: UTF8.self) {
            case "then", "else", "elif", "do", "!", "coproc": self = .skipped
            case "function": self = .function
            case "if": self = .opening("fi")
            case "while", "until": self = .opening("done")
            case "{": self = .opening("}")
            case "for", "select": self = .loop
            case "case": self = .choice
            case "[[": self = .test
            case "fi", "done", "}", "esac": self = .closing(String(decoding: bytes, as: UTF8.self))
            default: return nil
            }
        }
    }

    /// In zsh there can be several. What follows is read like any other command.
    private mutating func functionNames() {
        while true {
            skipBlanks()
            let start = index
            guard let word = nextWord() else { return }
            if word.bytes == [UInt8(ascii: "{")] { return index = start }
            functions.insert(word.text)
        }
    }

    /// "x in a b c", or "((i = 0; i < 3; i++))".
    private mutating func loopVariable() {
        skipBlanks()
        if peek() == "(", peek(1) == "(" {
            index += 1
            if !sum() { giveUp() }
            return
        }
        guard let name = nextWord()?.text else { return }
        let command = ShellCommand(input: .none)
        skipBlanksAndLines()
        let start = index
        if nextWord()?.text == "in" {
            skipBlanks()
            var values: [ShellWord] = []
            while let word = nextWord() {
                values.append(word)
                skipBlanks()
            }
            command.loop = (name, values)
        } else {
            index = start
            command.assignments.append((name, nil))
        }
        commands.append(command)
    }

    private mutating func branches(input: ShellCommand.Input) {
        skipBlanks()
        _ = nextWord()
        skipBlanksAndLines()
        _ = nextWord()
        while true {
            skipBlanksAndLines()
            if peek() == "(" { index += 1 }
            skipBlanks()
            guard let pattern = nextWord() else { return giveUp() }
            if pattern.firstQuoted == nil, pattern.text == "esac" { return }
            while let byte = peek(), byte != ")" {
                if nextWord() == nil { index += 1 }
            }
            guard peek() != nil else { return giveUp() }
            index += 1
            if list(until: .branch, input: input) || peek() == nil { return }
        }
    }

    /// Between "[[" and "]]" the signs mean something else.
    private mutating func test() {
        while true {
            skipBlanksAndLines()
            guard peek() != nil else { return giveUp() }
            guard let word = nextWord() else {
                index += 1
                continue
            }
            if word.firstQuoted == nil, word.text == "]]" { return }
        }
    }

    // MARK: One command

    /// - Returns: `nil` when it only gave a function its name.
    private mutating func command(startingWith first: ShellWord?, input: ShellCommand.Input) -> ShellCommand? {
        let command = ShellCommand(input: input)
        var next = first
        while true {
            if let word = next {
                let isArray = peek() == "(" && word.bytes.last.map { $0 == "=" } ?? false
                if isArray { array() }
                if command.words.isEmpty, let (name, value, isAddition) = word.assignment {
                    command.assignments.append((name, isArray || isAddition ? nil : value))
                } else if let byte = peek(), byte == "<" || byte == ">", !word.bytes.isEmpty, word.bytes.allSatisfy(\.isDigit) {
                    // The number of the stream that is redirected.
                } else {
                    command.words.append(word)
                }
                next = nil
            }
            skipBlanks()
            guard let byte = peek() else { break }
            switch byte {
            case "\n", ";", "|", ")":
                commands.append(command)
                return command
            case "&":
                guard peek(1) == ">" else {
                    commands.append(command)
                    return command
                }
                index += 1
                redirect(command)
            case "<" where peek(1) != "(", ">" where peek(1) != "(":
                redirect(command)
            case "#":
                skipLine()
            case "(":
                let isAttached = index > 0 && bytes[index - 1] != " " && bytes[index - 1] != "\t"
                index += 1
                skipBlanks()
                if command.words.count == 1, peek() == ")" {
                    index += 1
                    functions.insert(command.words[0].text)
                    return nil
                }
                // Not in a place where a shell expects it. A pattern of zsh can even run something in there.
                isUnderstood = false
                if isAttached, !command.words.isEmpty { command.words[command.words.count - 1].append(anythingAt: place(index - 1)) }
                nested { $0.list(until: .parenthesis, input: .none) }
            default:
                next = nextWord()
            }
        }
        commands.append(command)
        return command
    }

    private mutating func array() {
        index += 1
        while true {
            skipBlanksAndLines()
            guard let byte = peek() else { return giveUp() }
            if byte == ")" {
                index += 1
                return
            }
            if nextWord() == nil { index += 1 }
        }
    }

    private mutating func redirect(_ command: ShellCommand) {
        let start = index
        while let byte = peek(), byte == "<" || byte == ">" { index += 1 }
        let sign = String(decoding: bytes[start..<index], as: UTF8.self)
        var isIndented = false, isStream = false
        if sign == "<<", peek() == "-" {
            isIndented = true
            index += 1
        } else if peek() == "&" {
            isStream = true
            index += 1
        } else if peek() == "|" || peek() == "!" && sign.hasSuffix(">") {
            // Both mean "even if the file exists", the second one to zsh.
            index += 1
        }
        skipBlanks()
        let wordStart = index
        guard var word = nextWord() else {
            isUnderstood = false
            return
        }
        if peek() == "(" { word.append(anythingAt: place(index)) }
        switch sign {
        case "<<<":
            command.input = .text(word)
        case "<<":
            command.input = .file
            let written = bytes[wordStart..<index]
            // Shells do not agree where "<<$'E'" ends, so what follows could be a program.
            let isOdd = zip(written, written.dropFirst()).contains { $0 == "$" && ($1 == "'" || $1 == "\"") }
            if isOdd {
                var unknown = word
                unknown.append(unknown: ShellWord.Unknown.output, isQuoted: false, at: place(wordStart))
                let other = ShellCommand(input: .none)
                other.words = [unknown]
                commands.append(other)
                isUnderstood = false
            }
            documents.append((command, isOdd ? word.bytes : withoutQuotes(wordStart..<index), isIndented, word.firstQuoted != nil))
        case "<":
            command.input = word.bytes.contains(ShellWord.Unknown.process) ? .pipe(nil) : .file
        default:
            if sign.contains(">>") { command.isAppending = true }
            if !isStream || !word.bytes.allSatisfy({ $0.isDigit || $0 == "-" }) { command.targets.append(word) }
        }
    }

    /// The end of a here-document is written like a word, but nothing in it stands for something else.
    private func withoutQuotes(_ range: Range<Int>) -> [UInt8] {
        var result: [UInt8] = [], quote: UInt8?
        var index = range.lowerBound
        while index < range.upperBound {
            let byte = bytes[index]
            index += 1
            if byte == quote {
                quote = nil
            } else if quote == nil, byte == "'" || byte == "\"" {
                quote = byte
            } else if byte == "\\", index < range.upperBound, quote == nil || quote == "\"" && "$`\"\\".utf8.contains(bytes[index]) {
                result.append(bytes[index])
                index += 1
            } else {
                result.append(byte)
            }
        }
        return result
    }

    /// The texts after "<<", which start on the next line.
    private mutating func readDocuments() {
        let waiting = documents
        documents = []
        for (command, end, isIndented, isQuoted) in waiting {
            let start = index
            var found: Int?
            /// Lines that go on after a "\" at their end.
            var open: (text: [UInt8], start: Int)?
            while index < limit, found == nil {
                let line = index
                let lineEnd = bytes[index..<limit].firstIndex { $0 == "\n" } ?? limit
                index = min(lineEnd + 1, limit)
                let text = isIndented ? bytes[line..<lineEnd].drop { $0 == "\t" } : bytes[line..<lineEnd]
                let isEnd = text.elementsEqual(end)
                if !isQuoted, text.last.map({ $0 == "\\" }) ?? false, !text.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2) {
                    open = ((open?.text ?? []) + text.dropLast(), open?.start ?? line)
                } else if let whole = open {
                    if whole.text + text == end { found = whole.start }
                    // Shells may differ about this one.
                    if isEnd { isUnderstood = false }
                    open = nil
                } else if isEnd {
                    found = line
                }
            }
            if found == nil { isUnderstood = false }
            let bodyEnd = found ?? limit
            var body = ShellWord()
            if isQuoted {
                append(start..<bodyEnd, to: &body)
            } else {
                let (after, outerLimit) = (index, limit)
                (index, limit) = (start, bodyEnd)
                expand(&body, untilQuote: false)
                (index, limit) = (after, outerLimit)
            }
            body.range = place(start)..<place(start) + 1
            command.input = .text(body)
        }
    }

    // MARK: Words

    /// - Returns: `nil`, without having moved, when no word starts here.
    private mutating func nextWord() -> ShellWord? {
        let start = index
        var word = ShellWord()
        if peek() == "=", peek(1) == "(" {
            // To zsh this is a file with the output of a command, like "<(…)".
            index += 2
            nested { $0.list(until: .parenthesis, input: .none) }
            word.append(unknown: ShellWord.Unknown.process, at: place(start))
        }
        loop: while index < limit {
            let byte = bytes[index]
            guard Self.isSpecial[Int(byte)] else {
                let first = index
                repeat { index += 1 } while index < limit && !Self.isSpecial[Int(bytes[index])]
                append(first..<index, to: &word)
                continue
            }
            switch byte {
            case "<" where peek(1) == "(", ">" where peek(1) == "(":
                let place = place(index), first = commands.count
                index += 2
                nested { $0.list(until: .parenthesis, input: byte == ">" ? .pipe(nil) : .none) }
                word.append(unknown: ShellWord.Unknown.process, output: commands[first...], at: place)
            case " ", "\t", "\n", ";", "&", "|", "(", ")", "<", ">":
                break loop
            case "\\":
                index += 1
                if peek() == "\n" {
                    index += 1
                } else if peek() == nil {
                    isUnderstood = false
                } else {
                    let count = word.bytes.count
                    append(index..<index + 1, to: &word)
                    word.quote(from: count)
                    index += 1
                }
            case "'":
                index += 1
                let count = word.bytes.count
                let end = bytes[index..<limit].firstIndex { $0 == "'" }
                append(index..<(end ?? limit), to: &word)
                word.quote(from: count)
                index = min((end ?? limit) + 1, limit)
                if end == nil { isUnderstood = false }
            case "\"":
                index += 1
                let count = word.bytes.count
                expand(&word, untilQuote: true)
                word.quote(from: count)
            case "`":
                backquoted(&word, isQuoted: false)
            case "$":
                dollar(&word, isQuoted: false)
            case "*", "?", "[", "{":
                word.hasPattern = true
                append(index..<index + 1, to: &word)
                index += 1
            default:
                word.append(unknown: byte, isQuoted: false, at: place(index))
                index += 1
            }
        }
        guard index > start else { return nil }
        word.range = place(start)..<max(place(start), place(index - 1)) + 1
        return word
    }

    private static let isSpecial: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        for byte in " \t\n;&|()<>\\'\"`$*?[{\u{1}\u{2}\u{4}".utf8 { table[Int(byte)] = true }
        return table
    }()

    /// Text in which only "$", "`" and "\" mean something, up to the quote that ends it.
    private mutating func expand(_ word: inout ShellWord, untilQuote endsWithQuote: Bool) {
        while index < limit {
            let first = index
            while index < limit, !Self.isSpecialInQuotes[Int(bytes[index])] { index += 1 }
            if index > first { append(first..<index, to: &word) }
            guard let byte = peek() else { break }
            switch byte {
            case "\\":
                let isEscape = peek(1).map { "$`\"\\\n".utf8.contains($0) } ?? false
                index += isEscape ? 1 : 0
                if peek() != "\n" || !isEscape { append(index..<index + 1, to: &word) }
                index += 1
            case "\"":
                if endsWithQuote {
                    index += 1
                    return
                }
                append(index..<index + 1, to: &word)
                index += 1
            case "`":
                backquoted(&word, isQuoted: true)
            case "$":
                dollar(&word, isQuoted: true)
            default:
                word.append(unknown: byte, at: place(index))
                index += 1
            }
        }
        if endsWithQuote { isUnderstood = false }
    }

    private static let isSpecialInQuotes: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        for byte in "\\\"`$\u{1}\u{2}\u{4}".utf8 { table[Int(byte)] = true }
        return table
    }()

    /// "`…`" has to be freed from its backslashes before it can be read.
    private mutating func backquoted(_ word: inout ShellWord, isQuoted: Bool) {
        let start = index
        index += 1
        var inner = ShellWord()
        while let byte = peek(), byte != "`" {
            if byte == "\\", let next = peek(1), "$`\\".utf8.contains(next) || isQuoted && next == "\"" { index += 1 }
            append(index..<index + 1, to: &inner)
            index += 1
        }
        if peek() == nil { isUnderstood = false }
        index = min(index + 1, limit)
        var parser = ShellParser(inner.bytes, places: inner.places, level: level + 1)
        parser.blocks = blocks
        parser.parse()
        commands += parser.commands
        functions.formUnion(parser.functions)
        if !parser.isUnderstood { isUnderstood = false }
        if parser.isTooDeep { isTooDeep = true }
        word.append(unknown: ShellWord.Unknown.output, isQuoted: isQuoted, output: parser.commands[...], at: place(start))
    }

    private mutating func dollar(_ word: inout ShellWord, isQuoted: Bool) {
        let start = index
        index += 1
        switch peek() {
        case "(":
            index += 1
            if peek() == "(", sum() {
                append(start..<start + 1, to: &word)
                word.bytes[word.bytes.count - 1] = UInt8(ascii: "0")
                return
            }
            let first = commands.count
            nested { $0.list(until: .parenthesis, input: .none) }
            word.append(unknown: ShellWord.Unknown.output, isQuoted: isQuoted, output: commands[first...], at: place(start))
        case "{":
            index += 1
            let name = braces()
            word.append(unknown: ShellWord.Unknown.variable, name: name, isQuoted: isQuoted, at: place(start))
        case "'" where !isQuoted:
            index += 1
            let count = word.bytes.count
            escaped(&word)
            word.quote(from: count)
        case "\"" where !isQuoted:
            return
        case let byte? where byte.isNamePart && !byte.isDigit:
            let first = index
            while let byte = peek(), byte.isNamePart { index += 1 }
            let name = String(decoding: bytes[first..<index], as: UTF8.self)
            word.append(unknown: ShellWord.Unknown.variable, name: name, isQuoted: isQuoted, at: place(start))
        case let byte? where byte.isDigit || "@*#?-$!".utf8.contains(byte):
            index += 1
            word.append(unknown: ShellWord.Unknown.variable, isQuoted: isQuoted, at: place(start))
        default:
            append(start..<start + 1, to: &word)
        }
    }

    /// "${…}" after its first brace.
    /// - Returns: the name, if there is nothing else in it.
    private mutating func braces() -> String? {
        let start = index
        while let byte = peek(), byte.isNamePart { index += 1 }
        if peek() == "}" {
            index += 1
            return String(decoding: bytes[start..<index - 1], as: UTF8.self)
        }
        if index > start, peek() == "=" || peek() == ":" && peek(1) == "=" {
            // "${name:=value}" sets it, if it has no value yet.
            let command = ShellCommand(input: .none)
            command.assignments = [(String(decoding: bytes[start..<index], as: UTF8.self), nil)]
            commands.append(command)
        }
        nested { parser in
            var rest = ShellWord()
            while let byte = parser.peek(), byte != "}" {
                switch byte {
                case "\\": parser.index = min(parser.index + 2, parser.limit)
                case "\"":
                    parser.index += 1
                    parser.expand(&rest, untilQuote: true)
                case "`": parser.backquoted(&rest, isQuoted: true)
                case "$": parser.dollar(&rest, isQuoted: true)
                default: parser.index += 1
                }
            }
            if parser.peek() == nil { parser.isUnderstood = false }
            parser.index = min(parser.index + 1, parser.limit)
        }
        return nil
    }

    /// "$'…'", where "\x72" is an "r".
    private mutating func escaped(_ word: inout ShellWord) {
        while let byte = peek(), byte != "'" {
            guard byte == "\\", let letter = peek(1) else {
                append(index..<index + 1, to: &word)
                index += 1
                continue
            }
            let start = index
            index += 2
            func number(_ digits: Int, _ radix: Int) -> UInt32 {
                let first = index
                while index < first + digits, let byte = peek(), Int(String(UnicodeScalar(byte)), radix: radix) != nil { index += 1 }
                return UInt32(String(decoding: bytes[first..<index], as: UTF8.self), radix: radix) ?? 0
            }
            let decoded: [UInt8]
            switch letter {
            case "x": decoded = [UInt8(truncatingIfNeeded: number(2, 16))]
            case "u", "U": decoded = UnicodeScalar(number(letter == "u" ? 4 : 8, 16)).map { Array(String($0).utf8) } ?? []
            case _ where letter >= 48 && letter <= 55:
                index -= 1
                decoded = [UInt8(truncatingIfNeeded: number(3, 8))]
            case "n": decoded = [10]
            case "t": decoded = [9]
            case "a", "b", "e", "E", "f", "r", "v", "c": decoded = [ShellWord.Unknown.replacement]
            default: decoded = [letter]
            }
            for byte in decoded {
                word.bytes.append(ShellWord.Unknown.contains(byte) ? ShellWord.Unknown.replacement : byte)
                word.places.append(place(start))
            }
        }
        if peek() == nil { isUnderstood = false }
        index = min(index + 1, limit)
    }

    /// "((…))" from its second parenthesis. Numbers start nothing, but "$(…)" in between does.
    /// - Returns: `false`, without having moved, when these are two commands in parentheses.
    private mutating func sum() -> Bool {
        let (start, count) = (index, commands.count)
        guard failedSums < 4 else { return false }
        guard level < Self.maxLevel else {
            giveUp(isTooDeep: true)
            return true
        }
        level += 1
        defer { level -= 1 }
        index += 1
        var open = 0
        var word = ShellWord()
        while let byte = peek() {
            switch byte {
            case "(": open += 1
            case ")" where open > 0: open -= 1
            case ")" where peek(1) == ")":
                index += 2
                return true
            case ")":
                failedSums += 1
                index = start
                commands.removeLast(commands.count - count)
                return false
            case "$":
                dollar(&word, isQuoted: true)
                continue
            case "`":
                backquoted(&word, isQuoted: true)
                continue
            default: break
            }
            index += 1
        }
        giveUp()
        return true
    }

    // MARK: Helpers

    private mutating func nested(_ body: (inout Self) -> Void) {
        guard level < Self.maxLevel else { return giveUp(isTooDeep: true) }
        level += 1
        body(&self)
        level -= 1
    }

    /// Loops and the like are not counted as levels, but must not use up the stack.
    private mutating func block(_ body: (inout Self) -> Void) {
        guard blocks < 20 else { return giveUp(isTooDeep: true) }
        blocks += 1
        body(&self)
        blocks -= 1
    }

    private mutating func giveUp(isTooDeep: Bool = false) {
        isUnderstood = false
        if isTooDeep { self.isTooDeep = true }
        index = limit
    }

    private func peek(_ offset: Int = 0) -> UInt8? {
        index + offset < limit ? bytes[index + offset] : nil
    }

    /// An empty text at the end stands where the last byte is.
    private func place(_ index: Int) -> Int {
        let index = max(0, min(index, bytes.count - 1))
        return places?[index] ?? index
    }

    private func append(_ range: Range<Int>, to word: inout ShellWord) {
        word.bytes.append(contentsOf: bytes[range])
        if let places { word.places.append(contentsOf: places[range]) } else { word.places.append(contentsOf: range) }
        // In a text that was put together before, there can be something unknown in quotes, too.
        for byte in bytes[range] where ShellWord.Unknown.contains(byte) { word.variables.append(.init(name: nil, isQuoted: true)) }
    }

    private mutating func skipBlanks() {
        while let byte = peek() {
            if byte == " " || byte == "\t" {
                index += 1
            } else if byte == "\\", peek(1) == "\n" {
                index += 2
            } else {
                return
            }
        }
    }

    private mutating func skipBlanksAndLines() {
        while true {
            skipBlanks()
            if peek() == "\n" {
                index += 1
                readDocuments()
            } else if peek() == "#" {
                skipLine()
            } else {
                return
            }
        }
    }

    private mutating func skipLine() {
        while let byte = peek(), byte != "\n" { index += 1 }
    }
}

extension UInt8 {
    var isDigit: Bool { self >= 48 && self <= 57 }
    var isNamePart: Bool { isDigit || self == 95 || self >= 65 && self <= 90 || self >= 97 && self <= 122 }
}

/// So that a byte can be compared with a letter.
func ~= (letter: UnicodeScalar, byte: UInt8) -> Bool { byte == UInt8(ascii: letter) }
func ~= (letter: UnicodeScalar, byte: UInt8?) -> Bool { byte == UInt8(ascii: letter) }
func == (byte: UInt8, letter: UnicodeScalar) -> Bool { byte == UInt8(ascii: letter) }
func == (byte: UInt8?, letter: UnicodeScalar) -> Bool { byte == UInt8(ascii: letter) }
func != (byte: UInt8, letter: UnicodeScalar) -> Bool { byte != UInt8(ascii: letter) }
func != (byte: UInt8?, letter: UnicodeScalar) -> Bool { byte != UInt8(ascii: letter) }
