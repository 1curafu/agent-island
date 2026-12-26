# Agent Island — implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

_Written 2026-12-23. Milestones 1 and 2 are done; the first part of milestone 3 was planned on 2026-12-26. Each later part gets its own detailed tasks here when the previous one works._

**Goal:** a macOS app that shows coding-agent permission requests at the top of the screen and sends the answer back.

**Architecture:** agents call a small bridge program as a hook; the bridge talks to the app over a Unix socket and prints the answer in the agent's format. All logic that can go wrong expensively lives in a Swift package with tests; the app is a thin AppKit/SwiftUI shell around it.

**Tech stack:** Swift 6, SwiftUI + AppKit, Swift Testing, XcodeGen (developer tool only). No runtime dependencies.

**Spec:** `docs/design.md`, `docs/architecture.md`; facts about the agents in `docs/checks.md`.

## Milestones

| # | Result you can use | Main parts |
|---|---|---|
| **1. A real request, answered** | Claude Code and Codex in a test folder ask, a panel appears at the top, Allow / Deny works | core package, bridge with every fail-safe path, socket server, queue, plain panel, menu bar icon |
| **2. The panel as designed** | It looks and moves like the mockups | shape morph with the wing edge, the eyes' flight and moods, three display modes, Alcove, hotkeys, hold-to-allow for dangerous commands, diffs, "Don't ask again" (Claude Code), quiet mode, Reduce Motion |
| **3. Who is doing what** | Overview of all sessions, "done" notifications, word when an agent asks you something in plain text, a click opens the agent's window | session store, our own menu, overview, notifications, window focus |
| **4. Set up without a terminal** | "Connect agents" adds and removes hooks safely; settings; Antigravity | hook installer, our own settings window with the live panel, close ≠ quit, launch at login, Antigravity |
| **5. Release** | A signed app others can install, then the website | Live Activities for PROLED Macs, app icon, Developer ID and notarization, distribution choice, and everything around the app (list below) |

Decisions already made for later milestones, so nothing in milestone 1 blocks them:

- **Bridge location (4).** Configs point to a copy at `~/Library/Application Support/AgentIsland/bin/island-hook`, refreshed at launch, not to a path inside the app bundle: moving or updating the app then breaks no config and does not make Codex ask for trust again.
- **"Don't ask again" (2).** Offered only for a `permission_suggestions` entry of type `addRules` with `behavior: allow`, never for `setMode` or `addDirectories`. A checkbox under the explanation quotes the rule, and Allow then reads "Always allow"; a shell rule without `ruleContent` (the whole tool) is not offered.
- **Quiet mode (2).** Uses the existing `defer` message when the agent's app comes to the front, so nothing changes in the protocol. A full-screen app counts only while it keeps the display awake itself (a film, a presentation, a call).
- **Bridge checks the app's signature (5).** Needs the Developer ID.
- **Menu (3) and settings window (4)** are drawn by us, see `docs/design.md`; keyboard and VoiceOver support are part of the task, not a later polish. Until then the icon has a plain `NSMenu`.
- **Status events (3).** Installed with `"async": true` for Claude Code and Codex, so they never slow the agent down.
- **An agent asks you something (3).** A wish of the owner, 2026-12-26: in an automatic mode hardly any permission request comes, but agents still stop with a question in plain words, a choice, or a wish to use the computer. The panel then says who asks and what, in amber, and a click opens the agent's window. What the documentation of 2026-12-26 offers, each to be tried on the stand before it is built:

  | | Claude Code | Codex | Antigravity |
  |---|---|---|---|
  | A question in the last message | `Stop` has `last_assistant_message` | the same | `Stop` has only `transcriptPath`, in a format that is not described |
  | A question with choices | `AskUserQuestion` reaches `PreToolUse` and `PermissionRequest`, also in auto mode, and a hook can answer it (tried, see `checks.md`) | nothing for `request_user_input` | perhaps `PreToolUse` for `ask_question`; it cannot be answered |
  | Access to an app for computer use | not described; perhaps `PreToolUse` for the tool that asks | asked in its own window, no hook described | not mentioned |
  | Going on with your answer | `Stop`: `decision: block` with the answer as `reason`, only while the hook waits | the same | `decision: continue` with `reason` |

  - Planned in detail below, "Milestone 3, part 1".
  - The text can hold anything: it is shown, not kept, and a notification does not quote it.
- **Antigravity (4).** The `PreToolUse` matcher lists only tools that change something (`run_command`, `write_file`, `edit_file`, `call_mcp_tool`, `mcp_.*`, `browser_.*`); reading files never involves us. A missing or crashed bridge counts as "allow" there, so the hook command itself needs a shell fallback that prints `force_ask`.
- **Languages.** Strings go through a String Catalog; English first, Russian in milestone 4.

**A complete product, not only an app (5).** The owner wants the repository to look and work like a finished product:

- **README as the product page:** the app icon, badges for the checks, the version and the license, the product video at the top (from 1.0.0 on), screenshots, what the app does in one sentence, how to install it, which agents work, why it never allows anything by itself, what stays on the Mac. The build instructions move to `CONTRIBUTING.md`.
- **Product video,** 20 to 40 seconds, made once the app is at 1.0.0 (the owner, 2026-12-24), so that it shows the finished panel. The panel and its motion are recorded from the real app, not redrawn: a request arrives, is answered with a key, a dangerous one is held. Titles, camera moves and sound around the recording are made in After Effects or with Cinetic (the owner, 2026-12-26; before that HyperFrames was planned); ffmpeg cuts it and makes the light version for the README. To try first: a recording does not show the camera housing, so the notch has to be drawn in. An MP4 for the website. Demo project and commands only, nothing private in the picture.
- **Semantic versioning:** in use since 0.1.0, see `releasing.md`.
- **Checks on every pull request, CodeQL and Dependabot:** in use since 2026-12-26, see `releasing.md`. The repository is public since that day.
- **The usual files:** `CONTRIBUTING.md`, `SECURITY.md` and the templates for issues and pull requests are there, and `LICENSE`: GPL-3.0, chosen on 2026-12-26.
- **A signed and notarized app in a DMG,** built by GitHub from the tag, with the section of the changelog as the text of the release.
- **Updates and installation:** how the app updates itself, and Homebrew. To decide together with distribution.

## Global constraints

- Minimum macOS 14; Swift 6 language mode; no App Sandbox; no third-party runtime dependencies.
- No failure path may produce an "allow". Claude Code and Codex: exit 0 with empty stdout. Antigravity: exit 0 with `{"decision":"force_ask"}`.
- The bridge prints only for a permission request (or when it cannot tell what it was given: then the fail-safe reply), in a single write, and always exits 0.
- A dangerous request is never allowed by a single press, click or key (from milestone 2 on).
- The bridge takes options from its arguments only, never from environment variables: a project can set the agent's environment.
- Code, comments and commits in English. No home paths, user names, session ids or real transcripts in the repository; test fixtures are written by hand.
- Commands below assume `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

## Review focus

1. **The request ends elsewhere** (Esc in the terminal, agent killed) while the panel is open → the panel closes and a late click answers nothing. Tasks 4, 5.
2. **The app is running but frozen** → the agent shows its own prompt within about 2 s instead of hanging for ten minutes. Task 3.
3. **A click meant for another window** lands on Allow as the panel appears or the next request slides in → ignored. Task 5.
4. **Text that hides what it is** (right-to-left override, zero-width or control characters, 200 lines; in the command or in the agent's description of it) → shown escaped, with its line count; the description never stands in for the command. Task 5.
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
App/Eyes.swift                      the pair of eyes and the menu bar glyph as SwiftUI shapes
App/Panel/NotchPanel.swift          the window
App/Panel/TopSpace.swift            the layer above Alcove (private API, optional)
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

- [x] **Step 1: Failing tests for events.** `hook_event_name` (Claude Code, Codex) and `hookEventName` (Antigravity) both give `name`. `isPermissionRequest` is true only for `PermissionRequest` (Claude Code, Codex) and `PreToolUse` (Antigravity). `[]`, `""` and `{}` throw.
- [x] **Step 2: Failing tests for replies**, comparing parsed JSON:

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

- [x] **Step 3:** `swift test --package-path Core` → fails to compile (types missing).
- [x] **Step 4: Implement**, then `swift test --package-path Core` → all pass.
- [x] **Step 5: Commit** `Add core package with hook events and replies`.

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

- [x] **Step 1: Failing tests:** both messages survive encode → decode; a payload with newlines and emoji still encodes to exactly one line; `v: 2` throws; an unknown `decision` string throws (it must never read as allow).
- [x] **Step 2:** run → fails. **Step 3: Implement**; run → passes.
- [x] **Step 4: Commit** `Add bridge protocol messages`.

### Task 3: The bridge and its fail-safe paths

**Files:** create `UnixSocket.swift`, `BridgeRunner.swift`, `Core/Sources/island-hook/main.swift`; test `BridgeTests.swift`.

**Consumes:** Tasks 1–2. **Produces:** the program `island-hook --agent claude|codex|antigravity [--socket <path>] [--deadline <seconds>]`. Defaults: socket `~/Library/Application Support/AgentIsland/island.sock`, deadline 570 s (hooks are installed with a 600 s timeout). Also:

```swift
enum UnixSocket {   // every call takes an absolute deadline and throws .timedOut past it; SIGPIPE is ignored
    static func connect(path: String, deadline: ContinuousClock.Instant) throws -> FileDescriptor
    static func write(_ data: Data, to: FileDescriptor, deadline: ContinuousClock.Instant) throws
    static func readLine(from: FileDescriptor, maxBytes: Int, deadline: ContinuousClock.Instant) throws -> Data?   // nil at EOF
}
```

Time limits inside the deadline: reading stdin 5 s; status events 0.3 s in total; permission requests: connect, send and `accepted` 2 s together, then wait for the decision until the deadline.

- [x] **Step 1: Failing tests that start the real program** (found at `Core/.build/debug/island-hook` relative to `#filePath`) against a small scripted listener. "Fail-safe" means exit 0 and empty stdout for claude and codex, exit 0 and `{"decision":"force_ask"}` for antigravity. Parameterized over all three agents:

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

- [x] **Step 2: One more test:** unknown or missing `--agent` → exit 0, `{"decision":"force_ask"}` (Claude Code and Codex treat it as an invalid answer and show their prompt; Antigravity needs it).
- [x] **Step 3:** run → fails. **Step 4: Implement**; `main.swift` only reads stdin, calls `BridgeRunner`, writes once and exits 0. Origin: `TERM_PROGRAM`, `__CFBundleIdentifier`, up to 8 parent PIDs through `proc_pidinfo`.
- [x] **Step 5:** `swift test --package-path Core` → passes; the suite runs in parallel and stays under a minute.
- [x] **Step 6: First look at real agents:** in a test folder outside the repository, point Claude Code and Codex at the built bridge with no app running → each shows its own prompt at once. If not, stop: everything after this task depends on it.
- [x] **Step 7: Commit** `Add the hook bridge with fail-safe paths`.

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

- [x] **Step 1: Failing tests, using the real bridge program as the client:**
  - allow and deny reach the bridge and come out as the agent's JSON;
  - two identical requests at once, answered allow and deny in reverse order → each bridge prints its own answer;
  - killing a waiting bridge gives `.closed` with its connection id within 1 s;
  - `stop()` makes waiting bridges take the fail-safe path;
  - a leftover socket file is replaced; a second server on a live socket throws `.alreadyRunning` and the first keeps working;
  - the folder is `0700`, the socket `0600`;
  - a client that sends garbage or half a line and disconnects does not affect the others.
- [x] **Step 2:** run → fails. **Step 3: Implement** on one private `DispatchQueue`, away from the main thread. **Step 4:** run → passes.
- [x] **Step 5: Commit** `Add the socket server`.

### Task 5: Requests and the queue

**Files:** create `PermissionRequest.swift`, `RequestQueue.swift`; tests `PermissionRequestTests.swift`, `RequestQueueTests.swift`.

**Produces:**

```swift
public struct PermissionRequest: Sendable, Equatable, Identifiable {
    public let id: UUID            // the connection id
    public let agent: AgentKind, project: String
    public let headline: String    // what is being decided: the command, path or address
    public let body: String?       // longer content below it
    public let note: String        // one line of explanation
    static func length(of: [String]) -> Length   // .lines or .characters, for text that scrolls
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
    public var isPaused: Bool      // the screen is locked
}
```

- [x] **Step 1: Failing tests for what is shown:**

| Tool | `headline` | `body` | `note` |
|---|---|---|---|
| `Bash`, `run_command` | `command` / `CommandLine` | — | `description` if there is one, else `Run a command` |
| `Edit`, `Write`, `NotebookEdit`, `write_file`, `edit_file` | path, relative to `cwd` when inside it | old and new text as `- ` / `+ ` lines | `Edit a file` |
| `apply_patch` | `Patch` | the patch text | `Edit files` |
| `WebFetch` | `url` | — | `Open a page` |
| `mcp__github__create_issue` | `github · create_issue` | the arguments as JSON | `Use a connected tool` |
| anything else | the tool name | the arguments as JSON | `Use a tool` |
| `AskUserQuestion`, `ExitPlanMode`, or no tool name | `init?` returns `nil` | | |

  Fields are chosen by agent and tool. Every argument not known to be harmless (sandbox switched off, background, another folder) is listed in `body`, so nothing that changes the outcome is hidden. Text over 100,000 bytes returns `nil`.

  `project` is the last component of `cwd`, or the agent's name without one. `note` is always one line: newlines become spaces, 120 characters at most. A command with an empty or missing text gets the headline `(empty command)`, whatever its description says. In every field, control characters except newline and tab, bidirectional controls (U+061C, U+200E–F, U+202A–E, U+2066–9) and zero-width characters (U+200B, U+2060, U+FEFF) appear as `⟨U+202E⟩`; emoji with U+200D stay intact. So do blanks that only look like a space (U+00A0, U+3000 and the like), because a shell does not treat them as one; in `note` they become spaces. After three combining marks in a row, further ones are spelled out. A 200-line command keeps its full text and `lineCount == 200`.
- [x] **Step 2: Failing tests for the queue**, with a manual clock:
  - first in, first shown; answering calls that request's `reply` exactly once and moves on;
  - `.allow` and `.deny` within 500 ms of a request becoming `current` return `false` and send nothing; `.deferToAgent` works at once;
  - the 500 ms start again when the next request takes its place;
  - `withdraw` removes a request, current or not, without calling `reply`; answering it afterwards returns `false`;
  - while `isPaused`, `.allow` and `.deny` return `false`; the 500 ms start again when the pause ends;
  - `deferAll` answers everything with `.deferToAgent`.
- [x] **Step 3:** run → fails. **Step 4: Implement**; run → passes.
- [x] **Step 5: Commit** `Add permission requests and their queue`.

### Task 6: App shell

**Files:** create `project.yml`, `App/AgentIslandApp.swift`, `App/MenuBarItem.swift`, `App/Eyes.swift`; modify `.gitignore` (add `*.xcodeproj`, `App/Info.plist`), `README.md` (how to build).

**Consumes:** `IslandServer`, `RequestQueue`. **Produces:** `AgentIsland.app` with the bridge at `Contents/Helpers/island-hook`; `@MainActor final class AppModel { let queue: RequestQueue; let server: IslandServer }`.

- [x] **Step 1:** `project.yml`: app target `AgentIsland` (bundle id `app.agentisland.AgentIsland`, `LSUIElement`, hardened runtime, ad-hoc signing) and tool target `island-hook` built from `Core/Sources/island-hook`, embedded with `copy: {destination: wrapper, subpath: Contents/Helpers}` and `codeSign: true`.
- [x] **Step 2:** `AppModel` reads the server's events: a permission request is queued and accepted from the main actor; `init?` returning `nil` → `reply(.deferToAgent)`; `.closed` → `withdraw`; status events are ignored for now. `.alreadyRunning` → this copy quits silently. Quit → `deferAll()`, `stop()`.
- [x] **Step 3:** `Eyes(state:height:)`: a pair of eyes with states closed, open, waiting (amber, 12 % larger) and squinting, nothing around them. `MenuBarItem` draws the panel in small as a template image 17 pt high: an outline with closed eyes when nothing waits, filled with the eyes cut out when something does; menu with "Nothing waiting" / "N waiting" and Quit. Shapes:

  ```text
  eyes       box 44 × 24; ellipses at (7.8, 12) and (36.2, 12), radii 7.6 × 12
             closed      M0.8 9 q7 8 14 0      M29.2 9 q7 8 14 0       line 3.4, round caps
             squinting   M0.8 16 q7 -10 14 0   M29.2 16 q7 -10 14 0
  menu bar   box 26 × 17
             outline     rounded rect 22.4 × 13.4 at (1.8, 1.8), radius 4.6, line 1.6; eyes at (8.5, 8.5) and (17.5, 8.5), radii 1.8 × 3.1
             waiting     rounded rect 24 × 15 at (1, 1), radius 5.2, filled; eyes cut out, radii 2.5 × 4.4
             done        outline with M9.3 8.7 l2.7 2.7 l4.9 -5.2, line 1.9
  ```

- [x] **Step 4: Verify:**
  `xcodegen generate && xcodebuild -project AgentIsland.xcodeproj -scheme AgentIsland build SYMROOT="$PWD/build"` → `BUILD SUCCEEDED`;
  `codesign --verify --deep --strict build/Debug/AgentIsland.app` → no output;
  launch it: icon in the menu bar, nothing in the Dock; launching it again adds no second icon; after `kill -9` it starts normally.
- [x] **Step 5: Commit** `Add the app shell with a menu bar icon`.

### Task 7: The panel

**Files:** create `App/Panel/NotchPanel.swift`, `TopSpace.swift`, `PanelController.swift`, `RequestView.swift`; modify `App/AgentIslandApp.swift`.

Values (the reasons are in `docs/design.md`):

- **Shape:** width 480, or the notch plus 100 on each side if that is more; bottom corners 34; black. Notch size from `safeAreaInsets.top` and `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` of the panel's screen. Without a notch: 8 pt below the menu bar, all corners 32, top row 38.
- **Top row**, as high as the notch, padding 26: the agent on the left, 13 semibold white; the project on the right, 13 in `#A6A6A6`. Both are cut with "…" before they reach the camera; nothing goes under it.
- **Content:** `Eyes` in the waiting state, 22 pt high, at x 27, 20 below the top row. Text column from x 85 to 26 from the right edge, 14 below the top row, 18 above the buttons: headline in SF Mono 17/24 medium, white, up to 3 lines, longer ones at 13 in a box that scrolls above 160 pt and shows "N lines"; note 13.5 in `#A6A6A6`; "2 more" in amber at the right end of the note line when others wait. `body` is a full-width strip in SF Mono 13 with the same scrolling, no box around it.
- **Buttons:** 50 high, 8 from the panel's edges, gap 6, corners 12, and 26 at the panel's two bottom corners: the icon of the agent's app, 58 wide ("Answer in …" as tooltip and accessibility label; a window symbol when the app is unknown), then Deny `#262626` with white text and Allow white with black text, equal width, 15 semibold.

- [x] **Step 1:** `NotchPanel`: borderless, non-activating, never key, window level 2147483631, on all Spaces and over full-screen apps, transparent outside the shape and letting clicks through there, first click works without activating the app. `TopSpace`: while Alcove runs, a space with absolute level 401 as in `docs/checks.md`; functions found with `dlsym`, the level read back, any failure → an ordinary window. Do this step first and look at it next to Alcove, collapsed and expanded, before building the rest.
- [x] **Step 1a: Lock screen:** on `com.apple.screenIsLocked` the panel leaves the screen and the queue is paused; on `com.apple.screenIsUnlocked` the request comes back.
- [x] **Step 2:** `PanelController`: the screen with a notch if there is one, otherwise the main screen just below the menu bar; appears with `.spring(duration: 0.4, bounce: 0.16)`, goes with `.spring(duration: 0.32, bounce: 0)`, growing from the notch as one shape; a cross-fade under Reduce Motion. The full motion design is milestone 2.
- [x] **Step 3:** buttons call `queue.answer`; they look dimmed until the 500 ms have passed.
- [x] **Step 4: Verify by hand,** sending sample events through the built bridge: one request, three at once, a 200-line command, a cancelled request; at the default and at the largest and smallest display scale, with nothing under the camera; over a full-screen app, on a second display, with Alcove collapsed and expanded; the text field you type in keeps focus throughout; nothing shows on the lock screen.
- [x] **Step 5: Commit** `Add the request panel`.

### Task 8: Real agents

**Files:** modify `docs/checks.md`, `docs/architecture.md` where reality differs, `README.md`.

- [x] **Step 1:** in a test folder outside the repository, set project-level `PermissionRequest` hooks for Claude Code and Codex with the built bridge and `timeout: 600`.
- [x] **Step 2: For each agent, in the CLI and in its desktop app:** allow runs the command; deny blocks it and the agent sees the message; "Answer in agent window" shows the agent's prompt; quitting the app with a request open does the same; Esc in the agent closes the panel (these two in the CLIs only).
- [x] **Step 3: Confirm the assumptions the plan made from documentation:** Claude Code fires `PermissionRequest` for `AskUserQuestion` and `ExitPlanMode`, and deferring shows its own question; the CLI shows no prompt of its own while the hook is waiting. In the desktop apps the hook may run next to the app's own prompt: answering in either place closes the other.
- [x] **Step 4:** write the results into `docs/checks.md` (conclusions only). **Step 5: Commit** `Record milestone 1 checks with real agents`.

### Changed while building

- The half second before Allow and Deny react starts when the panel has drawn the request (`RequestQueue.didShow`), not when it arrives.
- `RequestQueue.settle(by:)`: Claude Code leaves the hook waiting when it is answered in the terminal, so its later events take the request off the panel. The step above that expected no prompt in the terminal was wrong for Claude Code.
- An edit shows its old and new text, and arguments that change what a command does are listed: nothing an approval covers is hidden.
- A long command allowed in the terminal stays on the panel until it ends. To solve in milestone 2.
- Every line is drawn left to right (`String.leftToRight`): Hebrew or Arabic letters would otherwise turn the text around them and a command could read as another one. The price: words in these scripts appear letter by letter from the left, as in many terminals.
- A gap of more than 80 blanks or 5 line breaks shows as `⟨1500 blank characters⟩`, so that it cannot push the rest out of sight.
- "N lines" counts only the text that scrolls, and gives way to "N characters" when a line is longer than 120.
- "Answer in the agent's window" waits for the half second too: hit by accident, it would bring another app to the front.
- A lock notification is believed at once and checked with the system after 10 seconds, because any program can post it.
- The step from the server to the queue is in `RequestQueue.handle(_:)`, where `EndToEndTests` cover it together with the real bridge.

## Milestone 2: the panel as designed

**Goal:** the panel looks and moves like the mockups, can be answered from the keyboard, and makes a dangerous request harder to allow than a harmless one.

**Branches:** one per task, merged into `main` when it works (see `releasing.md`). After every task the app can be used as it is; after the last one 0.2.0 is released.

**Order.** Task 1 is small and removes what is annoying today. Tasks 2 and 3 come next because everything later is drawn inside that shape. Danger (4) comes before keys (5) and "Don't ask again" (6): a key has to be held for a dangerous command, and a rule must not cover one. Diffs (7) depend on nothing. The display modes (8) decide where something may stay on screen, which the two tasks about not being seen (9, 10) need. Real agents come last (11).

### Decided before this milestone

With the owner, 2026-12-24:

- **Full screen** is quiet only while the full-screen app itself keeps the display awake. Over an editor, a terminal or a page with text the panel appears as usual.
- **Edits are dangerous** when the file later runs by itself or gives the agent more rights (shell profiles, keys, agent settings, git hooks). Other files, also outside the project, take one press.

Choices of this plan:

- **Our own springs instead of SwiftUI's.** The wing depends on how fast the edge moves, and SwiftUI does not tell. The motion is a value type in the core package, so it can be tested without a screen.
- **"Allowed in the terminal" is read from the session's transcript.** No hook event says it, but Claude Code writes a `call-started` line there half a second after the answer (see `checks.md`). Watching its child processes would work too and needs far more guessing.
- **The queue enforces the hold, not the button.** A mistake in a view then cannot allow a dangerous request.
- **The bridge picks the rule, not the app.** The app sends only the number of the suggestion; the bridge checks it against the request it holds, so nothing wider can slip in.
- **Line numbers come from the bridge.** It runs inside the agent's terminal and may read the project. The app would make macOS ask for access to Documents or Desktop.
- **Keys follow the letter, not its place:** on a German layout Y is where Z is on a US one.

### Left out, and why

| What | Where it goes |
|---|---|
| The system Dynamic Island (PROLED) | Milestone 5: needs the widget extension, a Developer ID and a Mac we do not have. Until then such a Mac gets the panel or the pill |
| Do Not Disturb noticed by itself | Milestone 5: macOS tells only apps with an entitlement that needs a developer account (see `checks.md`). Until then quiet mode has a switch in the menu |
| Open eyes and a number while agents work; the icon's "working" and "done" | Milestone 3: needs the list of sessions |
| Sound, a reminder after some minutes, hold time, own keys, keys always shown, eyes that do not follow the pointer, own list of dangerous commands | Milestone 4, with the settings window. The values are constants until then. Changing the shortcuts is a wish of the owner: not to be dropped |
| Open at login | Milestone 4, a switch in General; until then the app is opened by hand after a restart. A wish of the owner too: not to be dropped |
| The permission for notifications is asked for when quiet mode is first switched on, or by the first film | Milestone 4 asks while the agents are connected, so that a film is never the first moment |
| A slow web page or connected tool allowed in the terminal | Stays on the panel until it ends: Claude Code writes `call-started` for commands that can change something, but not for these |
| What a script, a make target or an npm script does inside | One press, like today: the panel judges the command it shows, not the files behind it. The red colour is a help, not a guarantee |
| `Write` over an existing file compared with the old content | The note says that the whole file is replaced; the agents use edits for small changes |

### Not certain yet

Each is looked at first in its task, before anything is built on it. None of the fallbacks allows anything.

| Assumption | Seen so far | If it is wrong |
|---|---|---|
| The transcript names a started command within a second (1) | CLI: yes, timed once. Claude Desktop: the line is there, not timed | Milestone 1's behaviour: the request leaves when the command ends |
| ⌃⌥ can be read without a permission, and letting go of ⌃ or ⌥ first ends a hold (5) | Yes, with real keys. The letter's key cannot: an app in the background is told that it is up | Keys always shown on the buttons; no hold by key, only by mouse |
| The bridge may read a project in Documents without a question from macOS (7) | Not tried | No line numbers |
| The system says itself that the screen saver runs (9) | Yes, by private API that only reads | A report counts for 10 s |
| A full-screen film, show or call keeps the display awake under its own name (10) | Yes for films in Safari, Chrome and QuickTime. A Keynote show and a call were not tried | Quiet mode by the switch alone |
| The wing, the shadow and the blur hold 120 Hz (2) | Not tried | The shadow goes first, then the blur |

### Review focus

1. **A rule that allows more than it says** (`git *`, a whole MCP server, an exact command with `*` in it, which Claude Code reads as a pattern) → not offered. Task 6.
2. **A dangerous command in disguise** (`env rm`, `bash -c "…"`, `$TOOL x`, `RM x`, line 150 of a script) → held, and the warning names it. Task 4.
3. **A key or button still held down** when the request changes, closes or the screen locks → allows nothing; the next request needs a press of its own. Tasks 4, 5.
4. **A request nobody sees** (quiet mode, screen saver, no display) while Codex shows nothing in its terminal → the owner is told, or the agent asks itself. Tasks 9, 10.
5. **Two equal requests at once,** one allowed on the panel and one in the terminal → each leaves with its own call. Task 1.

### Files (milestone 2)

```text
Core/Sources/IslandCore/
  TranscriptWatch.swift    new  "this call has started", from the session's transcript
  PanelMotion.swift        new  springs, wing, outline
  ShellWords.swift         new  a command line → the programs it runs
  Danger.swift             new  the rules and what they find
  Programs.swift           new  which programs do what: the tables for the rules
  DatabaseText.swift       new  commands and files in the text for a database
  Shortcut.swift           new  letter → key on the current layout
  LastingRule.swift        new  which suggestion "Don't ask again" may use
  FileFacts.swift          new  what the bridge knows about an edited file
  Diff.swift               new  old and new text, or a patch → lines
  DisplayMode.swift        new  screen and running apps → shape, and what may stay
  Quiet.swift              new  whether the panel may come out by itself
  SessionState.swift       new  whether anybody can see the screen
App/
  Hotkeys.swift            new  the three keys, only while a request is on screen
  NotchApps.swift          new  is Alcove running
  QuietMode.swift          new  switch, full screen, notification
  Panel/PanelAnimator.swift new runs PanelMotion on the display's clock
  Panel/HoldButton.swift   new
  Panel/DiffView.swift     new
```

### Task 1: Allowed in the terminal, gone from the panel

**You will see:** "Yes" in Claude Code's own window takes a long command off the panel at once, not when the command ends.

**Files:** create `TranscriptWatch.swift`; modify `RequestQueue.swift`, `PermissionRequest.swift`, `App/AppModel.swift`; tests `TranscriptWatchTests.swift`, `RequestQueueTests.swift`.

**Produces:**

```swift
public struct StartedCall: Sendable, Equatable {
    public let session: String, callID: String, tool: String, input: JSONValue
    public init?(line: Data)   // {"type":"call-started","sessionId":…,"toolUseId":…,"name":…,"input":…}, nil for anything else
}
public final class TranscriptWatch: Sendable {   // reports only what is written after it was created
    public init?(path: String, onStart: @escaping @Sendable (StartedCall) -> Void)   // nil: not a regular file
    public func stop()
}
extension RequestQueue { public func started(_ call: StartedCall) }
extension PermissionRequest { public var transcriptPath: String? { get } }   // Claude Code only
```

`AppModel` keeps one watch per transcript while a request from it waits. The format is Claude Code's own and may change; then everything works as in milestone 1.

- [x] **Step 1: Failing tests for the watch,** on a temporary file: a line written in two halves gives one call; other lines, garbage and what was there before give none; a missing file, a folder and a FIFO give `nil` without blocking; a line over 16 MB is skipped; truncating or replacing the file does not crash.
- [x] **Step 2: Failing tests for the queue:**

| Situation | Expected |
|---|---|
| the call of a waiting request starts | `.deferToAgent`, once |
| same tool with another input, or another session | stays |
| A allowed on the panel, B equal and waiting; A starts, then ends (`PostToolUse`) | B stays |
| A allowed in the terminal and started, B equal and waiting; A ends | B stays |
| A allowed on the panel but never ran; `Interrupt` or `UserPromptSubmit` of the session; B equal, allowed in the terminal | B leaves |
| A allowed in the terminal, its end arrives before its start is noticed; B equal and waiting | B stays |
| a request of a subagent (`agent_id`) | not matched with the main transcript, leaves with its `PostToolUse` as before |

  Calls are told apart by `tool_use_id`, which `PostToolUse` carries and `PermissionRequest` does not.
- [x] **Step 3:** run → fails. **Step 4: Implement** with a dispatch source for file changes; run → passes.
- [ ] **Step 5: By hand,** Claude Code CLI (done) and Claude Desktop (open) with a 30-second command allowed there: gone within 1 s, and the command keeps running. Add `Interrupt` and `UserPromptSubmit` to the hooks listed in `checks.md`.
- [ ] **Step 6: Commit** `Notice commands allowed in the terminal at once`.

### Task 2: One shape that moves

**You will see:** the panel grows out of the notch as one shape, its lower edge opens into a bat's wing while it moves and is straight when it stops.

**Files:** create `PanelMotion.swift`, `App/Panel/PanelAnimator.swift`; modify `PanelView.swift`, `PanelController.swift`, `PanelGeometry.swift`, `RequestView.swift`; test `PanelMotionTests.swift`.

**Produces:**

```swift
public struct EyesPlace: Sendable, Equatable { public var x, y, height: Double }
public struct PanelMotion: Sendable, Equatable {
    public struct Target: Sendable, Equatable { public var size: CGSize, eyes: EyesPlace, stripHeight: Double, notchWidth: Double?, isOpen: Bool }
    public init(at target: Target)
    public var target: Target
    public var size: CGSize { get }, eyes: EyesPlace { get }, eyeStretch: Double { get }, wing: Double { get }, isSettled: Bool { get }
    public mutating func advance(by seconds: Double)      // the exact solution, so any step gives the same movement
    public func outline(flared: Bool) -> CGPath           // from the middle of the upper edge, y down
}
enum PanelForm: Equatable { case hidden, strip(StripMark), open }   // StripMark: .check, .cross, .count(Int); comes with the first strip, in Task 3
```

Values:

| | At the notch | Below the menu bar |
|---|---|---|
| hidden | exactly the notch, the eyes 16 high, 17 from its left edge | the pill, faded out |
| strip | the notch plus 46 on each side; eyes 16 high, 17 from the left | 92 × 34; eyes 14 high, 18 from the left |
| open | the size of the content; eyes 22 high at x 27, 20 below the top row | the same |
| lower corners, with p = (height − strip) / 130 from 0 to 1 | 12 + 22 p | 17 + 15 p, all four |
| upper edge | widens into the screen's edge by 6 + 6 p | — |

Springs (response / damping): opening 0.4 / 0.84, closing 0.32 / 1, eyes across 0.46 / 0.8, eyes down 0.46 / 0.74, eye height 0.4 / 0.9. Wing: four scallops between the lower corners, depth 0.014 × the speed of the edge in pt/s, from −8 to 20 and at most 0.4 of a hollow's width. Content: 10 pt down, blur 4 → 0 over 0.32 s, top row and command after 60 ms, explanation after 90, buttons after 190 (0.24 s); it leaves in 110 ms. Shadow of the open panel: black 34 %, 22 wide, 10 down.

- [x] **Step 1: Failing tests:** after 1.5 s the motion is settled exactly at its target; settled, `wing` is 0 and the box of the outline without the flare is the size; opening to 640 pt never leaves −8…20; a new target halfway changes neither position nor speed at that moment; one step of 1/60 s and two of 1/120 s end within 0.5 pt; a pause of 2 s ends settled; no size gives a NaN.
- [x] **Step 2:** run → fails. **Step 3: Implement** the motion; run → passes.
- [x] **Step 4:** `PanelAnimator` on `NSScreen.displayLink`, stopped when settled. Only the shape, its clip and the eyes read the motion; the request is laid out once, not on every frame.
- [x] **Step 5: Reduce Motion:** the motion jumps to its target, content cross-fades in 0.16 s, no wing. **Reduce Transparency:** no blur.
- [x] **Step 6: By hand,** at the notch and as a pill: open, close, close while opening, three requests in a row with different heights, a 95 KB command; Instruments shows no dropped frame at 120 Hz; a click beside a rounded corner reaches the window below. Tune the timings with the owner, at a fifth of the speed too, and write them into `design.md`. Seen and approved by the owner; Instruments is left for Task 11.
- [x] **Step 7: Commit** `Move the panel as one shape with a wing`.

### Task 3: The eyes

**You will see:** the eyes light up in the notch, fly down to the command, glance at it and look at you; after the answer they nod or shake, with a check or a cross beside the camera.

**Files:** create `App/Panel/PanelGaze.swift`; modify `App/Eyes.swift`, `PanelView.swift`, `PanelController.swift`, `PanelGeometry.swift`, `App/MenuBarItem.swift`.

**Consumes:** `eyes` and `eyeStretch` from Task 2. **Produces:** `Eyes(look:gaze:gesture:height:)`, where a gesture has a kind (`.nod`, `.shake`) and an id, so that the same one can be played twice; `PanelForm` (`.hidden`, `.strip`, `.open`); `PanelModel.outcome: Outcome?` (`request`, `isAllowed`).

- [x] **Step 1: Flight:** one pair of eyes for strip and panel, placed by the motion, stretched along the way by at most 14 %. Glance: 4/24 of their height towards the command at 260 ms, back at 900.
- [x] **Step 2: Life:** a blink every 3 to 7 s, each pair on its own clock; on the open panel they follow the pointer by up to 3.2 across and 3.4 down (of 24), full at 70 pt. Mouse monitors run only while the panel is open.
- [x] **Step 3: The answer:** `outcome` is set only when the queue has taken the answer. Allowed: squint and nod (5 pt down, 0.46 s). Denied: white and shake (6 pt). The last request closes into the strip with a check or a cross for 1.5 s; with another one waiting the panel stays open and the eyes react for 0.7 s. A request that ends elsewhere closes without a mark.
- [x] **Step 4: Menu bar icon:** the outline fills up from below in 0.2 s when somebody waits, and empties again.
- [x] **Step 5:** a light haptic tap when a request appears and when it is answered. VoiceOver announces agent, command and explanation, because the panel never takes the keyboard.
- [x] **Step 6:** under Reduce Motion no flight, blink, nod or shake: only the state changes.
- [x] **Step 7: By hand:** allow, deny, "answer there", Esc in the agent, a new request while the check is still shown; two requests in a row. Done on the stand with synthetic presses; the haptic tap, VoiceOver and the icon are for a person, at the latest in Task 11. **Step 8: Commit** `Bring the eyes to life`.

### Task 4: Dangerous requests

**You will see:** `rm -rf` in red with our own warning, a white Deny, and an Allow that has to be held for 0.9 s.

**Files:** create `ShellWords.swift`, `Danger.swift`, `App/Panel/HoldButton.swift`; modify `PermissionRequest.swift`, `RequestQueue.swift`, `VisibleText.swift`, `RequestView.swift`, `PanelController.swift`; tests `DangerTests.swift`, `RequestQueueTests.swift`.

**Produces:**

```swift
public struct Danger: Sendable, Equatable {
    public enum Reason: Sendable, CaseIterable {
        case deletes, discards, publishes, administrator, rights, wipesDisk, runsUnseen, unknownProgram, specialFile
    }
    public let reason: Reason
    public let parts: [Range<String.Index>]   // of `headline`, drawn red; all of it when the place is not known
    public let excerpt: String                // the words that were found, at most 60 characters
    public let isInBody: Bool                 // a file of a patch, which the headline does not show
}
extension Danger.Reason { public var warning: String { get } }
extension PermissionRequest { public let danger: Danger? }
extension RequestQueue {
    public var holdTime: Duration { get }          // 0.9 s
    public func startHold(_ id: UUID) -> Bool      // only the request on screen, only after the half second
    public func endHold()
    public func confirm(_ id: UUID) -> Bool        // VoiceOver: the second press, 0.9 to 10 s after the first, allows
}
```

`answer(_:.allow)` returns `false` for a dangerous request unless its hold has lasted `holdTime`.

Rules, with the warning in place of the agent's explanation, followed by `excerpt` when the red part is out of sight:

| Found | Warning |
|---|---|
| `rm`, `unlink`, `shred`, `find … -delete`, `git clean`, a file deleted by a patch, `gh repo delete` | Deletes for good, past the Trash |
| `git reset --hard`, `git checkout -- file`, `git restore`, `git stash drop` | Throws away changes that are not committed |
| `git push`, `gh pr merge`, `gh release create`, `npm publish` | Sends commits or a release to the server |
| `sudo`, `doas`, `su` | Runs with administrator rights |
| `chmod`, `chown` | Changes who may open or run files |
| `dd`, `mkfs*`, `newfs*`, `diskutil` with erase or partition | Can wipe a disk |
| a shell or interpreter that reads from a pipe or `<(…)` | Runs a script nobody has looked at |
| a program named only by a variable or another command | Hides which program runs |
| an edit of, or a command that writes to, a special file | Changes a file that runs by itself or gives agents more rights |

Special files: `.zshrc`, `.zshenv`, `.zprofile`, `.zlogin`, `.zlogout`, `.bashrc`, `.bash_profile`, `.bash_login`, `.bash_logout`, `.profile`, `.envrc`, `.gitconfig`, `.mcp.json`, `.claude.json`; everything in `.ssh`, `.config/fish`, `.config/git`, `.git/hooks`, `.husky`, `.claude/hooks`, `.claude/plugins`, `.codex/rules`, `.gemini`, `Library/LaunchAgents`, `Library/LaunchDaemons`, `/etc`, and in our own `Application Support/AgentIsland`; `.git/config`, `.claude/settings*.json`, `.codex/config.toml`, `.codex/hooks.json`, `.agents/hooks.json`. Names are compared without regard to case, after `~`, `.` and `..` are resolved.

- [x] **Step 1: Failing tests for commands:**

| Held | One press |
|---|---|
| `rm -rf build` · `cd x && rm y` · `a; rm y` · `if t; then rm x; fi` · `( rm x )` | `npm run rm-cache` · `echo "rm"` · `ls rm/` · `git log --grep=rm` |
| `/bin/rm x` · `\rm x` · `r"m" x` · `RM x` · `A=1 rm x` · `env -i rm x` · `timeout 5 rm x` · `ls \| xargs rm` | `git stash push` · `git commit -m "push"` · `git pull` · `git reset file` |
| `echo $(rm x)` · `` echo "`rm x`" `` · `bash -c 'rm x'` · `eval "rm x"` · `ssh host 'rm x'` · `python3 -c "…'rm x'…"` | `bash build.sh` · `python3 a.py` · `curl x \| jq .` |
| `find . -delete` · `find . -exec rm {} +` · `git -C ../x push` · `git -c a=b push --force` | `find . -name x` |
| `curl x \| sh` · `wget -qO- x \| sudo bash` · `bash <(curl x)` · `base64 -d x \| sh` | `cat ~/.zshrc` |
| `$TOOL x` · `$(which x) y` · `echo x >> ~/.zshrc` · `tee .git/hooks/pre-commit` | `S=/usr/bin/simctl; $S list` · `$VENV/bin/python a.py` |
| `cat <<E \| sh` with `rm x` inside | `cat > notes.md <<E` with `rm x` inside |
| an open quote or more than 8 levels, with a listed word anywhere | the same without one |

- [x] **Step 2: Failing tests for the rest:** edits of `~/.zshrc`, `.claude/settings.local.json`, `x/../.git/hooks/a`, and a Codex patch that touches one among ten files are held; `src/a.swift` and `../other/a.swift` are not. The agent's description never changes the result. `parts` point at the right words of a headline with escaped characters. A command of 100,000 characters is judged in 15 to 140 ms in a release build, however it is built; the test only finds what gets out of hand.
- [x] **Step 3: Failing tests for the hold,** with a manual clock: `.allow` without a hold → `false`, nothing sent; after 0.89 s → `false`; after 0.9 s → allowed; `endHold`, a new current request, a pause or a withdrawal in between → the hold starts from zero; `startHold` in the first half second → `false`; `confirm` once, twice within 0.9 s, or twice 11 s apart → `false`. `.deny` and `.deferToAgent` need no hold.
- [x] **Step 4:** run → fails. **Step 5: Implement**; run → passes.
- [x] **Step 6: The view:** Deny white with black text; Allow 1.5 times as wide, `#3B130D`, filling from the left with `#D93A24`, text `#FFD2C9` "Hold to allow"; empties in 0.16 s; leaving the button ends the hold. The fill stays under Reduce Motion, because it is information.
- [x] **Step 7: By hand,** also with VoiceOver. Done on the stand with synthetic presses and through the accessibility tree; a finger on the trackpad and VoiceOver itself are for a person. **Step 8: Commit** `Make dangerous requests harder to allow`.

### Task 5: Keys

**You will see:** ⌃⌥Y allows, ⌃⌥N denies, without leaving the window you type in. Holding ⌃⌥ shows the keys on the buttons.

**Files:** create `Shortcut.swift`, `App/Hotkeys.swift`; modify `PanelController.swift`, `RequestView.swift`; test `ShortcutTests.swift`.

**Produces:**

```swift
public struct Shortcut: Sendable, Equatable {                  // always with ⌃⌥ in this milestone
    public static let allow, deny, always: Shortcut            // y, n, a
    public let letter: Character
    public func keyCode(layout: String? = nil) -> UInt32?      // an input source id; nil: the current one
}
@MainActor final class Hotkeys { init(onPress: @escaping (Shortcut) -> Void, onRelease: @escaping (Shortcut) -> Void); func set(_ active: [Shortcut]) }
```

- [ ] **Step 0: Look first:** does `CGEventSource.flagsState` show ⌃⌥ held in another app, and does the release event come when ⌃ is let go before Y?
- [ ] **Step 1: Failing tests:** Y is key 16 on `com.apple.keylayout.US` and 6 on `com.apple.keylayout.German`; a layout without Latin letters falls back to the last one that has them.
- [ ] **Step 2: Implement** with `RegisterEventHotKey` (no permission needed): registered when a request is on screen, removed when it is gone, renewed when the layout changes. ⌃⌥A only while a rule is offered (Task 6). A key that another app holds is not shown on its button.
- [ ] **Step 3:** the keys call the same queue functions as the buttons. For a dangerous request ⌃⌥Y starts the hold, and letting go of any of the three keys ends it: while held, the modifiers are checked as well.
- [ ] **Step 4: Hints** at 55 % beside the label, 13 pt, sliding in over 0.22 s while ⌃⌥ is down (`CGEventSource.flagsState`, asked every 50 ms while the panel is open).
- [ ] **Step 5: By hand,** while typing in a terminal, an editor and a password field, with a US, a German and a Cyrillic layout: the answer goes through and no letter is typed; two quick presses answer one request; with no request on screen the keys reach the app in front; over a full-screen app; nothing on the lock screen.
- [ ] **Step 6: Commit** `Answer from the keyboard`.

### Task 6: "Don't ask again"

**You will see:** a checkbox that quotes Claude Code's own rule. Ticked, Allow reads "Always allow", and the same command is not asked again.

**Files:** create `LastingRule.swift`; modify `Danger.swift`, `HookReply.swift`, `Wire.swift`, `BridgeRunner.swift`, `RequestQueue.swift`, `PermissionRequest.swift`, `RequestView.swift`; tests `LastingRuleTests.swift`, `HookReplyTests.swift`, `WireTests.swift`, `BridgeTests.swift`.

**Produces:**

```swift
extension Danger { static func couldFollow(prefix: String) -> Bool }   // a command that starts like this could be dangerous
public struct LastingRule: Sendable, Equatable {
    public let index: Int, text: String, isForSession: Bool
    static func offered(agent: AgentKind, payload: JSONValue, danger: Danger?) -> LastingRule?
}
public enum HookDecision { case allow, allowAlways(rule: Int), deny(message: String?), deferToAgent }
public enum HookReply { public static func output(for event: HookEvent, decision: HookDecision) -> String? }
// on the wire: {"type":"decision","decision":"allow","rule":0}
```

- [ ] **Step 1: Failing tests for what is offered:**

| Suggestion | Offered |
|---|---|
| `addRules`, `allow`, `localSettings` or `session`, `Bash` with `touch x` for a `Bash` request | yes, `touch x` |
| two or three such rules in one entry | yes, all quoted; none if one of them fails |
| `npm run build *` | yes |
| `npm run *`, `npm run:*` | no: `npm run env` starts any program |
| `git *`, `bash:*`, `npx *`, `*` (could start a dangerous command or any program) | no |
| `*` anywhere but as a last word of its own: `cat src/*`, `a * b` | no |
| `mcp__github__create_issue` without content, for this very tool | yes, `github · create_issue` |
| `mcp__github`, `mcp__github__*`; another tool than the one asking | no |
| `Bash`, `Edit`, `Write`, `WebFetch` without content | no |
| `behavior` `deny` or `ask`; `setMode`, `addDirectories`, `replaceRules`, `removeRules` | no |
| `userSettings`, `projectSettings` | no |
| text over 120 characters; wrong types; a dangerous request; Codex; Antigravity | no |

- [ ] **Step 2: Failing tests for the way back,** through the real bridge: `rule: 0` prints `allow` with `updatedPermissions` holding exactly that entry of the request, unchanged. A number that is out of range, negative, not whole, or points to an entry that is not offered, and any number for Codex → fail-safe. Plain `allow` never carries `updatedPermissions`.
- [ ] **Step 3:** `.allowAlways` obeys the half second, the pause and `running` like `.allow`; tests for each.
- [ ] **Step 4:** run → fails. **Step 5: Implement**; run → passes.
- [ ] **Step 6: The view:** box 17 × 17, radius 5, line `#6F6F6F`, amber with a black check when ticked, "Don't ask again about `…`" ("in this session" where it is one) in 13.5 `#DADADA`, 12 below the note; never ticked beforehand. ⌃⌥A ticks it.
- [ ] **Step 7: By hand** with Claude Code in the CLI and in Claude Desktop: the project's `settings.local.json` gains exactly the quoted rule, the same command runs without asking, a different one asks. **Step 8: Commit** `Offer Claude Code's own rule as "Don't ask again"`.

### Task 7: Diffs

**You will see:** an edit as red and green lines with line numbers instead of plain − and + text.

**Files:** create `FileFacts.swift`, `Diff.swift`, `App/Panel/DiffView.swift`; modify `Wire.swift`, `BridgeRunner.swift`, `PermissionRequest.swift`, `Danger.swift`, `RequestView.swift`; tests `DiffTests.swift`, `BridgeTests.swift`, `PermissionRequestTests.swift`.

**Produces:**

```swift
public struct FileFacts: Codable, Sendable, Equatable { public let path: String, realPath: String?, exists: Bool, line: Int?, matches: Int? }
// BridgeMessage gains `files: [FileFacts]?`
public struct DiffLine: Sendable, Equatable {
    public enum Kind: Sendable { case same, removed, added, fold, file }
    public let kind: Kind, number: Int?, text: String
}
public enum Diff {
    public static func lines(old: String, new: String, from line: Int?) -> [DiffLine]
    public static func lines(patch: String, facts: [FileFacts]) -> [DiffLine]
}
// PermissionRequest.body: String? becomes content: Content?, enum Content { case text(String), diff([DiffLine], rest: String?) }
```

- [x] **Step 0: Look first:** a bridge started by an agent in a terminal and in Claude Desktop opens a file in a project under Documents; macOS must not ask. Seen from Claude Desktop; from a terminal it is part of Step 7.
- [x] **Step 1: Failing tests for the diff:** `same` and `removed` lines together (with the folded ones) are the old text, `same` and `added` the new one, for 200 random pairs; unchanged runs are folded beyond 3 lines around a change, as "12 unchanged lines"; lines that differ only in blanks at the end or in `\r` say so; a missing last newline shows; over 2,000 lines there is no matching, all old lines come first; hidden characters are spelled out as everywhere. A Codex patch keeps every line, file headers included; one that cannot be read is shown as plain text.
- [x] **Step 2: Failing tests for the bridge:** the first line of `old_string`, and how often it occurs with `replace_all`; at most 2 MB per file, 50 files and 200 ms in all, regular files only; a FIFO, a folder, a missing or unreadable file → no facts, and the request goes out in time all the same.
- [x] **Step 3: Failing test:** a link that leads to a special file is dangerous like the file itself.
- [x] **Step 4:** run → fails. **Step 5: Implement**; run → passes.
- [x] **Step 6: The view:** full width, SF Mono 12.5, rows 22 high; number and sign end at x 71, text starts at 85; removed `#FFA294` on red 17 %, added `#93E3B0` on green 15 %, unchanged `#A6A6A6`. Long lines wrap. Above 160 pt it scrolls, with the count as before. Note: "Replaces the whole file" or "Creates a file" for `Write`, "3 places" with `replace_all`.
- [x] **Step 7: By hand** with real edits of Claude Code and Codex: numbers match the file in an editor; a project in Documents raises no question from macOS. Done with Claude Code; Codex comes with Task 11. **Step 8: Commit** `Show edits as diffs`.

### Task 8: Every screen, and Alcove

**You will see:** with Alcove nothing of ours stays at the notch; without it the strip or the pill is there when it has something to say. Alcove started in the middle of a request no longer covers it.

**Files:** create `DisplayMode.swift`, `App/NotchApps.swift`; modify `PanelController.swift`, `PanelGeometry.swift`, `TopSpace.swift`; test `DisplayModeTests.swift`.

**Produces:**

```swift
public struct DisplayMode: Sendable, Equatable {
    public enum Shape: Sendable { case notch, pill }
    public let shape: Shape
    public let mayRest: Bool     // a strip or pill may stay without an open request
    public let mustRise: Bool    // into the space above Alcove
    public static let notchApps: Set<String>    // com.henrikruscon.Alcove; others once their bundle id has been read from the app itself
    public static func resolve(hasNotch: Bool, running: Set<String>) -> DisplayMode
}
```

- [x] **Step 1: Failing tests** for the four combinations. With a notch app only the answer's check or cross is shown for its 1.5 s, on top of Alcove, and then nothing.
- [x] **Step 2: Implement.** The mode is resolved again when displays change and when an app starts or quits (the list of running apps of `NSWorkspace`: its notifications leave out apps without a Dock icon), also while the panel is open: it rises or comes down at once.
- [x] **Step 3: By hand:** start and quit Alcove with a request open, collapsed and expanded; the same without Alcove, on the notch and on the monitor; the check mark above Alcove, with the owner: keep it or drop it. It stays: it says that the answer was taken.
- [x] **Step 4: Commit** `Follow displays and Alcove while a request is open`.

### Task 9: When nobody can see the panel

**You will see:** nothing on top of the screen saver; the app starts with the lid closed and no monitor.

**Files:** create `SessionState.swift`; modify `LockWatch.swift`, `App/ScreenLock.swift`, `PanelController.swift`, `RequestQueue.swift`, `AppModel.swift`; tests `LockWatchTests.swift`, `SessionStateTests.swift`, `RequestQueueTests.swift`.

**Produces:** `SessionState.isAway(session: [String: Any]?, displayIsAsleep: Bool, saverIsRunning: @autoclosure () -> Bool) -> Bool`; `RequestQueue.hasDisplay: Bool`.

- [x] **Step 1: Find the signal:** with the owner, start the screen saver without a lock and write down what the system itself says while it runs (processes, windows at the saver's level). `com.apple.screensaver.didstart` alone is not enough: any program can post it. If there is no such signal, a report of the saver counts for 10 s, as a report of a lock does. Found: `SACScreenSaverIsRunning` in the private `login.framework`. Added: a display that is asleep counts as well, because the click that wakes it could hit "Allow" where the lock comes later.
- [x] **Step 2: Failing tests:** locked, no session, another user's session in front (`kCGSSessionOnConsoleKey` is false) or the saver running → away, and while away `.allow` and `.deny` return `false`; the half second starts again afterwards. Without a display every request, waiting or new, is handed back at once: Codex shows nothing in its terminal while a hook waits.
- [x] **Step 3:** run → fails. **Step 4: Implement**, with the session notifications of `NSWorkspace`; `PanelController` starts without a screen and shows itself when one appears.
- [x] **Step 5: By hand:** saver with a request open and arriving; switch to another user and back; start with no display (virtual displays of the test stand). Switching users could not be tried: the Mac has one account.
- [x] **Step 6: Commit** `Hold requests back while nobody can see them`.

### Task 10: Quiet mode

**You will see:** "Quiet mode" in the menu. During a film, a presentation or a call in full screen the panel stays away by itself and a notification tells you who waits.

**Files:** create `Quiet.swift`, `App/QuietMode.swift`, `App/Reminder.swift`; modify `RequestQueue.swift`, `PanelController.swift`, `MenuBarItem.swift`, `AgentApp.swift`; tests `QuietTests.swift`, `RequestQueueTests.swift`.

**Produces:**

```swift
public enum Quiet: Sendable, Equatable {
    case manual, fullScreen
    /// `holders`: processes that keep the display awake, with their parents.
    public static func reason(isSwitchedOn: Bool, fullScreenApp: Int32?, holders: [[Int32]]) -> Quiet?
}
extension RequestQueue {
    public var isQuiet: Bool
    public var onScreen: PermissionRequest? { get }     // `current`, unless paused or held back
    public func open()                                  // you asked to see it; until the queue is empty
    public func handBack(where: (PermissionRequest) -> Bool)
}
```

- [x] **Step 0: Look first:** which process keeps the display awake for a full-screen video in Safari and Chrome, a QuickTime film, a Keynote show and a call.
- [x] **Step 1: Failing tests:** switched on → quiet; full screen alone → not; full screen and the app itself (or its helper) keeps the display awake → quiet; `caffeinate` or another app keeps it awake → not. In the queue: held back, `.allow` and `.deny` return `false`; `open()` and the end of quiet mode show it, with a new half second; `handBack` answers with `.deferToAgent` only; nothing in quiet mode ever allows.
- [x] **Step 2:** run → fails. **Step 3: Implement**; run → passes.
- [x] **Step 4: Signals.** Full screen on the panel's display: the type of its current space (`CGSCopyManagedDisplaySpaces`, private, only read, looked up at run time like `TopSpace`; missing → never quiet by itself). Public window lists cannot tell it from a large window on a notch display. What keeps the display awake: `IOPMCopyAssertionsByProcess`. Asked when a request arrives, when the space changes, and every 2 s while one is held back.
- [x] **Step 5: What you see:** the icon fills up; where the mode lets it rest, the strip shows amber eyes and the number, and a click opens the request; the menu has "Quiet mode" with a check mark (kept in `UserDefaults`) and "Show request". One notification per request: "Claude Code is waiting" and the project, never the command, and no Allow in it; a click opens the panel. Permission for notifications is asked for when quiet mode first needs it; if it is refused, the icon and the strip remain. A held back request still goes back to the agent after ten minutes, like every other.
- [x] **Step 6: Hand over,** only in quiet mode: when the app the agent runs in comes to the front, or is in front already, its requests go back to it.
- [x] **Step 7: By hand:** full-screen video in Safari and Chrome, a QuickTime film, a Keynote show, a call; Zed and a terminal in full screen (not quiet); the switch; a click on the notification, the strip and the menu; Codex and Claude Code after the hand-over; notifications refused.
- [x] **Step 8: Commit** `Add quiet mode`.

### Task 11: Real agents, and the record

**Files:** modify `docs/checks.md`, `docs/design.md`, `docs/architecture.md`, `README.md`.

- [x] **Step 1:** Claude Code and Codex, in the CLI and in their desktop apps: allow, deny, hold, keys, a diff, "Don't ask again" (Claude Code), quiet mode, quitting the app with a request held back. Done in the CLI for both; in the desktop apps, which use the same hook, allow, deny and hold.
- [x] **Step 2:** the milestone 1 checks that the new window may have changed: a real mouse, a click beside the panel, focus stays where it was, full screen, lock, a monitor plugged in and out, the display scales, with and without Alcove. Done on the stand, and on a trackpad by the owner.
- [x] **Step 3:** Reduce Motion, Reduce Transparency, VoiceOver, light and dark desktop. VoiceOver only through its interface, with VoiceOver off.
- [ ] **Step 4:** a day of normal work with the owner; timings and the list of dangerous commands adjusted afterwards. Goes on with 0.2.0, released before it by the owner's wish; what it shows becomes 0.2.1 or part of 0.3.0.
- [x] **Review:** the whole milestone looked at by fresh eyes, see `docs/checks.md`.
- [x] **Step 5:** results into `docs/checks.md` (conclusions only), "Changed while building" here. **Step 6: Commit** `Record milestone 2 checks`.

### Changed while building milestone 2

- One branch per task instead of one for the milestone, and from 2026-12-26 on `develop` (see `releasing.md`).
- The shadow is a window of its own: drawn in the panel's window it took clicks up to 35 pt around it.
- A hold counts only while it is watched. When the app was busy for more than 0.2 s it has to begin again, because letting go could have been missed.
- The hold by key follows what macOS reports about the shortcut. Asking for the key itself does not work for an app in the background.
- What cannot be read or followed is held: programs that only become known while the command runs, files whose path can be read in two ways, code in PowerShell.
- "Don't ask again" is offered from a list of harmless commands. A list of dangerous ones had gaps three times.
- A sleeping display counts as nobody being there, like the lock and the screen saver. After a minute of that, Codex asks in its own window.
- Quiet mode sends one notification for each request and asks for the permission when it is switched on.
- For texts given to a database client it does not matter which client reads them: whatever starts a program in one of them counts in all. What somebody hides on purpose in variables of `psql` may still take one press.

## Milestone 3, part 1: an agent asks you something

> Carried out by one agent in one session (superpowers:executing-plans), with one independent review at the end. Branch `feature/agent-questions` from `develop`.

**Goal:** when an agent stops with a question, offers choices, shows a plan or wants to use an app, the panel says so, also in an automatic mode, and a question with choices is answered right there.

**Spec:** `design.md`, item 4 and "Questions" under "How it looks"; what agents send: `checks.md`, "Before milestone 3".

### Decided before this part

The owner, 2026-12-26: questions of agents before the overview; a panel with answers, not eyes alone; drawn like the rest of the panel, choices as rows without boxes.

- **Two kinds.** A *choice* (`AskUserQuestion` of Claude Code) is a request like any other: the hook waits and the answer goes back over it. A *notice* is everything that can only be answered in the agent's window: a question in the last message, a plan, access for computer use, a choice the panel cannot show. Nothing waits for our answer to a notice, so it can never allow anything.
- **An answer is not an "allow".** `HookDecision.answer(picks)` carries only numbers, like the rule of "Don't ask again". The bridge puts together the answer from the request it holds, only for `AskUserQuestion`, and prints nothing when the numbers do not fit. The queue refuses Allow and Deny for a choice, and an answer for anything else.
- **What the panel cannot show whole goes to the window:** options with a `preview`, two options or questions that look alike, more than 4 questions or 6 options, labels over 200 and texts over 1,000 characters.
- **Permissions first.** A new permission request goes before choices that wait, also before the one on screen: an agent that may not go on is worse off. Notices come when nothing else is open.
- **A question in words** is found in the last paragraph of `last_assistant_message`, or in the one before a list that ends the message: the last sentence with a question mark, outside of code and addresses. The bridge sends the last 4,000 characters of the message and only for `Stop`.
- **A notice appears after a moment** (0.7 s, for computer use 1.5 s): a third of the requests for access are answered at once, and an agent started by a script ends right after its last message.
- **It stays open for 10 s,** longer while the pointer is on it, then it goes back into the eyes. With the agent's app in front it does not open at all. The eyes stay until you answer, the session ends or goes on, or its app has been in front for 20 s while somebody was at the Mac.
- **In quiet mode** a notice does not open; the eyes, the icon and a notification tell of it, as with a request.

### Left out, and why

- **Answering a question in words on the panel.** It would need the agent's `Stop` hook to wait, and the agent would look busy all that time.
- **Questions without a question mark** ("tell me when"). An agent that has finished gets a sign of its own in the next part, together with the list of sessions.
- **The right tab or session in the agent's app.** The app comes to the front, as with a request; the exact window is a part of its own.
- **Choices of Codex and questions of Antigravity:** no hook tells of the first, the second is not connected yet.

### Review focus

1. **An answer that nobody chose:** a click meant for another window, a row that slides under the pointer, two rows that look alike. → half a second, and again when the panel moves or another question comes; such questions go to the window.
2. **The question is answered in the agent's window** while the panel is open → it closes, and a late click answers nothing.
3. **A permission request comes** while a choice is half answered → it goes first, and what was ticked is still there afterwards.
4. **Text that hides what it is** in a question, a label or a description → spelled out like everywhere else.
5. **The eyes stay amber for something long done** → every end that agents report ends the notice, and being in the app does too.

### Task 1: The answer to a choice, from the panel to the agent

Files: create `Core/Sources/IslandCore/Choice.swift`, `ChoiceTests.swift`; change `HookReply.swift`, `Wire.swift` and their tests.

Interfaces:
- `struct Choice { let questions: [Question] }`, `Question { text, options: [Option], allowsSeveral: Bool }`, `Option { label, note: String? }`: safe to display. `init?(_ input: JSONValue?)`, `func accepts(_ picks: [[Int]]) -> Bool` (one list for each question, ascending, in range, exactly one unless `allowsSeveral`, never empty), `static func input(_ input: JSONValue?, answeredWith picks: [[Int]]) -> JSONValue?`.
- `HookDecision.answer([[Int]])`, `allows` is false for it. On the wire: `"decision":"answer","picks":[[0],[1,2]]`.

- [x] Tests first: one and several questions, several choices joined with ", ", the rest of the input unchanged; `nil` for a preview, look-alikes, wrong counts and every pick that does not fit; the bridge prints nothing for an answer to another tool, another agent or another event; an app message with broken picks does not decode. Then the code, then commit.

### Task 2: Choices in the queue

Files: `PermissionRequest.swift`, `RequestQueue.swift` and their tests.

Interfaces: `PermissionRequest.choice: Choice?`; `HookDecision.answer` through `RequestQueue.answer`.

- [x] Tests first: a choice becomes a request, its first question is the headline, no danger, no lasting rule; Allow, Deny and a wrong pick are refused, the right one is taken once and only half a second after it was shown; a permission request goes before waiting choices, choices keep their order; `PostToolUse` of the same questions (with `answers` in it) and `PostToolBatch` settle it, the transcript does not. Then the code, then commit.

### Task 3: Notices

Files: create `LastWords.swift`, `Notice.swift`, `Notices.swift` and tests; change `HookEvent.swift` (what the bridge keeps of a last message), `BridgeRunner.swift` (the way to the window also for `Stop`), `RequestQueue.swift` (hands over what it cannot show).

Interfaces:
- `enum LastWords { static func question(in message: String) -> (question: String, context: String?)? }`
- `struct Notice: Identifiable { let id: UUID; agent; project; kind: Kind; headline: String; note: String?; origin: Origin }`, `enum Kind { case question, choice, plan, access }`, `init?(message: BridgeMessage)`, `func ends(with event: BridgeMessage) -> Bool`.
- `@MainActor @Observable final class Notices { items; onScreen: Notice?; isQuiet; handle(_ message:, isInFront: (Notice) -> Bool); open(); putAway(_ id:); remove(_ id:); seen(for: Duration, where:) }`

- [x] Tests first: what counts as a question (several languages, code, addresses, lists, bold, long texts, hidden characters); each kind from its event, subagents and sessions without an id; each end; the moment before it appears, and that an end in that moment leaves nothing; one notice for a session, the newest; opening, putting away, quiet mode, 20 s of being seen. Then the code, then commit.

### Task 4: A choice on the panel

Files: create `App/Panel/ChoiceView.swift`; change `RequestView.swift`, `PanelController.swift`, `Hotkeys.swift`, `Shortcut.swift`.

- [x] Rows as drawn: label 15/20 semibold and description 13/18 at 85 pt, the number ends at 71, at least 54 high; under the pointer a capsule `#262626`, 8 from the edges, and an amber number. The last row, "Answer in your own words", has the agent's icon and hands the question back. One question with one answer: a click sends it. Otherwise rows are ticked, one question at a time with "1 of 3", and a white button below says Next or Answer, beside it Back from the second on. More than fits scrolls. ⌃⌥1 to ⌃⌥6 press the rows, ⌃⌥Y the white button; digits are found by their place on the keyboard. VoiceOver hears the question and how many choices there are. The next question slides in like the next request. Try it on the stand, then commit.

### Task 5: Notices on the panel, the eyes and the icon

Files: create `App/Panel/NoticeView.swift`; change `PanelController.swift`, `PanelView.swift`, `AppModel.swift`, `QuietMode.swift`, `Reminder.swift`, `MenuBarItem.swift`.

- [x] The question as text of 17/24, the sentence before it below, and two buttons: "Later" and, white and with the app's icon, "Answer in …" (⌃⌥N, ⌃⌥Y). After its time, or on "Later", the panel closes into the strip with the eyes and the number, or beside a notch app altogether; a click on the strip or "Show question" in the menu opens it again. The icon is filled while a notice is there. Try it on the stand, then commit.

### Changed while building this part

- **Several sessions in one app.** "In the agent's app" was too coarse: with many sessions in Claude Desktop a question of another one would have been gone after 20 s, unseen. The session you have written to last now counts as the one you are in.
- **A request that outlives our hook** becomes a notice, also a permission request. Before, everything was gone from the screen after nine and a half minutes while the agent still waited.
- **Questions with choices open only where you are not.** The owner, the same evening, in Zed with Claude Code in front: a panel over the very question was a nuisance. Now the eyes look out and blink instead, with the icon of the app that asks, also beside Alcove. The rule is the same for permission requests and for every session of the app you are in, and every question can be put aside with "Later". Elsewhere it comes small, with "Choose": all the choices at once took too much of the screen.
- **Picks are kept in the core** (`ChoiceDraft`), so that the rules for ticking and going on have tests.
- **Left for later:** a way to dismiss a notice for good without going there; no polling while the screen is locked; choices that differ only in letters which look alike are not told apart.

### Task 6: Real agents, the record and a review

- [x] Claude Code in a terminal: a choice, several, one answered there and one here, a question in words, a plan; Claude Desktop with the owner, also for computer use; Codex: a question in words. Hooks to add for Claude Code: `SessionEnd`, and `PreToolUse` for `mcp__computer-use__request_.*`.
- [x] `design.md`, `architecture.md`, `checks.md`, `CHANGELOG.md`; an independent review of the branch; fixes, each with a test that failed first.
