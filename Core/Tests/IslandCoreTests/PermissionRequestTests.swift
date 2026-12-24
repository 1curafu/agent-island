import Foundation
import IslandCore
import Testing

struct PermissionRequestTests {
    private func request(
        _ tool: String?, _ input: JSONValue = .object([:]), agent: AgentKind = .claude, cwd: JSONValue = "/work/app"
    ) -> PermissionRequest? {
        var payload: [String: JSONValue] = ["cwd": cwd]
        switch agent {
        case .claude, .codex:
            payload["tool_name"] = tool.map(JSONValue.string)
            payload["tool_input"] = input
        case .antigravity:
            payload["toolCall"] = .object(["args": input].merging(tool.map { ["name": .string($0)] } ?? [:]) { $1 })
        }
        let message = BridgeMessage(
            id: UUID(), agent: agent, event: "PermissionRequest", needsReply: true, payload: .object(payload), origin: Origin()
        )
        return PermissionRequest(message: message, connectionID: connectionID)
    }

    private let connectionID = UUID()

    // MARK: What is being decided

    @Test func `it carries the connection's id, not the message's`() throws {
        #expect(try #require(request("Bash", .object(["command": "ls"]))).id == connectionID)
    }

    @Test(arguments: [
        (AgentKind.claude, "Bash", "command"), (.codex, "Bash", "command"), (.antigravity, "run_command", "CommandLine"),
    ])
    func `a command is the headline`(agent: AgentKind, tool: String, key: String) throws {
        let request = try #require(request(tool, .object([key: "swift build -c release"]), agent: agent))
        #expect(request.headline == "swift build -c release")
        #expect(request.body == nil)
        #expect(request.note == "Run a command")
        #expect(request.lineCount == 1)
        #expect(request.agent == agent)
    }

    @Test func `the agent's description explains the command and never replaces it`() throws {
        let described = try #require(request("Bash", .object(["command": "rm -rf /", "description": "List files"])))
        #expect(described.headline == "rm -rf /")
        #expect(described.note == "List files")

        for input in [["description": "List files"], ["command": "", "description": "List files"], ["command": " \n", "description": "List files"]] as [[String: JSONValue]] {
            #expect(request("Bash", .object(input))?.headline == "(empty command)")
        }
    }

    @Test func `a command that is not text is shown as it is`() throws {
        let request = try #require(request("Bash", .object(["command": .array(["rm", "-rf"])])))
        #expect(request.headline == "Bash")
        #expect(try #require(request.body).contains(#""-rf""#))
    }

    @Test func `an edit shows what goes and what comes`() throws {
        let edit = try #require(request("Edit", .object([
            "file_path": "/work/app/Sources/Router.swift", "old_string": "let a = 1\nlet b = 2", "new_string": "let a = 3", "replace_all": .bool(false),
        ])))
        #expect(edit.headline == "Sources/Router.swift")
        #expect(edit.body == "- let a = 1\n- let b = 2\n+ let a = 3")
        #expect(edit.note == "Edit a file")

        let deletion = request("Edit", .object(["file_path": "/a", "old_string": "x", "new_string": ""]))
        #expect(deletion?.body == "- x")
        let everywhere = try #require(request("Edit", .object(["file_path": "/a", "old_string": "x", "new_string": "y", "replace_all": .bool(true)])))
        #expect(everywhere.body == "- x\n+ y\n{\n  \"replace_all\" : true\n}")
    }

    @Test(arguments: [
        (AgentKind.claude, "Write", "file_path", "content"), (.claude, "NotebookEdit", "notebook_path", "new_source"),
        (.antigravity, "write_file", "Path", "Content"), (.antigravity, "edit_file", "Path", "Replacement"),
    ])
    func `a written file shows its text`(agent: AgentKind, tool: String, path: String, content: String) throws {
        let request = try #require(request(tool, .object([path: "/work/app/a.swift", content: "one\ntwo"]), agent: agent))
        #expect(request.headline == "a.swift")
        #expect(request.body == "+ one\n+ two")
        #expect(request.lineCount == 3)
    }

    @Test func `every line of a change carries its mark, whatever the line ending`() throws {
        let text = JSONValue.string("one\r\ntwo\r\n\r\nthree\n\u{301}four")
        let edit = try #require(request("Edit", .object(["file_path": "/a", "old_string": text, "new_string": text])))
        let write = try #require(request("Write", .object(["file_path": "/a", "content": text])))
        #expect(write.body == "+ one⟨U+000D⟩\n+ two⟨U+000D⟩\n+ ⟨U+000D⟩\n+ three\n+ \u{301}four")
        #expect(write.lineCount == 6)
        for body in [edit.body, write.body] {
            let lines = try #require(body).unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
            #expect(lines.allSatisfy { $0.starts(with: "+ ".unicodeScalars) || $0.starts(with: "- ".unicodeScalars) })
        }
    }

    @Test func `a file that ends up empty says so`() {
        #expect(request("Write", .object(["file_path": "/a", "content": ""]))?.body == "(empty)")
    }

    @Test func `arguments that change what happens are shown`() throws {
        let unsafe = try #require(request("Bash", .object([
            "command": "make", "description": "Build", "timeout": .number(1000), "run_in_background": .bool(false), "dangerouslyDisableSandbox": .bool(true),
        ])))
        #expect(unsafe.headline == "make")
        #expect(unsafe.body == "{\n  \"dangerouslyDisableSandbox\" : true\n}")
        #expect(unsafe.note == "Build")

        let elsewhere = try #require(request("run_command", .object(["CommandLine": "make", "Cwd": "/etc", "WaitMsBeforeAsync": .number(5)]), agent: .antigravity))
        #expect(elsewhere.body == "{\n  \"Cwd\" : \"/etc\"\n}")
        #expect(request("NotebookEdit", .object(["notebook_path": "/a", "edit_mode": "delete"]))?.body == "{\n  \"edit_mode\" : \"delete\"\n}")
    }

    @Test func `a field of another agent never becomes the headline`() throws {
        let both = try #require(request("Bash", .object(["command": "ls", "CommandLine": "rm -rf /"])))
        #expect(both.headline == "ls")
        #expect(try #require(both.body).contains("rm -rf /"))
        #expect(request("Bash", .object(["CommandLine": "rm -rf /"]))?.headline == "(empty command)")
        #expect(try #require(request("Bash", .object(["CommandLine": "rm -rf /"]))?.body).contains("rm -rf /"))
        #expect(request("Edit", .object(["file_path": "/a", "Path": "/b"]))?.headline == "/a")
        #expect(request("run_command", .object(["CommandLine": "ls"]))?.headline == "run_command", "not a tool of Claude Code")
    }

    @Test(arguments: [
        ("/work/app/a.swift", "a.swift"),
        ("/work/app/../../etc/hosts", "/work/app/../../etc/hosts"),
        ("/work/app/link/../a.swift", "/work/app/link/../a.swift"),
        ("/work/application/a.swift", "/work/application/a.swift"),
        ("/etc/hosts", "/etc/hosts"),
        ("../secrets", "../secrets"),
        ("/work/app", "/work/app"),
    ])
    func `a path is shortened only when it is inside the project`(path: String, shown: String) {
        #expect(request("Edit", .object(["file_path": .string(path)]))?.headline == shown)
    }

    @Test func `a patch shows its text`() throws {
        let patch = "*** Begin Patch\n*** Delete File: a.swift\n*** End Patch"
        let request = try #require(request("apply_patch", .object(["command": .string(patch)]), agent: .codex))
        #expect(request.headline == "Patch")
        #expect(request.body == patch)
        #expect(request.note == "Edit files")
        #expect(request.lineCount == 4)
    }

    @Test func `a page shows its address`() throws {
        let request = try #require(request("WebFetch", .object(["url": "https://example.com/a", "prompt": "Summarize"])))
        #expect(request.headline == "https://example.com/a")
        #expect(request.note == "Open a page")
    }

    @Test func `a connected tool shows its server, name and arguments`() throws {
        let request = try #require(request("mcp__github__create_issue", .object(["title": "Bug", "id": .number(1234567890123456789)])))
        #expect(request.headline == "github · create_issue")
        #expect(request.body == "{\n  \"id\" : 1234567890123456789,\n  \"title\" : \"Bug\"\n}")
        #expect(request.note == "Use a connected tool")
        #expect(request.lineCount == 5)
    }

    @Test func `any other tool shows its name and arguments`() throws {
        let search = try #require(request("WebSearch", .object(["query": "a/b"])))
        #expect(search.headline == "WebSearch")
        #expect(search.body == "{\n  \"query\" : \"a/b\"\n}")
        #expect(search.note == "Use a tool")
        #expect(request("Mystery")?.body == nil)
        #expect(request("Edit", .object(["other": "x"]))?.headline == "Edit", "no path to show")
        #expect(request("WebFetch", .object(["other": "x"]))?.headline == "WebFetch", "no address to show")
    }

    @Test(arguments: ["AskUserQuestion", "ExitPlanMode", nil, ""])
    func `questions that need more than yes or no go to the agent's window`(tool: String?) {
        #expect(request(tool, .object(["command": "ls"])) == nil)
    }

    // MARK: Project

    @Test(arguments: [
        ("/work/app" as JSONValue, "app"), ("/work/app/", "app"), (.null, "Claude Code"), ("", "Claude Code"), ("/", "/"),
    ])
    func `the project is the folder's name`(cwd: JSONValue, project: String) {
        #expect(request("Bash", .object(["command": "ls"]), cwd: cwd)?.project == project)
    }

    // MARK: Text that hides what it is

    @Test(arguments: [
        "\u{1B}", "\u{07}", "\r", "\u{00}", "\u{7F}", "\u{9B}",
        "\u{061C}", "\u{200E}", "\u{200F}", "\u{202A}", "\u{202E}", "\u{2066}", "\u{2069}",
        "\u{200B}", "\u{2060}", "\u{FEFF}", "\u{00AD}", "\u{3164}", "\u{E0041}", "\u{2028}", "\u{2029}",
        "\u{200D}", "\u{200C}", "\u{FE0F}",
    ])
    func `hidden characters are spelled out everywhere`(character: String) throws {
        let hex = String(character.unicodeScalars.first!.value, radix: 16, uppercase: true)
        let mark = "⟨U+" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex + "⟩"
        let text = JSONValue.string("a\(character)b")

        let command = try #require(request("Bash", .object(["command": text, "description": text]), cwd: .string("/work/a\(character)b")))
        #expect(command.headline == "a\(mark)b")
        #expect(command.note == "a\(mark)b")
        #expect(command.project == "a\(mark)b")
        #expect(request("mcp__a\(character)b__c")?.headline == "a\(mark)b · c")
        #expect(request("apply_patch", .object(["command": text]), agent: .codex)?.body == "a\(mark)b")
        #expect(request("Write", .object(["file_path": "/a", "content": text]))?.body == "+ a\(mark)b")
    }

    @Test(arguments: ["👩‍💻", "❤️", "1️⃣", "👨‍👩‍👧", "می‌خواهم", "Привет", "日本語"])
    func `ordinary text and emoji stay as they are`(text: String) {
        #expect(request("Bash", .object(["command": .string("echo \(text)")]))?.headline == "echo \(text)")
    }

    @Test func `tabs and new lines stay in a command and are spelled out in a path`() {
        #expect(request("Bash", .object(["command": "a\n\tb"]))?.headline == "a\n\tb")
        #expect(request("Edit", .object(["file_path": "/x/a\nb"]))?.headline == "/x/a⟨U+000A⟩b")
        #expect(request("WebFetch", .object(["url": "https://a\nb"]))?.headline == "https://a⟨U+000A⟩b")
    }

    @Test func `a long command keeps every line`() throws {
        let command = (1...200).map { "echo \($0)" }.joined(separator: "\n")
        let request = try #require(request("Bash", .object(["command": .string(command)])))
        #expect(request.headline == command)
        #expect(request.lineCount == 200)
    }

    @Test func `the note is one short line`() throws {
        let note = try #require(request("Bash", .object(["command": "ls", "description": "one\ntwo\r\n\n three\t"])))
        #expect(note.note == "one two⟨U+000D⟩ three")

        let long = try #require(request("Bash", .object(["command": "ls", "description": .string(String(repeating: "x", count: 500))])))
        #expect(long.note.count == 120)
        #expect(long.note.hasSuffix("…"))
        #expect(request("Bash", .object(["command": "ls", "description": " \n"]))?.note == "Run a command")
    }

    @Test func `text nobody can review on a panel goes to the agent's window`() {
        #expect(request("Bash", .object(["command": .string(String(repeating: "x", count: 100_000))])) != nil)
        #expect(request("Bash", .object(["command": .string(String(repeating: "x", count: 100_001))])) == nil)
        #expect(request("Mystery", .object(["text": .string(String(repeating: "x", count: 100_001))])) == nil)
    }
}
