import Foundation

/// A patch in the format of Codex.
struct Patch {
    enum Action: String { case update = "Update", add = "Add", delete = "Delete" }

    struct Hunk {
        /// The line with "@@". Only the first one of a file may be without.
        let header: String?
        var lines: [(kind: DiffLine.Kind, text: String)] = []
        var isAtEnd = false

        /// What has to be in the file for this to fit.
        var old: [String] { lines.filter { $0.kind != .added }.map(\.text) }
        var growth: Int { lines.count { $0.kind == .added } - lines.count { $0.kind == .removed } }
    }

    struct File {
        let action: Action
        let path: String
        var target: String?
        var hunks: [Hunk] = []
    }

    private(set) var files: [File] = []

    /// - Returns: `nil` when a single line is not understood. Codex forgives more, but then the text itself is shown.
    init?(_ text: String) {
        // By scalar: Swift counts "\r\n" as one character that is not equal to "\n".
        var lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }[...]
        if lines.last == "" { lines.removeLast() }
        guard lines.popFirst() == "*** Begin Patch", lines.popLast() == "*** End Patch" else { return nil }

        while let line = lines.popFirst() {
            guard var file = Self.start(of: line) else { return nil }
            if file.action == .update, let target = lines.first?.rest(after: "*** Move to: "), !target.isEmpty, target == target.trimmed {
                file.target = target
                lines.removeFirst()
            }
            while let line = lines.first, line == "*** End of File" || !line.hasPrefix("*** ") {
                guard file.take(line) else { return nil }
                lines.removeFirst()
            }
            files.append(file)
        }
        if files.isEmpty { return nil }
    }

    /// Every file that could be meant, also in a patch that is not understood. What Codex cuts off a name is not known,
    /// so there may be several ways to read one.
    static func possibleFiles(in text: String, after marks: [String] = ["Update File:", "Add File:", "Delete File:", "Move to:"]) -> [String] {
        var files: [String] = []
        // By scalar again: an accent at the start of a name would swallow the space before it.
        for line in text.unicodeScalars.split(separator: "\n") {
            let line = line.drop { $0.properties.isWhitespace }
            for mark in marks.map({ "*** " + $0 }) where line.starts(with: mark.unicodeScalars) {
                let rest = line.dropFirst(mark.unicodeScalars.count)
                let name = String(rest.first == " " ? rest.dropFirst() : rest)
                for name in [name.trimmed, name] where !name.isEmpty && !files.suffix(1).contains(name) { files.append(name) }
            }
        }
        return files
    }

    /// Files that are gone afterwards, not those the same patch writes anew.
    static func deletedFiles(in text: String) -> [String] {
        var names: [String] = [], gone: Set<String> = []
        for line in text.unicodeScalars.split(separator: "\n").map(String.init) {
            let deleted = possibleFiles(in: line, after: ["Delete File:"])
            names += deleted
            gone.formUnion(deleted)
            // Codex may read a line that starts otherwise as something else.
            if line.hasPrefix("*** ") { gone.subtract(possibleFiles(in: line, after: ["Add File:", "Move to:"])) }
        }
        return names.filter(gone.contains)
    }

    /// The new lines of all files, without their "+".
    static func addedText(in text: String) -> String {
        text.unicodeScalars.split(separator: "\n").filter { $0.first == "+" }.map { String($0.dropFirst()) }.joined(separator: "\n")
    }

    private static func start(of line: String) -> File? {
        for action in [Action.update, .add, .delete] {
            // Codex may trim it, so what the name is would be a guess.
            if let path = line.rest(after: "*** \(action.rawValue) File: "), !path.isEmpty, path == path.trimmed { return File(action: action, path: path) }
        }
        return nil
    }
}

private extension Patch.File {
    mutating func take(_ line: String) -> Bool {
        let kind: DiffLine.Kind
        switch line.unicodeScalars.first {
        case "+": kind = .added
        case "-" where action == .update: kind = .removed
        // An empty line has lost its space.
        case " " where action == .update, nil where action == .update: kind = .same
        case "@" where action == .update && (line == "@@" || line.hasPrefix("@@ ")):
            hunks.append(Patch.Hunk(header: line))
            return true
        case "*" where action == .update && hunks.last?.isAtEnd == false:
            guard line == "*** End of File" else { return false }
            hunks[hunks.count - 1].isAtEnd = true
            return true
        default: return false
        }
        guard action != .delete, hunks.last?.isAtEnd != true else { return false }
        if hunks.isEmpty { hunks.append(Patch.Hunk(header: nil)) }
        hunks[hunks.count - 1].lines.append((kind, String(line.unicodeScalars.dropFirst())))
        return true
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func rest(after start: String) -> String? { hasPrefix(start) ? String(dropFirst(start.count)) : nil }
}
