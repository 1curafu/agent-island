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
            if file.action == .update, let target = lines.first?.rest(after: "*** Move to: ") {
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

    private static func start(of line: String) -> File? {
        for action in [Action.update, .add, .delete] {
            if let path = line.rest(after: "*** \(action.rawValue) File: "), !path.isEmpty { return File(action: action, path: path) }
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
    func rest(after start: String) -> String? { hasPrefix(start) ? String(dropFirst(start.count)) : nil }
}
