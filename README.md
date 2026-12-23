# Agent Island

A macOS app that brings coding-agent permission requests (Claude Code, Codex and Antigravity — in the terminal or in their desktop apps) to the top of your screen — into the notch, a small pill, or the system Dynamic Island on Macs that have one — so you can allow or deny them without switching windows. It shows what each agent is working on, stays quiet otherwise, and coexists with notch apps such as Alcove.

Status: early development. Requests from Claude Code and Codex can be answered from the panel; hooks still have to be set up by hand.

- What and why: [docs/design.md](docs/design.md)
- How it is built: [docs/architecture.md](docs/architecture.md)
- What is done and what comes next: [docs/plan.md](docs/plan.md)

## Build

Needs Xcode 26 or newer and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). Runs on macOS 14 and newer.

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
