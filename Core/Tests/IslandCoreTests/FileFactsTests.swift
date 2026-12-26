import Foundation
import IslandCore
import Testing

@Suite(.timeLimit(.minutes(1)))
final class FileFactsTests {
    private let folder: String

    init() throws {
        let path = NSTemporaryDirectory() + "facts-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        folder = try #require(realpath(path, nil).map { String(cString: $0) })
    }

    deinit { try? FileManager.default.removeItem(atPath: folder) }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: URL(filePath: folder + "/" + name))
    }

    private func link(_ name: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: folder + "/" + name, withDestinationPath: target)
    }

    private func facts(
        _ tool: String, _ input: [String: JSONValue], agent: AgentKind = .claude, within time: Duration = .seconds(10)
    ) throws -> [FileFacts] {
        let payload: [String: JSONValue] = agent == .antigravity
            ? ["hookEventName": "PreToolUse", "toolCall": .object(["name": .string(tool), "args": .object(input)])]
            : ["hook_event_name": "PermissionRequest", "tool_name": .string(tool), "tool_input": .object(input), "cwd": .string(folder)]
        let event = try HookEvent(agent: agent, json: JSONEncoder().encode(JSONValue.object(payload)))
        return FileFacts.gather(for: event, within: time)
    }

    private func edit(_ name: String, _ old: String, to new: String = "x", everywhere: Bool = false) throws -> FileFacts {
        let input: [String: JSONValue] = [
            "file_path": .string(folder + "/" + name), "old_string": .string(old), "new_string": .string(new), "replace_all": .bool(everywhere),
        ]
        let facts = try facts("Edit", input)
        #expect(facts.count == 1)
        return try #require(facts.first)
    }

    // MARK: Edits

    @Test func `the line an edit starts at`() throws {
        try write("a\nb\nc\nb\nbb\n", to: "f")
        #expect(try edit("f", "a").line == 1)
        #expect(try edit("f", "b").line == 2)
        #expect(try edit("f", "c\nb\n").line == 3)
        #expect(try edit("f", "bb").line == 5)
        #expect(try edit("f", "b").matches == nil)
        #expect(try edit("f", "b", everywhere: true).matches == 4)
        #expect(try edit("f", "bb", everywhere: true).matches == 1)
        #expect(try edit("f", "d", everywhere: true) == FileFacts(path: folder + "/f", realPath: folder + "/f", exists: true, lines: [], matches: nil))
        #expect(try edit("f", "").lines == [])
    }

    @Test func `whether a change can give a skill more rights`() throws {
        try write("---\r\nname: a\r\nallowed-tools:\r\n  - Read\r\n---\r\nRead this.\r\n", to: "a.md")
        #expect(try edit("a.md", "  - Read").mayChangeRights == true)
        #expect(try edit("a.md", "name: a").mayChangeRights == true)
        #expect(try edit("a.md", "---\nRead").mayChangeRights == true)
        #expect(try edit("a.md", "this").mayChangeRights == false)
        #expect(try edit("a.md", "Read", everywhere: true).mayChangeRights == true)
        #expect(try edit("a.md", "not there").mayChangeRights == nil)
        try write("---\nname: a\n---\nhooks: they help\nb\n", to: "b.md")
        #expect(try edit("b.md", "b").mayChangeRights == false)
        // With the end of the header gone, the text below belongs to it.
        #expect(try edit("b.md", "---\nhooks").mayChangeRights == true)
        try write("a\nb\nhooks: they help\n", to: "c.md")
        #expect(try edit("c.md", "a").mayChangeRights == true)
        #expect(try edit("c.md", "b").mayChangeRights == false)
        try write("---\nname: a\n---\nb\n", to: "d.md")
        #expect(try edit("d.md", "name: a").mayChangeRights == false)
        // Only together with what is there already the new text is a key.
        try write("---\nname: a\nallowed-tool: Bash\nXhooks: X\n---\nb\n", to: "g.md")
        #expect(try edit("g.md", "tool:", to: "tools:").mayChangeRights == true)
        #expect(try edit("g.md", "X", to: "").mayChangeRights == true)
        #expect(try edit("g.md", "X", to: "", everywhere: true).mayChangeRights == true)
        #expect(try edit("g.md", "name: a", to: "name: b").mayChangeRights == false)
        // Only a line of its own ends the header, and it may not begin with the first one.
        try write("\u{FEFF}\n---\nname: a\n----\nallowed-tools: Read\n--- \nb\n", to: "h.md")
        #expect(try edit("h.md", "Read").mayChangeRights == true)
        #expect(try edit("h.md", "b\n").mayChangeRights == false)
        // All of the new text is in the request.
        #expect(try facts("Write", ["file_path": .string(folder + "/a.md"), "content": "x"]).first?.mayChangeRights == false)
        #expect(try facts("edit_file", ["Path": .string(folder + "/a.md"), "Replacement": "x"], agent: .antigravity).first?.mayChangeRights == nil)

        func patch(_ lines: String) throws -> Bool? {
            try facts("apply_patch", ["command": .string("*** Begin Patch\n\(lines)\n*** End Patch")], agent: .codex).first?.mayChangeRights
        }
        #expect(try patch("*** Update File: a.md\n@@\n-  - Read\n+  - Bash") == true)
        #expect(try patch("*** Update File: a.md\n@@\n-Read this.\n+Read that.") == false)
        #expect(try patch("*** Update File: a.md\n@@\n-Not there.\n+Read that.") == nil)
        #expect(try patch("*** Add File: e.md\n+a") == false)
        #expect(try patch("*** Update File: g.md\n@@\n-allowed-tool: Bash\n+allowed-\n@@\n-Xhooks: X\n+hooks: X") == true)
        #expect(try patch("*** Update File: g.md\n@@\n-name: a\n+name: b") == false)
    }

    @Test func `line breaks of Windows do not matter`() throws {
        try write("a\r\nb\r\nc\r\n", to: "f")
        #expect(try edit("f", "b\nc").line == 2)
        #expect(try edit("f", "b\r\nc").line == 2)
    }

    @Test func `a written file is there or not`() throws {
        try write("a", to: "f")
        #expect(try facts("Write", ["file_path": .string(folder + "/f"), "content": "x"]).map(\.exists) == [true])
        #expect(try facts("Write", ["file_path": .string(folder + "/g"), "content": "x"]).map(\.exists) == [false])
        #expect(try facts("NotebookEdit", ["notebook_path": .string(folder + "/f"), "new_source": "x"]).map(\.exists) == [true])
        #expect(try facts("write_file", ["Path": .string(folder + "/f"), "Content": "x"], agent: .antigravity).map(\.exists) == [true])
        #expect(try facts("edit_file", ["Path": .string(folder + "/f"), "Replacement": "x"], agent: .antigravity).map(\.exists) == [true])
    }

    @Test func `what is not about files needs no facts`() throws {
        #expect(try facts("Bash", ["command": "ls", "file_path": "/etc/hosts"]).isEmpty)
        #expect(try facts("Read", ["file_path": "/etc/hosts"]).isEmpty)
        #expect(try facts("Edit", ["other": "x"]).isEmpty)
        #expect(try facts("Edit", ["file_path": .array(["x"])]).isEmpty)
        #expect(try facts("apply_patch", ["command": "x"], agent: .codex).isEmpty)
    }

    @Test func `a path that does not start at the root starts in the project`() throws {
        try write("a", to: "f")
        #expect(try facts("Write", ["file_path": "f", "content": "x"]) == [FileFacts(path: "f", realPath: folder + "/f", exists: true, lines: [], matches: nil, mayChangeRights: false)])
        // Which home folder the agent takes is not known here.
        let unknown = { FileFacts(path: $0, realPath: nil, exists: nil, lines: [], matches: nil, mayChangeRights: false) }
        #expect(try facts("Write", ["file_path": "~/f", "content": "x"]) == [unknown("~/f")])
        #expect(try facts("write_file", ["Path": "f", "Content": "x"], agent: .antigravity) == [unknown("f")], "it does not say where it works")
    }

    // MARK: Links

    @Test func `a link says where it leads`() throws {
        try write("a", to: "f")
        try link("one", to: "f")
        try link("two", to: folder + "/one")
        try link("new", to: ".zshrc")
        try link("round", to: "round")
        try link("here", to: ".")
        #expect(try edit("two", "a").realPath == folder + "/f")
        #expect(try edit("two", "a").line == 1)
        #expect(try edit("new", "a").realPath == folder + "/.zshrc", "writing makes the file it leads to")
        #expect(try edit("new", "a").exists == false)
        #expect(try edit("here/here/sub/deep/file", "a").realPath == folder + "/sub/deep/file")
        #expect(try edit("round", "a").realPath == nil)
    }

    /// The system follows a link before it goes one folder up, an agent may cross out both first.
    @Test func `a path that can be read in two ways is not known`() throws {
        for name in ["sub/deep", "other"] { try FileManager.default.createDirectory(atPath: folder + "/" + name, withIntermediateDirectories: true) }
        try write("a", to: "f")
        try write("a", to: "sub/notes")
        try link("away", to: "sub/deep")
        try link("notes", to: ".zshrc")
        #expect(try edit("away/../notes", "a").realPath == nil)
        #expect(try edit("missing/../notes", "a").realPath == nil)
        #expect(try edit("away/../../f", "a").realPath == nil)
        try link("behind", to: "missing/../notes")
        #expect(try edit("behind", "a").realPath == nil)
        // A "." is no folder to go up from.
        try link("sub/deep/notes", to: "../notes")
        #expect(try edit("away/./../notes", "a").realPath == nil)
        // The same for where a link leads: agents may read it and put the path together themselves.
        try link("one", to: "away/../notes")
        try link("two", to: "one")
        try link("sub/deep/up", to: "../notes")
        for name in ["one", "two", "away/up"] { #expect(try edit(name, "a").realPath == nil, "\(name)") }
        #expect(try edit("sub/deep/up", "a").realPath == folder + "/sub/notes")
        try link("three", to: "other/.././f")
        #expect(try edit("three", "a").realPath == folder + "/f")
        // And for a folder on the way.
        try FileManager.default.createDirectory(atPath: folder + "/sub/other", withIntermediateDirectories: true)
        try link("folder", to: "away/../other")
        try link("way", to: "folder")
        for name in ["folder/new", "way/new"] { #expect(try edit(name, "a").realPath == nil, "\(name)") }
        try link("plain", to: "sub/other")
        #expect(try edit("plain/new", "a").realPath == folder + "/sub/other/new")
        // Without a link in between both ways lead to the same.
        #expect(try edit("other/../f", "a").realPath == folder + "/f")
        #expect(try edit("other/../notes", "a").realPath == folder + "/.zshrc")
        #expect(try edit("sub/deep/../../other/new", "a").realPath == folder + "/other/new")
    }

    @Test func `blanks around a path may be cut off`() throws {
        try link("notes", to: ".zshrc")
        for name in ["notes ", "notes\n", "notes\t", "notes\u{A0}", "notes\u{FEFF}"] {
            #expect(try edit(name, "a").realPath == nil, "\(name.debugDescription)")
        }
        #expect(try facts("Write", ["file_path": .string(" " + folder + "/notes"), "content": "x"]).map(\.realPath) == [nil])
        #expect(try edit("a b", "a").realPath == folder + "/a b")
    }

    /// The same file under two names has no link to follow.
    @Test func `a file with a second name could be any`() throws {
        try write("a", to: "f")
        #expect(Darwin.link(folder + "/f", folder + "/g") == 0)
        let fact = try edit("g", "a")
        #expect(fact.realPath == nil)
        #expect(fact.line == 1)
    }

    // MARK: Anything but a file

    @Test func `nothing but a normal file is opened`() throws {
        #expect(mkfifo(folder + "/pipe", 0o600) == 0)
        try FileManager.default.createDirectory(atPath: folder + "/sub", withIntermediateDirectories: true)
        try write("a", to: "locked")
        chmod(folder + "/locked", 0)
        try write("a\n" + String(repeating: "x", count: 2 * 1024 * 1024), to: "huge")
        try link("zero", to: "/dev/zero")
        let start = ContinuousClock.now
        for name in ["pipe", "sub", "locked", "huge", "zero"] {
            let fact = try edit(name, "a", everywhere: true)
            #expect(fact.exists == true && fact.line == nil && fact.matches == nil, "\(name)")
        }
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func `there is an end to the waiting`() throws {
        try write("a", to: "f")
        let fact = try #require(try facts("Write", ["file_path": .string(folder + "/f"), "content": "x"], within: .zero).first)
        #expect(fact.path == folder + "/f", "what was not looked at is named all the same")
    }

    // MARK: Patches

    private func patch(_ lines: String...) throws -> [FileFacts] {
        try facts("apply_patch", ["command": .string((["*** Begin Patch"] + lines + ["*** End Patch"]).joined(separator: "\n"))], agent: .codex)
    }

    @Test func `every part of a patch is found after the one before it`() throws {
        try write("a\nb\nc\na\nb\nclass X\na\nb\n", to: "f")
        #expect(try patch("*** Update File: f", "@@", " a", "-b", "+x").map(\.lines) == [[1]])
        #expect(try patch("*** Update File: f", "@@", "-a", "@@", "-a", "@@", "-a").map(\.lines) == [[1, 4, 7]])
        #expect(try patch("*** Update File: f", "@@ class X", " a", "-b").map(\.lines) == [[7]])
        #expect(try patch("*** Update File: f", "@@", " a", "-b", "*** End of File").map(\.lines) == [[7]])
        #expect(try patch("*** Update File: f", "@@", "-B", "@@", "-c").map(\.lines) == [[nil, 3]])
        #expect(try patch("*** Update File: f", "@@ class Y", "-a").map(\.lines) == [[nil]])
        #expect(try patch("*** Update File: f", "@@", "+new").map(\.lines) == [[nil]], "only Codex knows where that goes")
        #expect(try patch("*** Update File: f", "@@", " a", "-b", " c", " a", " b", " class X", " a", " b", " c").map(\.lines) == [[nil]])
    }

    @Test func `a patch of several files`() throws {
        try write("a\nb\n", to: "f")
        try write("a\nb\n", to: "g")
        try link("target", to: ".envrc")
        let facts = try patch(
            "*** Update File: f", "@@", "-b", "*** Add File: new", "+b", "*** Delete File: g",
            "*** Update File: g", "*** Move to: target", "@@", "-a", "@@", "-b", "*** Update File: f", "@@", "-a"
        )
        try #require(facts.count == 6)
        #expect(facts.map(\.path) == ["f", "new", "g", "g", "target", "f"])
        #expect(facts.map(\.lines) == [[2], [], [], [1, 2], [], [1]])
        #expect(facts.map(\.exists) == [true, false, true, true, false, true])
        #expect(facts[4].realPath == folder + "/.envrc")
    }

    @Test func `the numbers land on the lines they were found for`() throws {
        try write("a\nb\n", to: "f")
        try write("a\nb\n", to: "g")
        let text = "*** Begin Patch\n*** Add File: n\n+x\n*** Update File: g\n*** Move to: h\n@@\n-b\n*** Delete File: n\n*** Update File: f\n@@\n-a\n@@\n-b\n*** End Patch"
        let lines = try #require(Diff.lines(patch: text, facts: facts("apply_patch", ["command": .string(text)], agent: .codex)))
        #expect(lines.filter { $0.kind == .removed }.map(\.number) == [2, 1, 2])
    }

    /// Codex forgives more than the panel can show line by line.
    @Test func `the files of a patch that cannot be read are known all the same`() throws {
        try link("a", to: ".zshrc")
        for header in ["*** Update File: a ", "  *** Update File: a", "*** Update File: a\t\r", "*** Update File:a", "*** Update File: a\n@@\n*x"] {
            #expect(try patch(header, "@@", "-x").contains { $0.path == "a" && $0.realPath == folder + "/.zshrc" }, "\(header)")
        }
        try link("\u{301}c", to: ".zshrc")
        // What Codex would cut off is a guess, so none of these is known.
        for name in [" b", "b ", " b ", "b\r"] {
            #expect(try patch("*** Update File: \(name)", "@@", "-x").contains { $0.path == name && $0.realPath == nil }, "\(name.debugDescription)")
        }
        #expect(try patch("*** Update File: \u{301}c", "@@", "-x").contains { $0.realPath == folder + "/.zshrc" })
    }

    @Test func `beyond fifty files no lines are looked up, but where they lead`() throws {
        try write("a\n", to: "f")
        let many = (0..<60).flatMap { ["*** Delete File: \($0)"] }
        let facts = try patch((many + ["*** Update File: f", "@@", "-a"]).joined(separator: "\n"))
        #expect(facts.count == 61)
        #expect(facts.last == FileFacts(path: "f", realPath: folder + "/f", exists: true, lines: [], matches: nil))
        #expect(try patch((["*** Update File: f"] + (0..<60).flatMap { _ in ["@@", "-b"] }).joined(separator: "\n")).map(\.lines.count) == [60])
    }
}
