import Foundation
import IslandCore
import Testing

/// "- old", "+ new", "  same", "… remark" and "= file", one per line.
func text(of lines: [DiffLine]) -> String {
    lines.map { line in
        switch line.kind {
        case .same: "  \(line.text)"
        case .removed: "- \(line.text)"
        case .added: "+ \(line.text)"
        case .remark: "… \(line.text)"
        case .file: "= \(line.text)"
        }
    }.joined(separator: "\n")
}

struct DiffTests {
    private func numbers(_ lines: [DiffLine]) -> [Int?] { lines.map(\.number) }

    // MARK: Old and new text

    @Test func `what goes comes before what comes`() {
        let lines = Diff.lines(old: "let a = 1\nlet b = 2\nlet c = 3", new: "let a = 1\nlet b = 4\nlet d = 5\nlet c = 3", from: 41)
        #expect(text(of: lines) == "  let a = 1\n- let b = 2\n+ let b = 4\n+ let d = 5\n  let c = 3")
        #expect(numbers(lines) == [41, 42, 42, 43, 43], "what is there keeps the number it has now")
        #expect(numbers(Diff.lines(old: "a", new: "b", from: nil)) == [nil, nil])
    }

    @Test func `nothing on one side`() {
        #expect(text(of: Diff.lines(old: "a\nb", new: "", from: 1)) == "- a\n- b")
        #expect(text(of: Diff.lines(old: "", new: "a\nb", from: 1)) == "+ a\n+ b")
        #expect(numbers(Diff.lines(old: "", new: "a\nb", from: 1)) == [1, 2])
        #expect(Diff.lines(old: "", new: "", from: 1).isEmpty)
    }

    /// With what is folded put back, the lines are both texts, whole and in order.
    @Test func `nothing gets lost`() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let words = ["a", "b", "c", "d }", "  e"]
            func text() -> [String] { (0..<Int.random(in: 1...60, using: &random)).map { _ in words.randomElement(using: &random)! } + ["end"] }
            let old = text()
            var new = old
            for _ in 0..<Int.random(in: 0...6, using: &random) {
                let place = Int.random(in: 0..<max(1, new.count - 1), using: &random)
                if Bool.random(using: &random) { new.insert("new", at: place) } else if new.count > 1 { new.remove(at: place) }
            }
            if Int.random(in: 0..<5, using: &random) == 0 { new = text() }
            let lines = Diff.lines(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"), from: 1)

            var (before, after) = ([String](), [String]())
            for line in lines {
                switch line.kind {
                case .same: before.append(line.text); after.append(line.text)
                case .removed: before.append(line.text)
                case .added: after.append(line.text)
                case .remark:
                    let count = try #require(Int(line.text.prefix { $0.isNumber }))
                    #expect(count > 1)
                    let folded = old[before.count..<(before.count + count)]
                    before += folded
                    after += folded
                case .file: Issue.record("no file here")
                }
                if line.kind == .same || line.kind == .removed { #expect(line.number == before.count) }
                if line.kind == .added { #expect(line.number == after.count) }
            }
            #expect(before == old)
            #expect(after == new)
        }
    }

    @Test func `only three lines around a change are shown`() {
        let old = (1...30).map(String.init)
        var new = old
        new[14] = "x"
        let lines = Diff.lines(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"), from: 100)
        #expect(text(of: lines) == "… 11 unchanged lines\n  12\n  13\n  14\n- 15\n+ x\n  16\n  17\n  18\n… 12 unchanged lines")
        #expect(numbers(lines) == [nil, 111, 112, 113, 114, 114, 115, 116, 117, nil])
        // One line takes no more room than a remark about it.
        let near = Diff.lines(old: "a\nb\nc\nd\ne", new: "a\nb\nc\nd\nx", from: nil)
        #expect(text(of: near) == "  a\n  b\n  c\n  d\n- e\n+ x")
    }

    @Test func `texts that are the same to Swift are not the same`() {
        #expect(text(of: Diff.lines(old: "caf\u{E9}", new: "cafe\u{301}", from: nil)) == "- caf\u{E9}\n+ cafe\u{301}")
    }

    @Test func `lines that differ only in blanks say so`() {
        #expect(text(of: Diff.lines(old: "a  ", new: "a", from: nil)) == "- a⟨2 blanks⟩\n+ a")
        #expect(text(of: Diff.lines(old: "a", new: "a\t", from: nil)) == "- a\n+ a⟨tab⟩")
        #expect(text(of: Diff.lines(old: "\ta", new: "    a", from: nil)) == "- ⟨tab⟩a\n+     a")
        #expect(text(of: Diff.lines(old: "a\r\nb\r", new: "a\nb", from: nil)) == "- a⟨U+000D⟩\n- b⟨U+000D⟩\n+ a\n+ b")
        #expect(text(of: Diff.lines(old: "", new: "a  ", from: nil)) == "+ a  ", "nothing to compare it with")
    }

    @Test func `a line break at the end that only one has shows`() {
        #expect(text(of: Diff.lines(old: "a\n", new: "a", from: 5)) == "  a\n- ⟨line break⟩")
        #expect(text(of: Diff.lines(old: "a", new: "a\n", from: 5)) == "  a\n+ ⟨line break⟩")
        #expect(text(of: Diff.lines(old: "a\n", new: "b\n", from: 5)) == "- a\n+ b")
        #expect(text(of: Diff.lines(old: "a\n\n", new: "a\n", from: 5)) == "  a\n- ")
        #expect(text(of: Diff.lines(old: "a\n", new: "", from: 5)) == "- a")
    }

    @Test func `hidden characters are spelled out, and gaps do not push anything out of sight`() {
        #expect(text(of: Diff.lines(old: "a\u{202E}b", new: "a\u{200B}b", from: nil)) == "- a⟨U+202E⟩b\n+ a⟨U+200B⟩b")
        #expect(text(of: Diff.lines(old: "", new: "a" + String(repeating: " ", count: 100) + "b", from: nil)) == "+ a⟨100 blank characters⟩b")
        let gap = Diff.lines(old: "", new: "a" + String(repeating: "\n", count: 500) + "b", from: 1)
        #expect(text(of: gap) == "+ a\n+ ⟨499 blank lines⟩\n+ b")
        #expect(numbers(gap) == [1, 2, 501])
        #expect(text(of: Diff.lines(old: "", new: "a\n\n\nb", from: 1)) == "+ a\n+ \n+ \n+ b")
    }

    @Test(.timeLimit(.minutes(1))) func `very long texts are not compared line by line`() {
        let old = (0..<1500).map { "\($0)" }, new = old.map { $0 == "700" ? "x" : $0 }
        let lines = Diff.lines(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"), from: 1)
        #expect(lines.prefix(1500).allSatisfy { $0.kind == .removed } && lines.suffix(1500).allSatisfy { $0.kind == .added })
        #expect(lines.count == 3000)
        // As slow as it gets below that.
        let start = ContinuousClock.now
        _ = Diff.lines(old: (0..<990).map { "a\($0)" }.joined(separator: "\n"), new: (0..<990).map { "b\($0)" }.joined(separator: "\n"), from: 1)
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    // MARK: A patch of Codex

    private let patch = """
    *** Begin Patch
    *** Update File: src/a.swift
    @@ func a() {
     one
    -two
    +2
    +two and a half
     three
    @@
    -nine
    *** Add File: b.txt
    +x
    +y
    *** Delete File: c.txt
    *** Update File: d.txt
    *** Move to: e.txt
    @@
    -last
    +LAST
    *** End of File
    *** End Patch
    """

    private let shownPatch = """
    = Update src/a.swift
    … func a() {
      one
    - two
    + 2
    + two and a half
      three
    … 
    - nine
    = Add b.txt
    + x
    + y
    = Delete c.txt
    = Update d.txt
    = Move to e.txt
    … 
    - last
    + LAST
    … End of the file
    """

    private func fact(_ path: String, _ lines: Int?...) -> FileFacts {
        FileFacts(path: path, realPath: nil, exists: true, lines: lines, matches: nil)
    }

    @Test func `a patch keeps every line`() throws {
        let lines = try #require(Diff.lines(patch: patch, facts: []))
        #expect(text(of: lines) == shownPatch)
        #expect(lines.allSatisfy { $0.number == nil || $0.kind == .added }, "a new file is counted from 1")
        #expect(text(of: try #require(Diff.lines(patch: patch + "\n", facts: []))) == shownPatch)
    }

    @Test func `a patch with what the bridge has found has numbers`() throws {
        let facts = [fact("src/a.swift", 10, 50), fact("b.txt"), fact("c.txt"), fact("d.txt", 7), fact("e.txt")]
        let lines = try #require(Diff.lines(patch: patch, facts: facts))
        #expect(numbers(lines) == [nil, nil, 10, 11, 11, 12, 12, nil, 50, nil, 1, 2, nil, nil, nil, nil, 7, 7, nil])
        // Facts about something else are no facts.
        let wrong = try #require(Diff.lines(patch: patch, facts: [fact("other", 10, 50)] + facts.dropFirst()))
        #expect(numbers(wrong).prefix(9).allSatisfy { $0 == nil })
        #expect(numbers(wrong)[16] == 7)
        let half = try #require(Diff.lines(patch: patch, facts: [fact("src/a.swift", nil, 50)]))
        #expect(numbers(half).prefix(9) == [nil, nil, nil, nil, nil, nil, nil, nil, 50])
    }

    @Test func `later changes are counted with the earlier ones made`() throws {
        let patch = "*** Begin Patch\n*** Update File: a\n@@\n+x\n+y\n b\n@@\n-c\n+d\n*** End Patch"
        let lines = try #require(Diff.lines(patch: patch, facts: [fact("a", 3, 20)]))
        #expect(numbers(lines) == [nil, nil, 3, 4, 3, nil, 20, 22])
    }

    @Test(arguments: [
        "", "*** Begin Patch", "x", "*** Begin Patch\n*** End Patch", "*** Begin Patch\nx\n*** End Patch",
        "*** Begin Patch\n*** Rename File: a\n*** End Patch", "*** Begin Patch\n*** Add File: a\nx\n*** End Patch",
        "*** Begin Patch\n*** Delete File: a\n-x\n*** End Patch", "*** Begin Patch\n*** Update File: a\n@@\n-x\n*** End Patch\nrm x",
        "echo\n*** Begin Patch\n*** Delete File: a\n*** End Patch", "*** Begin Patch\n*** Update File: a\n@@\n*x\n*** End Patch",
        "*** Begin Patch\n  *** Delete File: a\n*** End Patch", "*** Begin Patch\n*** Delete File: a \n*** End Patch", "*** Begin Patch\n*** Delete File:  a\n*** End Patch",
    ])
    func `what is not read is not made up`(patch: String) {
        #expect(Diff.lines(patch: patch, facts: []) == nil)
    }
}
