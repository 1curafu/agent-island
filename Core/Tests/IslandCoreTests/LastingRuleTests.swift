import Foundation
import IslandCore
import Testing

/// Which of Claude Code's own suggestions the panel may offer as "Don't ask again".
struct LastingRuleTests {
    /// - Parameter suggestions: JSON, as Claude Code sends it
    private func rule(
        _ suggestions: String, tool: String = "Bash", command: String = "touch x", agent: AgentKind = .claude
    ) throws -> LastingRule? {
        let payload = """
        {"cwd":"/work/app","tool_name":"\(tool)","tool_input":{"command":"\(command)"},"permission_suggestions":\(suggestions)}
        """
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8))
        let message = BridgeMessage(id: UUID(), agent: agent, event: "PermissionRequest", needsReply: true, payload: value, origin: Origin())
        return try #require(PermissionRequest(message: message, connectionID: UUID())).lastingRule
    }

    private func entry(_ rules: String..., destination: String = "localSettings", behavior: String = "allow", type: String = "addRules") -> String {
        #"{"type":"\#(type)","rules":[\#(rules.joined(separator: ","))],"behavior":"\#(behavior)","destination":"\#(destination)"}"#
    }

    private func bash(_ content: String) -> String { #"{"toolName":"Bash","ruleContent":"\#(content)"}"# }

    private let other = #"{"type":"addDirectories","directories":["/work"],"destination":"session"},{"type":"setMode","mode":"acceptEdits","destination":"session"}"#

    // MARK: Offered

    @Test func `the very command`() throws {
        #expect(try rule("[\(entry(bash("touch x")))]") == LastingRule(index: 0, texts: ["touch x"], isForSession: false))
        #expect(try rule("[\(entry(bash("touch x"), destination: "session"))]") == LastingRule(index: 0, texts: ["touch x"], isForSession: true))
    }

    @Test func `the number is the place among all suggestions`() throws {
        #expect(try rule("[\(other),\(entry(bash("touch x")))]")?.index == 2)
        #expect(try rule("[\(entry(bash("git *"))),\(entry(bash("touch x"))),\(entry(bash("touch y")))]")?.index == 1)
    }

    @Test func `several rules in one entry, all of them or none`() throws {
        #expect(try rule("[\(entry(bash("npm test"), bash("npm run lint")))]")?.texts == ["npm test", "npm run lint"])
        #expect(try rule("[\(entry(bash("a b"), bash("c d"), bash("e f")))]")?.texts.count == 3)
        #expect(try rule("[\(entry(bash("a b"), bash("c d"), bash("e f"), bash("g h")))]") == nil)
        #expect(try rule("[\(entry(bash("npm test"), bash("git *")))]") == nil)
        #expect(try rule("[\(entry(bash("npm test"), #"{"toolName":"Read","ruleContent":"//tmp/**"}"#))]") == nil)
    }

    @Test(arguments: [
        "npm run build *", "npm run lint:*", "npm test *", "npm run build:prod *", "pnpm run build *", "pnpm test:*", "yarn test *", "swift build *",
        "swift test *", "git commit *", "git add:*",
    ])
    func `any end, where none of them is dangerous`(content: String) throws {
        #expect(try rule("[\(entry(bash(content)))]")?.texts == [content])
    }

    @Test func `one tool of a connected server`() throws {
        let tool = "mcp__github__create_issue"
        #expect(try rule("[\(entry(#"{"toolName":"\#(tool)"}"#))]", tool: tool)?.texts == ["github · create_issue"])
    }

    // MARK: Not offered

    @Test(arguments: [
        // Everything a program can do.
        "git *", "git:*", "bash:*", "npx *", "*", ":*", " *", "npm *", "python3 *", "foo *", "",
        // Could go on dangerously.
        "git push *", "git reset *", "git clean:*", "git config *", "git submodule *", "git rebase *", "git bisect *", "git log *", "git diff *", "git archive HEAD *", "find . *", "sudo ls *",
        "xargs grep *", "env A=b *", "timeout 5 *", "ssh host *", "scp file *", "bash -c *", "sh script.sh -c *", "python3 -c *", "node -e *",
        "cp a *", "mv a *", "tee a *", "sed -i *", "sed s/a/b/ *", "curl https://a.example *", "dd if=a *", "diskutil list *", "awk 1 *",
        "watch ls *", "parallel echo *", "fd x *", "rm x *", "alias a=b *", "source /dev/stdin *", "function f *",
        // Could start any program.
        "npx --yes *", "npm exec *", "npm exec --yes *", "npm x *", "pnpm dlx *", "yarn dlx *", "bun x *", "uv run *", "uvx --from x *",
        "docker run *", "docker exec -it *", "docker run --rm *", "docker compose exec *", "docker compose run *", "kubectl exec *",
        "bundle exec *", "poetry run *", "mise exec *", "devbox run *", "direnv exec *", "nix run *", "npx rm *", "npm exec rm *",
        "tmux new-session *", "osascript a *", "python3 -m *", "tar xf *", "sqlite3 a *", "vim a *", "less a *", "man ls *", "zip a *", "make build *",
        // Would fetch any and start it.
        "npm install *", "npm i *", "pnpm add *", "yarn add *", "bun install *", "pip install *", "pip3 install:*", "uv pip *", "uv add *", "brew install *",
        "cargo install *", "gem install *", "go run *", "go install *", "deno run *", "gh extension *", "gh alias *", "swift run *", "cargo run *",
        "npm init *", "npm create *", "npm it *", "npm install-test *", "npm ci *", "npm update *", "npm in *", "npm publish *", "pnpm create *",
        "yarn create *", "yarn run *", "bun create *", "bun run *", "cargo r *",
        // Takes a program in an option.
        "go test *", "go build *", "go vet *", "go generate *", "cargo test:*", "cargo build *", "rg x *", "python3 manage.py *", "docker compose up *",
        // Without a script of this name "npm run env rm x" is "env rm x".
        "npm run *", "npm run:*", "pnpm run *", "npm run env *", "npm run env:*", "npm run env x *",
        // Nobody has looked at it yet.
        "some tool *", "./npm run *", "/tmp/npm run *", "NPM run *", "npm RUN *", "git status *", "npm run a --prefix b *",
        // The sign stands for anything, also in the middle.
        "cat src/*", "a * b", "ls*", "npm run*", "* --version", "npm run * *", "npm run *:*", "npm run:* x",
        // Not what it looks like.
        "A=b npm run *", "npm run $x *", "npm run 'x *", "npm run  *", "(npm run *", "npm run `x` *", "npm run x; *", "npm run -x *",
    ])
    func `an end that could be dangerous, or a sign in the middle`(content: String) throws {
        #expect(try rule("[\(entry(bash(content)))]") == nil)
    }

    @Test(arguments: [
        #"{"toolName":"Bash"}"#, #"{"toolName":"Edit"}"#, #"{"toolName":"Write"}"#, #"{"toolName":"WebFetch"}"#, #"{"toolName":"mcp__github"}"#,
        #"{"toolName":"mcp__github__*"}"#, #"{"toolName":"mcp__github__delete_repo"}"#,
        #"{"toolName":"mcp__github__create_issue","ruleContent":"x"}"#, #"{"toolName":"*"}"#,
    ])
    func `a whole tool, or another one`(rules: String) throws {
        for tool in ["Bash", "Edit", "Write", "WebFetch", "mcp__github__create_issue"] {
            #expect(try rule("[\(entry(rules))]", tool: tool) == nil, "\(tool)")
        }
    }

    @Test func `a server without a tool is no tool`() throws {
        for tool in ["mcp__github", "mcp__github__", "mcp____x", "mcp__github__*"] {
            #expect(try rule("[\(entry(#"{"toolName":"\#(tool)"}"#))]", tool: tool) == nil, "\(tool)")
        }
    }

    @Test func `anything but adding what is allowed`() throws {
        for behavior in ["deny", "ask", "Allow", ""] { #expect(try rule("[\(entry(bash("touch x"), behavior: behavior))]") == nil) }
        for type in ["replaceRules", "removeRules", "setMode", "addDirectories", ""] { #expect(try rule("[\(entry(bash("touch x"), type: type))]") == nil) }
        for destination in ["userSettings", "projectSettings", "", "policySettings"] {
            #expect(try rule("[\(entry(bash("touch x"), destination: destination))]") == nil)
        }
        #expect(try rule("[\(other)]") == nil)
    }

    @Test(arguments: [
        "null", "[]", "{}", "\"x\"", "[null]", "[[]]", #"[{"type":"addRules"}]"#,
        #"[{"type":"addRules","rules":[],"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"addRules","rules":{},"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"addRules","rules":["touch x"],"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":1}],"behavior":"allow","destination":"session"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":null}],"behavior":"allow","destination":"session"}]"#,
        // Whatever a field we do not know means, nobody is shown it.
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"touch x"}],"behavior":"allow","destination":"session","scope":"all"}]"#,
        #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"touch x","also":"y"}],"behavior":"allow","destination":"session"}]"#,
    ])
    func `what is not understood`(suggestions: String) throws {
        #expect(try rule(suggestions) == nil)
    }

    @Test func `texts that cannot be shown as they are`() throws {
        #expect(try rule("[\(entry(bash("touch " + String(repeating: "x", count: 114))))]") != nil)
        #expect(try rule("[\(entry(bash("touch " + String(repeating: "x", count: 115))))]") == nil)
        #expect(try rule("[\(entry(bash("touch " + String(repeating: "x", count: 60)), bash("touch " + String(repeating: "y", count: 60))))]") == nil)
        #expect(try rule("[\(entry(bash(#"touch x\ny"#)))]") == nil)
        #expect(try rule("[\(entry(bash(#"touch x\u202Ey"#)))]") == nil)
    }

    @Test func `a dangerous request, or a dangerous rule`() throws {
        #expect(try rule("[\(entry(bash("touch x")))]", command: "rm x") == nil)
        #expect(try rule("[\(entry(bash("rm x")))]") == nil)
        #expect(try rule("[\(entry(bash("touch ~/.zshrc; rm x")))]") == nil)
    }

    /// Codex refuses an answer with a rule in it. Antigravity has no suggestions, and other names for all of this.
    @Test func `another agent`() throws {
        #expect(try rule("[\(entry(bash("touch x")))]", agent: .codex) == nil)
    }
}
