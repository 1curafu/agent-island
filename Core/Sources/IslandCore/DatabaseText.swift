import Foundation

/// What the client of a database does with a text besides sending it: it starts programs and writes files.
///
/// Tried with psql 18 and sqlite3 3.54; mysql, snowsql, sqlcmd and cockroach by their documentation.
struct DatabaseText {
    /// Where the texts for a shell are.
    private(set) var commands: [Range<Int>] = []
    private(set) var writesFiles = false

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
    }

    private mutating func addCommand(_ range: Range<Int>) {
        if bytes[range].contains(where: { !$0.isBlank }) { commands.append(range) }
    }

    /// - Returns: the word that starts here, up to the next blank, and where the one after it starts. No name we look for is
    ///   longer than 24 bytes, and the search ends there.
    private func word(at index: Int, in line: Range<Int>) -> (text: String, next: Int) {
        let limit = min(index + 25, line.upperBound)
        let end = bytes[index..<limit].firstIndex(where: \.isBlank) ?? limit
        let next = bytes[end..<line.upperBound].firstIndex { !$0.isBlank } ?? line.upperBound
        return (end - index > 24 ? "" : String(decoding: bytes[index..<end], as: UTF8.self), next)
    }

    // MARK: Lines

    private mutating func read(_ line: Range<Int>) {
        guard let first = bytes[line].firstIndex(where: { !$0.isBlank }) else { return }
        let (name, next) = word(at: first, in: line)
        switch bytes[first] {
        case ".": return readDot(String(name.dropFirst()), next..<line.upperBound)
        case "!" where name.lowercased() == "!system": return addCommand(next..<line.upperBound)
        case "!" where name.hasPrefix("!!"): return addCommand(first + 2..<line.upperBound)
        case ":" where name.hasPrefix(":!!"): return addCommand(first + 3..<line.upperBound)
        default: break
        }
        readStatements(first..<line.upperBound)
        readBackslashes(first..<line.upperBound)
    }

    /// sqlite3's own commands. The start of a name is enough.
    private mutating func readDot(_ name: String, _ rest: Range<Int>) {
        if name.count > 1, "shell".hasPrefix(name) || "system".hasPrefix(name) { return addCommand(rest) }
        if let pipe = bytes[rest].firstIndex(of: UInt8(ascii: "|")) { addCommand(pipe + 1..<rest.upperBound) }
        let writers = ["output", "once", "excel", "log", "trace", "save", "backup", "clone"]
        if !name.isEmpty, name != "s", writers.contains(where: { $0.hasPrefix(name) }) { writesFiles = true }
    }

    /// "system command" and the like in mysql, at the start of a statement.
    private mutating func readStatements(_ line: Range<Int>) {
        var index = line.lowerBound
        while let start = bytes[index..<line.upperBound].firstIndex(where: { !$0.isBlank }) {
            let (name, next) = word(at: start, in: line)
            switch name.lowercased() {
            case "system", "pager": return addCommand(next..<line.upperBound)
            case "tee": writesFiles = true
            default: break
            }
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
            index = sign + 2
            switch bytes[sign + 1] {
            case "!":
                // All others on the line are in this one.
                addCommand(sign + 2..<line.upperBound)
                index = line.upperBound
            case "|": given = given ?? sign + 1
            case let letter where letter.isNamePart:
                let (name, next) = word(at: sign + 1, in: line)
                given = given ?? next
                if name == "P" {
                    addCommand(next..<line.upperBound)
                    index = line.upperBound
                } else if ["o", "out", "g", "gx", "w", "write", "s", "copy", "lo_export", "T"].contains(name) {
                    writesFiles = true
                }
            default: break
            }
        }
        guard let given else { return }
        readPipes(given..<line.upperBound)
        if !hasQuotedNames { readBackquotes(given..<line.upperBound) }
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
            if before == "'" || before == "\"" {
                let end = bytes[index..<range.upperBound].firstIndex(of: before) ?? range.upperBound
                addCommand(index..<end)
                index = end
            } else if before.isBlank || before == "\\" {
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
        var index = 0
        while let start = bytes[index...].firstIndex(where: \.isNamePart) {
            index = bytes[start...].firstIndex { !$0.isNamePart } ?? bytes.count
            guard index - start < 10 else { continue }
            switch String(decoding: bytes[start..<index], as: UTF8.self).lowercased() {
            case "copy", "outfile", "dumpfile", "writefile", "lo_export": writesFiles = true
            case "program":
                // "copy a to program 'command'"
                if let text = quoted(at: index) {
                    addCommand(text)
                    index = text.upperBound
                }
            case "edit":
                // "edit(value, 'command')" in sqlite3
                guard let open = bytes[index...].firstIndex(where: { !$0.isBlank }), bytes[open] == "(" else { continue }
                index = open + 1
                while index < bytes.count, bytes[index] != ")" {
                    if !bytes[index].isBlank, let text = quoted(at: index) {
                        addCommand(text)
                        index = text.upperBound
                    }
                    index = min(index + 1, bytes.count)
                }
            default: break
            }
        }
    }

    /// The text in quotes that comes next: 'a', E'a' or $$a$$.
    private func quoted(at index: Int) -> Range<Int>? {
        guard var start = bytes[index...].firstIndex(where: { !$0.isBlank }) else { return nil }
        if bytes[start] == "E" || bytes[start] == "e" { start += 1 }
        guard start < bytes.count else { return nil }
        if bytes[start] == "$" {
            guard let open = bytes[(start + 1)...].firstIndex(of: UInt8(ascii: "$")), bytes[start + 1..<open].allSatisfy(\.isNamePart) else { return nil }
            return open + 1..<(bytes[(open + 1)...].firstIndex(of: UInt8(ascii: "$")) ?? bytes.count)
        }
        guard bytes[start] == "'" || bytes[start] == "\"" else { return nil }
        var end = start + 1
        while end < bytes.count, bytes[end] != bytes[start] || end + 1 < bytes.count && bytes[end + 1] == bytes[start] {
            end += bytes[end] == bytes[start] ? 2 : 1
        }
        return start + 1..<min(end, bytes.count)
    }
}
