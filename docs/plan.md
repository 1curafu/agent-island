# Agent Island — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

_Written 2026-12-23. Milestone 1 is planned in detail; each later milestone gets its own detailed tasks here when the previous one works._

**Goal:** a macOS app that shows coding-agent permission requests at the top of the screen and sends the answer back.

**Architecture:** agents call a small bridge program as a hook; the bridge talks to the app over a Unix socket and prints the answer in the agent's format. All logic that can go wrong expensively lives in a Swift package with tests; the app is a thin AppKit/SwiftUI shell around it.

**Tech stack:** Swift 6, SwiftUI + AppKit, Swift Testing, XcodeGen (developer tool only). No runtime dependencies.

**Spec:** `docs/design.md`, `docs/architecture.md`; facts about the agents in `docs/checks.md`.

## Milestones

| # | Result you can use | Main parts |
|---|---|---|
| **1. A real request, answered** | Claude Code and Codex in a test folder ask, a panel appears at the top, Allow / Deny works | core package, bridge with every fail-safe path, socket server, queue, plain panel, menu bar icon |
| **2. The panel as designed** | It looks and moves like the mockups | shape morph, Notch the bat, three display modes, Alcove, hotkeys, dangerous commands, diffs, Always (Claude Code), quiet mode, Reduce Motion |
| **3. Who is doing what** | Overview of all sessions, "done" notifications, a click opens the agent's window | session store, menu, overview, notifications, window focus |
| **4. Set up without a terminal** | "Connect agents" adds and removes hooks safely; settings; Antigravity | hook installer, settings window, close ≠ quit, launch at login, Antigravity |
| **5. Release** | A signed app others can install, then the website | Live Activities for PROLED Macs, app icon, Developer ID and notarization, licence and distribution choice |

Decisions already made for later milestones, so nothing in milestone 1 blocks them:

- **Bridge location (4).** Configs point to a copy at `~/Library/Application Support/AgentIsland/bin/island-hook`, refreshed at launch, not to a path inside the app bundle: moving or updating the app then breaks no config and does not make Codex ask for trust again.
- **Status events (3).** Installed with `"async": true` for Claude Code and Codex, so they never slow the agent down.
- **Antigravity (4).** The `PreToolUse` matcher lists only tools that change something (`run_command`, `write_file`, `edit_file`, `call_mcp_tool`, `mcp_.*`, `browser_.*`); reading files never involves us. A missing or crashed bridge counts as "allow" there, so the hook command itself needs a shell fallback that prints `force_ask`.
- **Languages.** Strings go through a String Catalog; English first, Russian in milestone 4.

## Global constraints

- Minimum macOS 14; Swift 6 language mode; no App Sandbox; no third-party runtime dependencies.
- No failure path may produce an "allow". Claude Code and Codex: exit 0 with empty stdout. Antigravity: exit 0 with `{"decision":"force_ask"}`.
- The bridge prints only for a permission request (or when it cannot tell what it was given: then the fail-safe reply), in a single write, and always exits 0.
- The bridge takes options from its arguments only, never from environment variables: a project can set the agent's environment.
- Code, comments and commits in English. No home paths, user names, session ids or real transcripts in the repository; test fixtures are written by hand.
- Commands below assume `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

## Review focus

1. **The request ends elsewhere** (Esc in the terminal, agent killed) while the panel is open → the panel closes and a late click answers nothing. Tasks 4, 5.
2. **The app is running but frozen** → the agent shows its own prompt within about 2 s instead of hanging for ten minutes. Task 3.
3. **A click meant for another window** lands on Allow as the panel appears or the next request slides in → ignored. Task 5.
4. **A command that hides its real text** (right-to-left override, zero-width or control characters, 200 lines) → shown escaped, with its line count. Task 5.
5. **A question that is not yes/no** (`AskUserQuestion`, `ExitPlanMode`) → goes straight to the agent's window. Task 5.

## Files (milestone 1)

```text
project.yml                         XcodeGen project: app + island-hook tool (the .xcodeproj is generated, not committed)
Core/Package.swift                  package IslandCore: library, island-hook executable, tests
Core/Sources/IslandCore/
  JSONValue.swift                   any JSON as a value
  HookEvent.swift                   agent JSON → event
  HookReply.swift                   decision → what the agent expects on stdout
  Wire.swift                        bridge ↔ app messages, one JSON line each
  BridgeRunner.swift                the bridge's whole behaviour
  UnixSocket.swift                  connect / listen / read line / write with deadlines
  IslandServer.swift                the app's side of the socket
  PermissionRequest.swift           event → what the panel shows
  RequestQueue.swift                requests waiting for an answer
Core/Sources/island-hook/main.swift stdin → BridgeRunner → stdout
Core/Tests/IslandCoreTests/         one file per source file above
App/AgentIslandApp.swift            start-up, single instance, quit
App/MenuBarItem.swift               icon and menu
App/Panel/NotchPanel.swift          the window
App/Panel/PanelController.swift     queue → window, screen choice
App/Panel/RequestView.swift         the request
```

## Milestone 1 tasks

### Task 1: Core package, events and replies

**Files:** create `Core/Package.swift`, `JSONValue.swift`, `HookEvent.swift`, `HookReply.swift`; tests `HookEventTests.swift`, `HookReplyTests.swift`.

**Produces:**

```swift
public enum AgentKind: String, Codable, Sendable, CaseIterable { case claude, codex, antigravity }
public enum JSONValue: Codable, Sendable, Equatable { case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue]) }
// plus `subscript(key: String) -> JSONValue?` and `var string: String?`
public struct HookEvent: Sendable, Equatable {
    public let agent: AgentKind, name: String, payload: JSONValue
    public init(agent: AgentKind, json: Data) throws(HookEventError)   // .notAnObject, .missingName
    public var isPermissionRequest: Bool
    public var sessionID: String?   // session_id or conversationId
    public var cwd: String?
}
public enum HookDecision: Sendable, Equatable { case allow, deny(message: String?), deferToAgent }
public enum HookReply {
    public static func output(agent: AgentKind, isPermissionRequest: Bool, decision: HookDecision) -> String?
}
```

- [ ] **Step 1: Failing tests for events.** `hook_event_name` (Claude Code, Codex) and `hookEventName` (Antigravity) both give `name`. `isPermissionRequest` is true only for `PermissionRequest` (Claude Code, Codex) and `PreToolUse` (Antigravity). `[]`, `""` and `{}` throw.
- [ ] **Step 2: Failing tests for replies**, comparing parsed JSON:

| Agent | Decision | Output |
|---|---|---|
| claude, codex | `.allow` | `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}` |
| claude, codex | `.deny("no")` | the same with `{"behavior":"deny","message":"no"}` |
| claude, codex | `.deny(nil)` | `message` is `Denied in Agent Island` |
| claude, codex | `.deferToAgent` | `nil` |
| antigravity | `.allow` | `{"decision":"auto_approve"}` |
| antigravity | `.deny("no")` | `{"decision":"deny","reason":"no"}` |
| antigravity | `.deferToAgent` | `{"decision":"force_ask"}` |
| any | any, `isPermissionRequest: false` | `nil` |

- [ ] **Step 3:** `swift test --package-path Core` → fails to compile (types missing).
- [ ] **Step 4: Implement**, then `swift test --package-path Core` → all pass.
- [ ] **Step 5: Commit** `Add core package with hook events and replies`.

### Task 2: Wire messages

**Files:** create `Wire.swift`; test `WireTests.swift`.

**Produces:**

```swift
public struct Origin: Codable, Sendable, Equatable { public var termProgram: String?, bundleIdentifier: String?, parentPIDs: [Int32] }
public struct BridgeMessage: Codable, Sendable, Equatable { public let v: Int, id: UUID, agent: AgentKind, event: String, needsReply: Bool, payload: JSONValue, origin: Origin }
public enum AppMessage: Sendable, Equatable { case accepted(id: UUID), decision(id: UUID, HookDecision) }  // Codable as in architecture.md §2
public enum Wire {
    public static let version = 1
    public static let maxLineBytes = 16 * 1024 * 1024
    public static func encode(_ message: some Encodable) throws -> Data      // one line, trailing \n
    public static func decode<T: Decodable>(_ type: T.Type, from line: Data) throws -> T   // throws when v != 1
}
```

- [ ] **Step 1: Failing tests:** both messages survive encode → decode; a payload with newlines and emoji still encodes to exactly one line; `v: 2` throws; an unknown `decision` string throws (it must never read as allow).
- [ ] **Step 2:** run → fails. **Step 3: Implement**; run → passes.
- [ ] **Step 4: Commit** `Add bridge protocol messages`.

### Task 3: The bridge and its fail-safe paths

**Files:** create `UnixSocket.swift`, `BridgeRunner.swift`, `Core/Sources/island-hook/main.swift`; test `BridgeTests.swift`.

**Consumes:** Tasks 1–2. **Produces:** the program `island-hook --agent claude|codex|antigravity [--socket <path>] [--deadline <seconds>]`. Defaults: socket `~/Library/Application Support/AgentIsland/island.sock`, deadline 590 s (hooks are installed with a 600 s timeout). Also:

```swift
enum UnixSocket {   // every call takes an absolute deadline and throws .timedOut past it; SIGPIPE is ignored
    static func connect(path: String, deadline: ContinuousClock.Instant) throws -> FileDescriptor
    static func write(_ data: Data, to: FileDescriptor, deadline: ContinuousClock.Instant) throws
    static func readLine(from: FileDescriptor, maxBytes: Int, deadline: ContinuousClock.Instant) throws -> Data?   // nil at EOF
}
```

Time limits inside the deadline: reading stdin 5 s; status events 0.3 s in total; permission requests: connect, send and `accepted` 2 s together, then wait for the decision until the deadline.

- [ ] **Step 1: Failing tests that start the real program** (found at `Core/.build/debug/island-hook` relative to `#filePath`) against a small scripted listener. "Fail-safe" means exit 0 and empty stdout for claude and codex, exit 0 and `{"decision":"force_ask"}` for antigravity. Parameterized over all three agents:

| Situation | Expected |
|---|---|
| no socket file | fail-safe, under 1 s |
| socket file left by a dead app | fail-safe, under 1 s |
| listener never reads or answers | fail-safe in 2–3 s |
| `accepted`, then silence, `--deadline 3` | fail-safe in 3–4 s |
| `accepted`, then connection closed | fail-safe |
| `accepted`, then garbage; wrong id; unknown decision; a 17 MB line | fail-safe |
| decision `defer`, also without `accepted` before it | fail-safe |
| `accepted`, then `allow` / `deny` | the exact reply from Task 1 |
| stdin is not JSON, empty, or never closed | fail-safe, under 6 s |
| status event (`Stop`), listener never reads | exit 0, **empty stdout for all three agents**, under 1 s |

- [ ] **Step 2: One more test:** unknown or missing `--agent` → exit 0, `{"decision":"force_ask"}` (Claude Code and Codex treat it as an invalid answer and show their prompt; Antigravity needs it).
- [ ] **Step 3:** run → fails. **Step 4: Implement**; `main.swift` only reads stdin, calls `BridgeRunner`, writes once and exits 0. Origin: `TERM_PROGRAM`, `__CFBundleIdentifier`, up to 8 parent PIDs through `proc_pidinfo`.
- [ ] **Step 5:** `swift test --package-path Core` → passes; the suite runs in parallel and stays under a minute.
- [ ] **Step 6: Commit** `Add the hook bridge with fail-safe paths`.

### Task 4: Socket server

**Files:** create `IslandServer.swift`; test `IslandServerTests.swift`.

**Produces:**

```swift
public struct BridgeConnection: Sendable, Identifiable {
    public let id: UUID
    public func accept()
    public func reply(_ decision: HookDecision)   // sends and closes; later calls do nothing
}
public enum ServerEvent: Sendable { case message(BridgeMessage, BridgeConnection), closed(BridgeConnection.ID) }
public final class IslandServer: Sendable {
    public init(socketPath: String)
    public func start() throws(ServerError) -> AsyncStream<ServerEvent>   // .alreadyRunning, .pathTooLong, .system(Int32)
    public func stop()   // closes every connection and removes the socket file
}
```

- [ ] **Step 1: Failing tests, using the real bridge program as the client:**
  - allow and deny reach the bridge and come out as the agent's JSON;
  - two identical requests at once, answered allow and deny in reverse order → each bridge prints its own answer;
  - killing a waiting bridge gives `.closed` with its connection id within 1 s;
  - `stop()` makes waiting bridges take the fail-safe path;
  - a leftover socket file is replaced; a second server on a live socket throws `.alreadyRunning` and the first keeps working;
  - the folder is `0700`, the socket `0600`;
  - a client that sends garbage or half a line and disconnects does not affect the others.
- [ ] **Step 2:** run → fails. **Step 3: Implement** on one private `DispatchQueue`, away from the main thread. **Step 4:** run → passes.
- [ ] **Step 5: Commit** `Add the socket server`.

### Task 5: Requests and the queue

**Files:** create `PermissionRequest.swift`, `RequestQueue.swift`; tests `PermissionRequestTests.swift`, `RequestQueueTests.swift`.

**Produces:**

```swift
public struct PermissionRequest: Sendable, Equatable, Identifiable {
    public let id: UUID            // the connection id
    public let agent: AgentKind, project: String, title: String, detail: String, detailLineCount: Int
    public init?(message: BridgeMessage, connectionID: UUID)   // nil: not a yes/no request, the caller defers
}
@MainActor @Observable public final class RequestQueue {
    public init(armDelay: Duration = .milliseconds(500), now: @escaping () -> ContinuousClock.Instant = { .now })
    public private(set) var items: [PermissionRequest]
    public var current: PermissionRequest? { get }
    public func enqueue(_ request: PermissionRequest, reply: @escaping (HookDecision) -> Void)
    @discardableResult public func answer(_ id: UUID, _ decision: HookDecision) -> Bool
    public func withdraw(_ id: UUID)
    public func deferAll()
}
```

- [ ] **Step 1: Failing tests for what is shown:**

| Tool | `title` | `detail` |
|---|---|---|
| `Bash`, `run_command` | `Run a command` | `command` / `CommandLine` |
| `Edit`, `Write`, `NotebookEdit`, `write_file`, `edit_file` | `Edit a file` | path, relative to `cwd` when inside it |
| `apply_patch` | `Edit files` | the patch text |
| `WebFetch` | `Open a page` | `url` |
| `mcp__github__create_issue` | `Use github · create_issue` | the arguments as JSON |
| anything else | `Use <tool name>` | the arguments as JSON |
| `AskUserQuestion`, `ExitPlanMode`, or no tool name | — | `init?` returns `nil` |

  `project` is the last component of `cwd`, or the agent's name without one. In `detail`, control characters except newline and tab, bidirectional controls (U+061C, U+200E–F, U+202A–E, U+2066–9) and zero-width characters (U+200B, U+2060, U+FEFF) appear as `⟨U+202E⟩`; emoji with U+200D stay intact. A 200-line command keeps its full text and `detailLineCount == 200`.
- [ ] **Step 2: Failing tests for the queue**, with a manual clock:
  - first in, first shown; answering calls that request's `reply` exactly once and moves on;
  - `.allow` and `.deny` within 500 ms of a request becoming `current` return `false` and send nothing; `.deferToAgent` works at once;
  - the 500 ms start again when the next request takes its place;
  - `withdraw` removes a request, current or not, without calling `reply`; answering it afterwards returns `false`;
  - `deferAll` answers everything with `.deferToAgent`.
- [ ] **Step 3:** run → fails. **Step 4: Implement**; run → passes.
- [ ] **Step 5: Commit** `Add permission requests and their queue`.

### Task 6: App shell

**Files:** create `project.yml`, `App/AgentIslandApp.swift`, `App/MenuBarItem.swift`; modify `.gitignore` (add `*.xcodeproj`, `App/Info.plist`), `README.md` (how to build).

**Consumes:** `IslandServer`, `RequestQueue`. **Produces:** `AgentIsland.app` with the bridge at `Contents/Helpers/island-hook`; `@MainActor final class AppModel { let queue: RequestQueue; let server: IslandServer }`.

- [ ] **Step 1:** `project.yml`: app target `AgentIsland` (bundle id `app.agentisland.AgentIsland`, `LSUIElement`, hardened runtime, ad-hoc signing) and tool target `island-hook` built from `Core/Sources/island-hook`, embedded with `copy: {destination: wrapper, subpath: Contents/Helpers}` and `codeSign: true`.
- [ ] **Step 2:** `AppModel` reads the server's events: a permission request is queued and accepted from the main actor; `init?` returning `nil` → `reply(.deferToAgent)`; `.closed` → `withdraw`; status events are ignored for now. `.alreadyRunning` → this copy quits silently. Quit → `deferAll()`, `stop()`.
- [ ] **Step 3:** `MenuBarItem`: a template bat silhouette drawn as a path, wings folded with nothing waiting and spread when something is; menu with "Nothing waiting" / "N waiting" and Quit.
- [ ] **Step 4: Verify:**
  `xcodegen generate && xcodebuild -project AgentIsland.xcodeproj -scheme AgentIsland build SYMROOT="$PWD/build"` → `BUILD SUCCEEDED`;
  `codesign --verify --deep --strict build/Debug/AgentIsland.app` → no output;
  launch it: icon in the menu bar, nothing in the Dock; launching it again adds no second icon; after `kill -9` it starts normally.
- [ ] **Step 5: Commit** `Add the app shell with a menu bar icon`.

### Task 7: The panel

**Files:** create `App/Panel/NotchPanel.swift`, `PanelController.swift`, `RequestView.swift`; modify `App/AgentIslandApp.swift`.

Values: width 540; bottom corners 32; black background; padding 40 / 20 / 18 (top clears the notch, sides, bottom); detail in SF Mono 13 on `#1c1c1e`, radius 10, padding 10 × 12, scrolls above 160 pt and then shows "N lines"; buttons 40 high, radius 12: Deny `#2c2c2e` with white text, Allow white with black semibold text; "Needs permission" badge `#FF9F0A` on 14 % of itself; "1 of 3" when several wait; "Answer in agent window" as a small text button.

- [ ] **Step 1:** `NotchPanel`: borderless, non-activating, never key, window level 2147483631, on all Spaces and over full-screen apps, transparent outside the shape and letting clicks through there, first click works without activating the app.
- [ ] **Step 2:** `PanelController`: the screen with a notch if there is one, otherwise the main screen just below the menu bar; appears with `.spring(duration: 0.45, bounce: 0.2)`, goes with `.spring(duration: 0.3, bounce: 0)`, growing from the notch as one shape; a cross-fade under Reduce Motion. The full motion design is milestone 2.
- [ ] **Step 3:** buttons call `queue.answer`; they look dimmed until the 500 ms have passed.
- [ ] **Step 4: Verify by hand**, sending sample events through the built bridge: one request, three at once, a 200-line command, a cancelled request; over a full-screen app, on a second display, with Alcove collapsed and expanded; the text field you type in keeps focus throughout; nothing shows on the lock screen.
- [ ] **Step 5: Commit** `Add the request panel`.

### Task 8: Real agents

**Files:** modify `docs/checks.md`, `docs/architecture.md` where reality differs, `README.md`.

- [ ] **Step 1:** in a test folder outside the repository, set project-level `PermissionRequest` hooks for Claude Code and Codex with the built bridge and `timeout: 600`.
- [ ] **Step 2: For each agent, in the CLI and in its desktop app:** allow runs the command; deny blocks it and the agent sees the message; "Answer in agent window" shows the agent's prompt; quitting the app with a request open does the same; Esc in the agent closes the panel.
- [ ] **Step 3: Confirm the assumptions the plan made from documentation:** Claude Code fires `PermissionRequest` for `AskUserQuestion` and `ExitPlanMode`, and deferring shows its own question; it shows no prompt of its own while the hook is waiting.
- [ ] **Step 4:** write the results into `docs/checks.md` (conclusions only). **Step 5: Commit** `Record milestone 1 checks with real agents`.
