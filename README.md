<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/header/dark.svg">
  <img src="docs/header/light.svg" width="100%" alt="A laptop with a notch, drawn with one line">
</picture>

# Agent Island

A macOS app that brings coding-agent permission requests (Claude Code, Codex and Antigravity — in the terminal or in their desktop apps) to the top of your screen — into the notch, a small pill, or the system Dynamic Island on Macs that have one — so you can allow or deny them without switching windows. It shows what each agent is working on, stays quiet otherwise, and coexists with notch apps such as Alcove.

Status: early development. Requests from Claude Code and Codex can be answered from the panel; hooks still have to be set up by hand.

- What and why: [docs/design.md](docs/design.md)
- How it is built: [docs/architecture.md](docs/architecture.md)
- What is done and what comes next: [docs/plan.md](docs/plan.md)
- What changed: [CHANGELOG.md](CHANGELOG.md); versions and releases: [docs/releasing.md](docs/releasing.md)
- Taking part: [CONTRIBUTING.md](CONTRIBUTING.md); a hole in the security: [SECURITY.md](SECURITY.md)

## Build

Needs Xcode 27 or newer and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). Runs on macOS 14 and newer.

```bash
swift test --package-path Core
```

```bash
xcodegen generate
```

```bash
xcodebuild -project AgentIsland.xcodeproj -scheme AgentIsland build SYMROOT="$PWD/build"
```

The app is then at `build/Debug/AgentIsland.app`.

## Connect an agent by hand

Until the app can do it for you. Start the app, then add the hooks to one project and try it there.

Claude Code — `.claude/settings.local.json` in the project (use the full path to your build):

```json
{
  "hooks": {
    "PermissionRequest": [{ "matcher": "*", "hooks": [{ "type": "command", "command": "/path/to/AgentIsland.app/Contents/Helpers/island-hook --agent claude", "timeout": 600 }] }],
    "PostToolUse": [{ "hooks": [{ "type": "command", "command": "/path/to/AgentIsland.app/Contents/Helpers/island-hook --agent claude", "timeout": 10 }] }]
  }
}
```

`PostToolUse` takes a request off the panel when you answer it in the terminal instead. Add the same entry under `PostToolUseFailure`, `PostToolBatch`, `Stop`, `SubagentStop`, `UserPromptSubmit`, `Interrupt` and `SessionEnd`; `Stop` also tells when Claude Code ends with a question. To hear when it wants to use apps on your Mac, add it once more under `PreToolUse`, with `"matcher": "mcp__computer-use__request_.*"`.

Codex — `.codex/hooks.json` in the project, with `--agent codex` and the entries for `PermissionRequest`, `Stop`, `UserPromptSubmit` and `SessionEnd` (this one with a timeout of 3); then approve the hook with `/hooks`.

If the app is not running, agents ask in their own window as usual.

## License

[GNU General Public License, version 3](LICENSE). You may use, change and pass on the code; what you pass on stays under the same license, with its source.
