import Foundation

/// What the client of a database does with a text besides sending it: it starts programs and writes files.
///
/// Each client reads its text in a way of its own, and which one it is does not matter here: whatever starts a program in one
/// of them counts in all. A command that the client puts together itself, out of escapes, variables or pieces, is not known.
/// What a statement puts together in the database cannot be seen here. Tried with psql 18 and sqlite3 3.54; mysql, snowsql, sqlcmd and cockroach by their documentation.
struct DatabaseText {
    /// Where the texts for a shell are.
    private(set) var commands: [Range<Int>] = []
    private(set) var writesFiles = false
    /// It starts a program, but the text does not say which one in plain words.
    private(set) var startsUnknown = false
    private(set) var variables = Variables()

    /// psql's own: ":a" is replaced by what "a" was set to before anything is read, so it can be any part of a command. In
    /// quotes, ":'a'", it stays a value, which can still be run: "do :'a'".
    struct Variables {
        var areSet = false
        var areUsed = false
        var areUsedInQuotes = false
        /// Something in the text takes a value for statements.
        var areRun = false

        var hideCommand: Bool { areSet && (areUsed || areUsedInQuotes && areRun) }

        mutating func set(_ name: String) {
            // Those psql itself reads take only words it knows.
            let own = ["ON_ERROR_STOP", "ON_ERROR_ROLLBACK", "ECHO", "ECHO_HIDDEN", "VERBOSITY", "SHOW_CONTEXT", "QUIET", "AUTOCOMMIT"]
            if !own.contains(name) { areSet = true }
        }

        static func + (first: Variables, second: Variables) -> Variables {
            Variables(
                areSet: first.areSet || second.areSet, areUsed: first.areUsed || second.areUsed,
                areUsedInQuotes: first.areUsedInQuotes || second.areUsedInQuotes, areRun: first.areRun || second.areRun
            )
        }
    }

    private let bytes: [UInt8]
    /// In MySQL they are the quotes around names, in psql around a command.
    private let hasQuotedNames: Bool

    init(_ bytes: [UInt8], hasQuotedNames: Bool) {
        self.bytes = bytes
        self.hasQuotedNames = hasQuotedNames
        var start = 0
        for line in bytes.split(separator: 10, omittingEmptySubsequences: false) {
            read(start..<start + line.count)
            start += line.count + 1
        }
        readWords()
        readVariables()
    }

    private mutating func addCommand(_ range: Range<Int>) {
        if bytes[range].contains(where: { !$0.isSpace }) { commands.append(range) }
    }

    private func skipSpace(from index: Int, to end: Int) -> Int { bytes[index..<end].firstIndex { !$0.isSpace } ?? end }

    /// - Returns: the word that starts here, up to the next blank, and where the one after it starts. No name we look for is
    ///   longer than 24 bytes, and the search ends there.
    private func word(at index: Int, to end: Int) -> (text: String, next: Int) {
        let limit = min(index + 25, end)
        let last = bytes[index..<limit].firstIndex(where: \.isSpace) ?? limit
        return (last - index > 24 ? "" : String(decoding: bytes[index..<last], as: UTF8.self), skipSpace(from: last, to: end))
    }

    // MARK: Lines

    private mutating func read(_ line: Range<Int>) {
        let first = skipSpace(from: line.lowerBound, to: line.upperBound)
        guard first < line.upperBound else { return }
        if bytes[first] == "." { readDot(first + 1..<line.upperBound) }
        // "!! command" and ":!! command" in sqlcmd
        if let signs = bytes[line].firstRange(of: Array("!!".utf8)) { addCommand(signs.upperBound..<line.upperBound) }
        readStatements(first..<line.upperBound)
        readBackslashes(first..<line.upperBound)
    }

    /// sqlite3's own commands. The start of a name is enough, and it can stand in quotes.
    private mutating func readDot(_ line: Range<Int>) {
        var start = skipSpace(from: line.lowerBound, to: line.upperBound)
        guard start < line.upperBound else { return }
        let hasEscapes = bytes[line].firstIndex(of: UInt8(ascii: "\"")).map { bytes[$0..<line.upperBound].contains(UInt8(ascii: "\\")) } ?? false
        var name: String, rest: Int
        if bytes[start].isQuote, let end = bytes[(start + 1)..<line.upperBound].firstIndex(of: bytes[start]) {
            start += 1
            name = end - start > 24 ? "" : String(decoding: bytes[start..<end], as: UTF8.self)
            rest = end + 1
            if hasEscapes, name.contains("\\") { startsUnknown = true }
        } else {
            (name, rest) = word(at: start, to: line.upperBound)
        }
        guard !name.isEmpty else { return }
        if "shell".hasPrefix(name) || "system".hasPrefix(name) { addCommand(rest..<line.upperBound) }
        readPipes(rest..<line.upperBound)
        let starters = ["shell", "system", "output", "once", "excel", "read", "import", "open"]
        if hasEscapes, starters.contains(where: { $0.hasPrefix(name) }) { startsUnknown = true }
        let writers = ["output", "once", "excel", "log", "trace", "save", "backup", "clone", "cd"]
        if writers.contains(where: { $0.hasPrefix(name) }) { writesFiles = true }
    }

    /// "system command" and the like in mysql, at the start of a statement. The option can be a part of the word: "-esystem".
    private mutating func readStatements(_ line: Range<Int>) {
        var index = line.lowerBound
        while index < line.upperBound {
            let start = skipSpace(from: index, to: line.upperBound)
            guard start < line.upperBound else { return }
            let (word, next) = word(at: start, to: line.upperBound), name = word.lowercased()
            if name.hasSuffix("system") || name.hasSuffix("pager") { return addCommand(next..<line.upperBound) }
            if name.hasSuffix("tee") { writesFiles = true }
            guard let end = bytes[start..<line.upperBound].firstIndex(of: UInt8(ascii: ";")) else { return }
            index = end + 1
        }
    }

    /// "\! command", "\g |command", "\o file" and "\echo `command`", anywhere in a line. Whether it stands in quotes is not
    /// looked at.
    private mutating func readBackslashes(_ line: Range<Int>) {
        var index = line.lowerBound
        /// Where what is given to the first of them starts.
        var given: Int?
        while let sign = bytes[index..<line.upperBound].firstIndex(of: UInt8(ascii: "\\")), sign + 1 < line.upperBound {
            index = sign + 1
            switch bytes[index] {
            case "!":
                // All others on the line are in this one.
                addCommand(sign + 2..<line.upperBound)
                index = line.upperBound
            case "|": given = given ?? index
            case let letter where letter.isNamePart:
                // Its name ends at the next command as well: "\\gset\\echo".
                let end = bytes[index..<line.upperBound].firstIndex(of: UInt8(ascii: "\\")) ?? line.upperBound
                let (name, next) = word(at: index, to: end)
                given = given ?? next
                readArguments(next..<line.upperBound, of: name)
                switch name {
                case "P":
                    addCommand(next..<line.upperBound)
                    index = line.upperBound
                case "setenv":
                    // "\setenv PAGER command"
                    let (variable, value) = self.word(at: next, to: line.upperBound)
                    if variable == "SHELL" { startsUnknown = true }
                    if value < line.upperBound, addQuoted(from: value, to: line.upperBound) == nil { addCommand(value..<line.upperBound) }
                case "set": variables.set(self.word(at: next, to: line.upperBound).text)
                case "gset", "getenv", "prompt": variables.areSet = true
                case "o", "out", "g", "gx", "w", "write", "s", "copy", "lo_export", "T", "cd": writesFiles = true
                default: break
                }
            default: break
            }
        }
        guard let given else { return }
        readPipes(given..<line.upperBound)
        if !hasQuotedNames { readBackquotes(given..<line.upperBound) }
    }

    /// Whether psql takes what is given to a command as it stands: 'a\155' is "am", 'a'b is "ab", and :a is a variable.
    private mutating func readArguments(_ range: Range<Int>, of name: String) {
        let takesFile = ["o", "out", "g", "gx", "w", "write"].contains(name), isStarter = takesFile || name == "setenv"
        var index = range.lowerBound, isQuoted = false
        func startsVariable(at index: Int) -> Bool {
            guard bytes[index] == ":", index + 1 < bytes.count else { return false }
            return bytes[index + 1].isQuote || bytes[index + 1] == "{" || bytes[index + 1].isVariablePart
        }
        while index < range.upperBound {
            let byte = bytes[index], before = bytes[index - 1]
            index += 1
            if isQuoted {
                if byte == "\\" {
                    if isStarter { startsUnknown = true }
                    return
                }
                guard byte == "'" else { continue }
                isQuoted = false
                if isStarter, index < range.upperBound, !bytes[index].isSpace, !";)".utf8.contains(bytes[index]) { startsUnknown = true }
                continue
            }
            switch byte {
            // The next command, or the rest of the line as it stands.
            case "\\": return
            case "|" where takesFile && before.isSpace: return
            case "'":
                isQuoted = true
                if isStarter, !before.isSpace, !"=(".utf8.contains(before) { startsUnknown = true }
            case "`":
                let end = bytes[index...].firstIndex(of: UInt8(ascii: "`")) ?? bytes.count
                if !hasQuotedNames, isStarter || (index..<end).contains(where: startsVariable) { startsUnknown = true }
                index = end + 1
            case ":" where isStarter && startsVariable(at: index - 1): startsUnknown = true
            default: break
            }
            if startsUnknown { return }
        }
    }

    private mutating func readPipes(_ range: Range<Int>) {
        var index = range.lowerBound
        while let pipe = bytes[index..<range.upperBound].firstIndex(of: UInt8(ascii: "|")) {
            index = pipe + 1
            // Two of them join texts.
            if index < range.upperBound, bytes[index] == "|" {
                index += 1
                continue
            }
            let before = bytes[pipe - 1]
            if before.isQuote {
                index = addText(from: index, to: range.upperBound, quote: before)
            } else if before.isSpace || before == "\\" {
                return addCommand(index..<range.upperBound)
            }
        }
    }

    /// They can go on in the next lines.
    private mutating func readBackquotes(_ range: Range<Int>) {
        var index = range.lowerBound
        while index < range.upperBound, let start = bytes[index..<range.upperBound].firstIndex(of: UInt8(ascii: "`")) {
            let end = bytes[(start + 1)...].firstIndex(of: UInt8(ascii: "`")) ?? bytes.count
            addCommand(start + 1..<end)
            index = end + 1
        }
    }

    // MARK: Words of the statements

    private mutating func readWords() {
        var index = 0, isEditing = false
        while let start = bytes[index...].firstIndex(where: \.isNamePart) {
            index = bytes[start...].firstIndex { !$0.isNamePart } ?? bytes.count
            guard index - start < 10 else { continue }
            switch String(decoding: bytes[start..<index], as: UTF8.self).lowercased() {
            case "copy", "outfile", "dumpfile", "writefile", "lo_export", "vacuum", "attach", "export": writesFiles = true
            case "program": index = readProgram(at: index)
            case "execute", "gexec", "function", "procedure": variables.areRun = true
            case "do":
                // Not "on conflict do nothing"
                let next = skipComments(from: index)
                if bytes[next...].first == ":" || word(at: next, to: bytes.count).text.lowercased() == "language" { variables.areRun = true }
            case "edit":
                // "edit(value, 'command')" in sqlite3. The command can be put together in any way.
                var open = index
                if open < bytes.count, bytes[open].isQuote || "`]".utf8.contains(bytes[open]) { open += 1 }
                open = skipComments(from: open)
                guard !isEditing, open < bytes.count, bytes[open] == "(" else { continue }
                (isEditing, startsUnknown) = (true, true)
                // Every text after it could be the one.
                while let quote = bytes[open...].firstIndex(where: \.isQuote) { open = addQuoted(from: quote, to: bytes.count) ?? bytes.count }
            default: break
            }
        }
    }

    /// "copy a to program 'command'"
    /// - Returns: where to go on.
    private mutating func readProgram(at index: Int) -> Int {
        var start = skipComments(from: index)
        // Where a comment ends is not the same everywhere.
        let isComment = start != skipSpace(from: index, to: bytes.count)
        guard start < bytes.count else {
            if isComment { startsUnknown = true }
            return start
        }
        if isComment, "EeUu".utf8.contains(bytes[start]) || !bytes[start].isNamePart && !";),".utf8.contains(bytes[start]) { startsUnknown = true }
        // ":'a'", a variable
        if bytes[start] == ":", start + 1 < bytes.count, bytes[start + 1].isQuote || bytes[start + 1].isNamePart { startsUnknown = true }
        if ShellWord.Unknown.contains(bytes[start]) { startsUnknown = true }
        let isEscaped = bytes[start] == "E" || bytes[start] == "e"
        if isEscaped { start += 1 }
        if bytes[start...].starts(with: "U&'".utf8) || bytes[start...].starts(with: "u&'".utf8) {
            startsUnknown = true
            start += 2
        }
        guard start < bytes.count, let end = addQuoted(from: start, to: bytes.count) else { return index }
        if isEscaped, bytes[start..<end].contains(UInt8(ascii: "\\")) { startsUnknown = true }
        // 'a' and 'b' in the next line are 'ab'.
        let next = skipComments(from: end)
        if next < bytes.count, bytes[next] == "'" { startsUnknown = true }
        return end
    }

    private mutating func readVariables() {
        var index = 0
        while let colon = bytes[index...].firstIndex(of: UInt8(ascii: ":")), colon + 1 < bytes.count {
            index = colon + 1
            if bytes[index] == ":" {
                // "a::text" is a type, but "\::a" is a colon and a variable.
                if colon > 0, bytes[colon - 1] == "\\" { variables.areUsed = true }
                index += 1
                continue
            }
            if bytes[index].isQuote {
                variables.areUsedInQuotes = true
                // It can be the name of a function that writes a file.
                if let end = bytes[(index + 1)...].prefix(65).firstIndex(of: bytes[index]), bytes[skipSpace(from: end + 1, to: bytes.count)...].first == "(" {
                    writesFiles = true
                }
                continue
            }
            let end = bytes[index...].firstIndex { !$0.isVariablePart } ?? bytes.count
            guard end > index else { continue }
            variables.areUsed = true
            // psql fills those in capitals. These are always numbers, true or false.
            let name = end - index > 24 ? "" : String(decoding: bytes[index..<end], as: UTF8.self)
            let numbers = ["ROW_COUNT", "ERROR", "SHELL_ERROR", "SHELL_EXIT_CODE", "VERSION_NUM", "SERVER_VERSION_NUM", "LASTOID"]
            let isOwn = bytes[index].isCapital && bytes[index..<end].allSatisfy { $0.isCapital || $0.isDigit || $0 == "_" }
            if isOwn, !numbers.contains(name) { variables.areSet = true }
            index = end
        }
    }

    private func skipComments(from index: Int) -> Int {
        var index = index
        while true {
            index = skipSpace(from: index, to: bytes.count)
            if bytes[index...].starts(with: "--".utf8) {
                index = bytes[index...].firstIndex(of: 10) ?? bytes.count
            } else if bytes[index...].starts(with: "/*".utf8) {
                index = bytes[(index + 2)...].firstRange(of: Array("*/".utf8))?.upperBound ?? bytes.count
            } else {
                return index
            }
        }
    }

    // MARK: Quotes

    /// Takes the text in quotes that starts here as a command: 'a', $$a$$, $b$a$b$, or ''a'' in another text.
    /// - Returns: the end of it, or `nil` if there is none.
    private mutating func addQuoted(from start: Int, to end: Int) -> Int? {
        if bytes[start] == "$" {
            guard let sign = bytes[(start + 1)..<end].firstIndex(where: { !$0.isNamePart }), bytes[sign] == "$" else { return nil }
            let close = bytes[(sign + 1)..<end].firstRange(of: Array(bytes[start...sign])) ?? end..<end
            addCommand(sign + 1..<close.lowerBound)
            return close.upperBound
        }
        guard bytes[start].isQuote else { return nil }
        let count = bytes[start..<end].prefix { $0 == bytes[start] }.count
        // An odd number is one quote and some that belong to the text.
        guard count.isMultiple(of: 2) else { return addText(from: start + 1, to: end, quote: bytes[start]) }
        let text = start + count
        let close = bytes[text..<end].firstRange(of: Array(repeating: bytes[start], count: count)) ?? end..<end
        addCommand(text..<close.lowerBound)
        return close.upperBound
    }

    /// Where a text ends depends on whether "\" protects a quote in it, so both can be the command.
    /// - Returns: where the longer one ends.
    private mutating func addText(from start: Int, to end: Int, quote: UInt8) -> Int {
        func close(isProtecting: Bool) -> Int {
            var index = start
            while index < end {
                if isProtecting, bytes[index] == "\\" {
                    index += 2
                } else if bytes[index] != quote {
                    index += 1
                } else if index + 1 < end, bytes[index + 1] == quote {
                    index += 2
                } else {
                    return index
                }
            }
            return end
        }
        let first = close(isProtecting: false), second = close(isProtecting: true)
        addCommand(start..<first)
        if second != first { addCommand(start..<second) }
        return min(max(first, second) + 1, end)
    }
}

private extension UInt8 {
    var isSpace: Bool { self == 32 || self >= 9 && self <= 13 }
    /// Of a name in psql, which can have letters of any language.
    var isVariablePart: Bool { isNamePart || self >= 0x80 }
    var isCapital: Bool { self >= 65 && self <= 90 }
    var isQuote: Bool { self == "'" || self == "\"" }
}
