import Foundation

/// One line of a change as the panel shows it.
public struct DiffLine: Sendable, Equatable {
    public enum Kind: Sendable {
        case same, removed, added
        /// Not a line of a file: says something about those around it.
        case remark
        /// Names the file the next lines belong to.
        case file
    }

    public let kind: Kind
    /// Where it is in the file now, or for an added line, where it will be.
    public let number: Int?
    /// Safe to display: hidden characters are spelled out.
    public let text: String
}

public enum Diff {
    /// Comparing takes time and memory for every pair of lines. Beyond this nobody would find the difference on a panel anyway.
    private static let maxCompared = 2000
    /// Unchanged lines shown before and after a change.
    private static let context = 3

    /// - Parameter line: where the old text starts in the file, if that is known
    public static func lines(old: String, new: String, from line: Int?) -> [DiffLine] {
        let (before, after) = (Lines(old), Lines(new))
        func number(_ index: Int) -> Int? { line.map { $0 + index } }
        var rows = steps(from: before.lines, to: after.lines).map { step in
            switch step {
            case .same(let index): DiffLine(kind: .same, number: number(index), text: before.lines[index])
            case .removed(let index): DiffLine(kind: .removed, number: number(index), text: before.lines[index])
            case .added(let index): DiffLine(kind: .added, number: number(index), text: after.lines[index])
            }
        }
        if let had = before.endsWithBreak, let has = after.endsWithBreak, had != has {
            rows.append(DiffLine(kind: had ? .removed : .added, number: nil, text: "⟨line break⟩"))
        }
        return shown(folded(rows))
    }

    /// - Parameter facts: what the bridge has found, in the order of `FileFacts.gather(for:)`
    /// - Returns: `nil` when the patch cannot be read.
    public static func lines(patch: String, facts: [FileFacts]) -> [DiffLine]? {
        guard let patch = Patch(patch) else { return nil }
        var facts = facts[...]
        // By place, and only if it is about the same file.
        func nextLines(_ path: String) -> [Int?] { facts.popFirst().flatMap { $0.path == path ? $0.lines : nil } ?? [] }
        var rows: [DiffLine] = []
        func remark(_ text: String) { rows.append(DiffLine(kind: .remark, number: nil, text: text)) }
        for file in patch.files {
            rows.append(DiffLine(kind: .file, number: nil, text: "\(file.action.rawValue) \(file.path.visibleLine)"))
            if let target = file.target { rows.append(DiffLine(kind: .file, number: nil, text: "Move to \(target.visibleLine)")) }
            let starts = nextLines(file.path)
            if let target = file.target { _ = nextLines(target) }
            // How much longer the hunks before this one make the file.
            var growth = 0
            for (index, hunk) in file.hunks.enumerated() {
                var place = file.action == .add ? 1 : starts.indices.contains(index) ? starts[index] : nil
                // The panel has a sign of its own for a gap.
                if let header = hunk.header { remark(String(header.dropFirst(3))) }
                var added = 0
                for line in hunk.lines {
                    if line.kind == .added {
                        rows.append(DiffLine(kind: .added, number: place.map { $0 + growth + added }, text: line.text))
                        added += 1
                    } else {
                        rows.append(DiffLine(kind: line.kind, number: place, text: line.text))
                        if line.kind == .removed { added -= 1 }
                        place = place.map { $0 + 1 }
                    }
                }
                if hunk.isAtEnd { remark("End of the file") }
                growth += hunk.growth
            }
        }
        return shown(rows)
    }

    // MARK: Comparing

    private struct Lines {
        var lines: [String]
        /// `nil` for no text at all.
        let endsWithBreak: Bool?

        init(_ text: String) {
            // By scalar: Swift counts "\r\n" as one character that is not equal to "\n".
            lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
            endsWithBreak = text.isEmpty ? nil : lines.last == ""
            if lines.last == "" { lines.removeLast() }
        }
    }

    /// The numbers are places in the old text, for added lines in the new one.
    private enum Step { case same(Int), removed(Int), added(Int) }

    private static func steps(from old: [String], to new: [String]) -> [Step] {
        guard old.count + new.count <= maxCompared else { return old.indices.map(Step.removed) + new.indices.map(Step.added) }
        // By byte: "é" can be written in two ways that are equal to Swift.
        var names: [[UInt8]: Int] = [:]
        func name(_ line: String) -> Int {
            let bytes = Array(line.utf8)
            if let known = names[bytes] { return known }
            names[bytes] = names.count
            return names.count - 1
        }
        let (old, new) = (old.map(name), new.map(name))

        // For every two places, how many lines the rests of both texts have in common at most.
        let width = new.count + 1
        var common = [UInt16](repeating: 0, count: (old.count + 1) * width)
        for row in stride(from: old.count - 1, through: 0, by: -1) {
            for column in stride(from: new.count - 1, through: 0, by: -1) {
                let place = row * width + column
                common[place] = old[row] == new[column] ? common[place + width + 1] + 1 : max(common[place + width], common[place + 1])
            }
        }

        var steps: [Step] = []
        var added: [Step] = []
        var (row, column) = (0, 0)
        while row < old.count || column < new.count {
            let place = row * width + column
            if row < old.count, column < new.count, old[row] == new[column] {
                steps += added + [.same(row)]
                added = []
                row += 1
                column += 1
            } else if column == new.count || row < old.count && common[place + width] >= common[place + 1] {
                steps.append(.removed(row))
                row += 1
            } else {
                // Held back until everything that goes is there.
                added.append(.added(column))
                column += 1
            }
        }
        return steps + added
    }

    // MARK: Making it readable

    private static func folded(_ rows: [DiffLine]) -> [DiffLine] {
        var result: [DiffLine] = []
        var far: [DiffLine] = []
        func fold() {
            // One line takes no more room than a remark about it.
            result += far.count > 1 ? [DiffLine(kind: .remark, number: nil, text: "\(far.count) unchanged lines")] : far
            far = []
        }
        for (index, row) in rows.enumerated() {
            let around = rows[max(0, index - context)...min(rows.count - 1, index + context)]
            if around.contains(where: { $0.kind != .same }) {
                fold()
                result.append(row)
            } else {
                far.append(row)
            }
        }
        fold()
        return result
    }

    private static func shown(_ rows: [DiffLine]) -> [DiffLine] {
        var result: [DiffLine] = []
        var rest = withoutGaps(rows)[...]
        while let first = rest.first {
            let change = rest.prefix { $0.kind == .removed || $0.kind == .added }
            guard !change.isEmpty else {
                result.append(first.withText(first.text.visibleCodeLine))
                rest.removeFirst()
                continue
            }
            func texts(_ kind: DiffLine.Kind) -> Set<String> { Set(change.lazy.filter { $0.kind == kind }.map(\.text.withoutBlanks)) }
            // Lines like these would look the same.
            let twins = texts(.removed).intersection(texts(.added))
            result += change.map { line in
                let text = line.text.visibleCodeLine
                return line.withText(twins.contains(line.text.withoutBlanks) ? text.withVisibleBlanks : text)
            }
            rest = rest[change.endIndex...]
        }
        return result
    }

    /// Many blank lines would push the rest out of sight.
    private static func withoutGaps(_ rows: [DiffLine]) -> [DiffLine] {
        var result: [DiffLine] = []
        var rest = rows[...]
        while let first = rest.first {
            let gap = rest.prefix { $0.kind == first.kind && $0.text.unicodeScalars.allSatisfy(\.properties.isWhitespace) }
            result += gap.count > 5 ? [first.withText("⟨\(gap.count) blank lines⟩")] : gap.isEmpty ? [first] : Array(gap)
            rest = rest.dropFirst(max(1, gap.count))
        }
        return result
    }
}

private extension DiffLine {
    func withText(_ text: String) -> DiffLine { DiffLine(kind: kind, number: number, text: text) }
}

private extension String {
    var withoutBlanks: String { String(String.UnicodeScalarView(unicodeScalars.filter { !$0.properties.isWhitespace })) }

    var withVisibleBlanks: String {
        let end = unicodeScalars.reversed().prefix { $0 == " " }.count
        let text = String(unicodeScalars.dropLast(end)).replacing("\t", with: "⟨tab⟩")
        return end == 0 ? text : text + "⟨\(end) \(end == 1 ? "blank" : "blanks")⟩"
    }
}
