# Agent Island — architecture

_Updated 2026-12-24. Built so far: the bridge, the server, the request queue, the panel at the notch and below the menu bar, a plain menu bar icon. The rest is how it will be built. What and why — `design.md`; manual check results — `checks.md`; build order — `plan.md`._

## Overview

```text
Claude Code ─┐                                                    ┌─ NotchPanel (panel at the notch)
Codex CLI   ─┼─ hook → island-hook ──Unix socket──► AgentIsland.app ─┼─ MenuBarItem + Overview
Antigravity ─┘   (bridge, stdin/stdout)  (JSON lines)  │             ├─ LiveActivityPresenter (macOS 27.3+)
                                                       │             └─ macOS notifications
                                                       └─ SessionStore / RequestQueue
```

Agents do not know about the app. They call their usual hook — a small command-line program, `island-hook`. The bridge forwards the event to the app over a local socket and, for a permission request, waits for the answer and prints it back to the agent in that agent's format.

## Parts

### 1. `island-hook` — the bridge (command-line program, Swift)

- Ships inside the app: `AgentIsland.app/Contents/Helpers/island-hook`. At launch the app refreshes a copy at `~/Library/Application Support/AgentIsland/bin/island-hook`, and agent configs point there: moving or updating the app breaks no config and does not make Codex ask for trust again.
- Invocation: `island-hook --agent claude|codex|antigravity`. Reads the event from stdin (the agent's JSON); the event name comes from the JSON itself. Options come only from arguments, never from environment variables: a project can set the agent's environment. For the same reason the socket's folder comes from the user database, not from Foundation, whose folders follow variables such as `CFFIXED_USER_HOME`.
- Non-blocking events (session start, prompt, tool use, stop) are forwarded to the app; the bridge exits 0 immediately with **no output**. Codex treats any decision JSON on these events as a failed hook, so the bridge only ever prints for a permission request.
- A permission request is forwarded and the bridge waits for the answer, then translates it into the agent's format:
  - Claude Code and Codex: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`; for a denial, `"deny"` plus `message`.
  - Antigravity (`PreToolUse`): `{"decision":"auto_approve"|"deny"|"force_ask","reason":"…"}`. Per its docs, plain `allow` still leaves the IDE's own prompt in place and `auto_approve` skips it (to confirm by hand when Antigravity is connected). Plain `ask` is never used: in Auto mode it lets the command run.
  - "Don't ask again" exists only for Claude Code: the app returns one of the request's own `permission_suggestions` in `decision.updatedPermissions`, and only an `addRules` entry that allows. Many requests carry only `addDirectories` and `setMode: acceptEdits`, which allow more than the panel shows; there the checkbox is missing. Codex rejects the field altogether. `LastingRule` decides, in the app and once more in the bridge: the app sends only the number of the entry, and the bridge prints that entry of the request it holds, unchanged. A number that means nothing it would have offered allows nothing.
- It also tells the app where it was called from: `cwd`, the parent process chain, `TERM_PROGRAM` / `__CFBundleIdentifier`. "Answer in agent window" and clicks in the overview use this to find the right window.

**Core invariant — fail safe.** If the app is not running, the socket is unavailable, no answer arrives in time, the answer is garbage, or the user pressed "Answer in agent window", the bridge **allows nothing**:
- Claude Code and Codex: exit 0 with no output. The agent continues on its normal path and asks in its own window.
- Antigravity: print `{"decision":"force_ask"}`. Empty output, `ask`, invalid JSON, a crash or a timeout there all mean **allow** in Auto mode (checked by hand), so the bridge must always print `force_ask` itself, early.

These paths are covered by tests first.

**Who is on the other end.** The socket is reachable only by the current user, but another program of the same user could replace it and answer "allow". Once releases are signed with a Developer ID, the bridge checks that the process on the other end carries our signature and otherwise takes the fail-safe path. Unsigned local builds skip this check. Release builds use the hardened runtime and leave out `get-task-allow`, so other programs can neither load code into them nor attach a debugger.

**Timeouts.** The bridge waits less than the agent's hook timeout: Claude Code and Codex default to 600 s, Antigravity to 30 s. In the Antigravity config we raise `timeout`, and the bridge itself returns `force_ask` a few seconds before it expires — a hook that times out counts as allow.

### 2. Bridge ↔ app protocol

- Unix socket: `~/Library/Application Support/AgentIsland/island.sock`, mode `0600`, folder `0700`. Only the current user can reach it; there is no network port.
- Messages are JSON lines (one line = one message) with a `v` field (protocol version).
- Bridge → app: `{"v":1,"id":"<uuid>","agent":"claude","event":"PermissionRequest","needsReply":true,"payload":{…the agent's original JSON…},"origin":{…}}`. What tools returned (`tool_response`, `tool_calls`) is left out: it can be megabytes and nobody reads it. Messages nested deeper than 64 levels are refused. So is a permission request that would not survive decoding unchanged (two keys that Swift takes for equal, numbers of more than 38 digits): the agent asks in its own window.
- App → bridge, first: `{"v":1,"id":"<uuid>","type":"accepted"}` once the request is in the queue. If it does not arrive within 2 s (the app is frozen), the bridge takes the fail-safe path instead of holding the agent for minutes.
- App → bridge, then: `{"v":1,"id":"<uuid>","type":"decision","decision":"allow"|"deny"|"defer","message":"…"}`; with "Don't ask again" an allow also has `"rule":<number>`, the place of the rule among the request's suggestions. An answer goes back over the connection its request came from, never by looking up an id. A closed connection means the request is gone, and the panel drops it. `defer` means "answer in agent window"; the bridge turns it into the fail-safe path above.
- The agent's JSON is parsed in the app (adapters below); the bridge stays small and dumb.

### 3. AgentIsland.app (SwiftUI + AppKit)

- **Dock icon only while a window is open.** Launches without a Dock icon (`LSUIElement`). When the settings window opens — `NSApp.setActivationPolicy(.regular)` and `activate`; when the last window closes — `.accessory`, and the Dock icon goes away. `applicationShouldTerminateAfterLastWindowClosed` → `false`. ⌘Q while a window is open only closes the window: `applicationShouldTerminate` returns `.terminateCancel` unless the quit came from Quit in the menu bar icon's menu. System logout and restart are never blocked. Launch at login — `SMAppService`.
- **MenuBarItem** — `NSStatusItem` with a monochrome template image (`isTemplate`), 4 states (idle, working, waiting, done). Click — `MenuPanel`: not an `NSMenu` but our own non-activating black panel anchored to the icon, with the overview's rows, quiet mode, settings and quit. What a system menu gives for free is ours to do: close on an outside click, Esc, a Space change or a second click on the icon; arrow keys and Return; accessibility roles for a menu and its items; stay on the icon's screen. A right click opens a plain `NSMenu` with Settings and Quit, so the app can be quit even if our panel misbehaves.
- **IslandServer** — listens on the socket, keeps the connections of waiting bridges open and sends an answer back over the connection its request came from.
- **Agent adapters** — `ClaudeAdapter`, `CodexAdapter`, `AntigravityAdapter`. Translate agent events into a common model: `Session` (agent, project, task, status, time, plan) and `PermissionRequest` (headline, body, note, dangerous or not, the rule "Don't ask again" would add). The note may be the agent's own description of a command (`tool_input.description`); it is shown as text and never used to judge danger.
- **Danger** — decided in the core when the request is made, from the command or the file names that are shown. `ShellParser` reads a command line like a shell: quotes, `$(…)`, loops, here-documents, pipes. `DangerSearch` then goes through every program that would be started, also behind helpers such as `env`, `xargs` and `find -exec`, inside of `bash -c "…"` and `ssh`, and through variables set in the same command, with every value they may have. Every setting given to git (`-c alias.x=…`, `core.sshCommand`) and variables such as `EDITOR` are read as commands, too. Code in other languages is only searched for telling words. What cannot be read (an open quote, more than 8 levels) is searched the same way and never passed over, and a program whose name is only known when it runs counts as dangerous itself. Every word remembers its place in the command, so the right ones are red after hidden characters have been spelled out. Work is bounded however the command is built, and what is over the bound counts as unknown: 100 KB take 15 to 140 ms.
  File names are compared the way the disk does it (`.ſsh` is `.ssh`), with patterns such as `~/.zsh*` and names that are known in part (`~/.zsh$X`) taken into account. There are limits to how many values and folders are followed. Beyond them a name that depends on one is dangerous, not harmless.
- **LastingRule** — which suggestion "Don't ask again" may use: `addRules` that allow, for the project's local settings or the session, at most three, all for the tool that asks. For Bash the exact command, or a beginning with `*` as its last word; for a connected server one of its tools. A beginning is offered only for a short list of commands that may go on in any way (`Danger.couldFollow`): `npm run` and `npm test`, the same for pnpm, `yarn test`, `swift build` and `swift test`, `git add` and `git commit`. Every other one counts as unsafe until somebody has looked at it, because options and subcommands that start any program are found in most tools (`go test -exec`, `npm init`, `git log --output`). `npm run *` does allow every script of the project, now and later; the panel shows it in these words. What the rule says is quoted as it is, up to 120 characters. Not offered at all: a `*` anywhere else, which Claude Code takes for any text, whole tools and servers, and anything for a dangerous request.
  It helps the eye and is no guarantee. What a script or a build does inside is not looked at, nor are programs that delete in their own way (`docker exec`, `npx rimraf`), a file of whose name nothing or only the ending is known before the command runs (`> "$f"`, `> "$f.json"`) is not guessed at, and connected tools take one press.
- **SessionStore** — live sessions and their status. A session with no events for N minutes counts as idle.
- **RequestQueue** — the request queue, one on screen at a time. The half second in which clicks are ignored starts when the panel has drawn the request. A request can also be answered in the agent's own window: a bridge that goes away withdraws it, and for Claude Code, which leaves the hook waiting, `PostToolUse`, `PostToolUseFailure`, `PostToolBatch`, `Stop` and `SubagentStop` of the same session and subagent do. A tool that was allowed on the panel does not settle a second request for the same thing. Letting go always hands the request back to the agent; it never allows or denies.
  "Always allow" passes through the same guards, and only with the rule that is on the panel.
  The queue also measures how long Allow is held for a dangerous request, and refuses it when that was too short. The button only reports press and release, so a mistake in a view cannot allow anything. Another current request or a locked screen starts the time from zero. A hold only counts while it is watched: the app says every 20 ms that it goes on, and a gap of more than 0.2 s ends it. Otherwise letting go while the app is busy would be heard of only after the answer.
- **TranscriptWatch** — tells at once that a command was allowed in Claude Code's own window. No hook event says so, but the session's transcript, whose path is in every event, gets a `call-started` line half a second after the answer. The file is open only while a request of that session waits, only lines added from then on are read, and nothing but this one kind of line is looked at. The transcript is not a documented interface: if it changes, requests leave the panel when their tool has run, as described above. Calls are told apart by `tool_use_id`, because start and end can arrive in any order and an equal command may be waiting a second time. `Interrupt` and `UserPromptSubmit` tell that a call allowed on the panel will not run any more; the text of the prompt is dropped by the bridge.
- **DisplayModeResolver** — picks the mode per screen: is there a system Dynamic Island (macOS 27.3+ and a PROLED display; the exact signal to be confirmed on real hardware), is there a notch (`NSScreen.safeAreaInsets.top > 0` / `auxiliaryTopLeftArea`), is Alcove or a similar app running (by bundle id from a list). Recomputes on `didChangeScreenParametersNotification` and on app launch/quit. A manual choice in Settings wins over detection.
- **NotchPanel** — a borderless `NSPanel` that does not take focus (`nonactivatingPanel`), window level 2147483631 (the system maximum). That alone does not beat Alcove, which draws in a private window-server space of level 400. While Alcove or a similar app is running, `TopSpace` puts the panel into a space of our own with level 401. This is private API, looked up at run time: if it is missing or the level reads back wrong, the panel stays an ordinary window, which still works but is covered by whatever Alcove draws. A space this high can show above the lock screen, so the panel is taken off screen when the screen locks and no answer is accepted until it is unlocked. Any program can post the lock notifications, so `LockWatch` also asks the system: a reported lock that the system has not confirmed after 10 seconds no longer hides requests, but the system is asked again every second in case it was only slow. The notch's size comes from `safeAreaInsets.top` and the two `auxiliaryTop…Area` rectangles and is read again when the display or its scale changes. Three shapes: a panel at the notch (Mac with a notch), a pill below the menu bar (no notch, external display), a panel below the system island (PROLED, if Live Activity buttons do not work).
  The panel's movement is `PanelMotion` in the core package: five springs (width, height, and the eyes' two directions and height), solved exactly for any step of time, and the outline that follows from them. They are our own because the wing needs the speed of the edge, which SwiftUI does not tell. `PanelAnimator` runs it on the display link of the screen (that of the view stands still while the system believes the window is hidden) and stops when it is at rest. Only the shape, its clip, the eyes and the place of the content are worked out for every frame; the request is laid out once and tells its height, which is the panel's next target. The shadow has a window of its own, a child of the panel's that ignores the mouse: the window server gives a click to any window that has drawn something at that point, however faint.
  `PanelModel.form` says what the panel is: hidden, a strip with the answer, or open; `PanelController` turns it into the target of the movement. `outcome` is set only after `RequestQueue` has taken an answer that was given here, so a check can never stand for something that was not sent. The window goes when the panel is hidden, has faded and is at rest. `PanelGaze` looks after the glance and the pointer: one global monitor and one tracking area (each sees what the other does not), there only while a request is open.
- **LiveActivityPresenter** (macOS 27.3+) — for the PROLED mode: requests and status as a Live Activity via ActivityKit. A separate target — a widget extension with `ActivityConfiguration` and `DynamicIsland` presentations (compact, minimal, expanded). Buttons are `Button(intent:)` with plain `AppIntent`s that run in the sandboxed widget extension and post a Darwin notification naming the request; the app hears it and answers the bridge. The notification name only points at a request the app is already showing (unguessable id) and never approves anything by itself. (`LiveActivityIntent` buttons did not fire with local signing; retest with Developer ID. A `widgetURL` tap did not open the app.) The app ends its activities on quit: activities left by a killed process stay on screen, so the app also ends leftovers at launch. If the user turned Live Activities off for the app (`ActivityAuthorizationInfo`) or they are unavailable — fall back to NotchPanel. Documented limits: an activity lives up to 8 hours, data up to 4 KB.
- **Hotkeys** — ⌃⌥Y and ⌃⌥N, and ⌃⌥A while "Don't ask again" is offered, through Carbon's `RegisterEventHotKey`, which needs no permission. They are registered while the panel is on screen, also while it shows the answer, so that a second press right after the first does not reach the app in front; at any other time they belong to that app. Registered exclusively: no other app hears them, and one that holds the same key exclusively keeps it, and it is not shown on our button. `Shortcut` finds the key with the letter on it in the current layout, or in the last one with Latin letters, and they are registered anew when the layout changes, but never while one is down: its repeats would go to the app in front. ⌃⌥ alone can only be asked for (`CGEventSource.flagsState`): every 50 ms while a request is open, to show the keys on the buttons, and all the time during a hold, because letting go of ⌃ or ⌥ first ends it too. The letter is known only from the reports of Carbon, pressed and let go: asked with `keyState`, macOS tells an app in the background that no letter is down, always, unless it may listen to the keyboard. For the same reason a shortcut whose letter went down before ⌃⌥ cannot be found: to the system it is no hot key, and the letter goes to the app in front.
- **Overview** — the agent list: from the icon's menu, and in the notch panel via a global hotkey (configurable, default ⌃⌥I).
- **QuietMode** — decides whether the panel may slide out. A switch in the menu, or a full-screen app that keeps the display awake itself. macOS tells only apps with an entitlement about Do Not Disturb, and that needs a developer account, so it follows in milestone 5. Codex shows nothing in the terminal while a hook is waiting (Claude Code does), so a quiet request must not be left unseen: when the agent's own app comes to the front (known from `origin`), the app answers `defer` and the agent asks there.
- **Notifier** — `UNUserNotificationCenter` for "task done" and quiet-mode reminders.
- **WindowFocuser** — uses `origin` to bring the right app forward (Terminal, iTerm, Ghostty, Zed's terminal, Antigravity, Claude Desktop, ChatGPT) via `NSRunningApplication`; jumping to the exact terminal tab is best effort.
- **HookInstaller** — the "Connect agents" screen: shows exactly what will be added, makes a backup, and carefully adds our entries to:
  - `~/.claude/settings.json` → `hooks` (Claude Code);
  - `~/.codex/hooks.json` (Codex);
  - `~/.gemini/config/hooks.json` (Antigravity).
  Never touches other hooks; marks its own entries and can remove them. Status events are installed with `"async": true` for Claude Code and Codex, so they never slow the agent down. For Antigravity the `PreToolUse` matcher lists only tools that change something, and the hook command has a shell fallback that prints `force_ask` if the bridge is missing or crashes. Validates Antigravity's file before writing (one invalid entry silently disables the whole file). Tells the user that Codex asks to trust hooks again whenever our entries change.
- **Settings** — UserDefaults: hotkeys, quiet mode, notifications, the dangerous-command list, hold time, reminder, which agents are enabled, display mode. The window is a normal titled `NSWindow` (full-size content, hidden title) with our own SwiftUI controls; they keep the standard keyboard focus and accessibility behaviour (`Toggle` and `Slider` with custom styles or representations, not bare gestures). The live panel at the top is the real `RequestView` fed with a sample request whose answer goes nowhere: it has no connection to `RequestQueue`, so nothing pressed there can reach an agent.

### 4. Where status and task come from

| What we show | Claude Code | Codex | Antigravity |
|---|---|---|---|
| Session appeared | `SessionStart` | `SessionStart` | `SessionStart` |
| Current task | `UserPromptSubmit` (prompt text, shortened) | `UserPromptSubmit` | `PreInvocation` (`lastUserInput`) |
| Last action | `PreToolUse` / `PostToolUse` | `PreToolUse` / `PostToolUse` | `PreToolUse` / `PostToolUse` |
| Plan with progress | the todo-list tool input in `PreToolUse` | not standardized | not standardized |
| Waiting for permission | `PermissionRequest` | `PermissionRequest` | `PreToolUse` |
| Done | `Stop` | `Stop` | `Stop` |
| Session closed | `SessionEnd` | `SessionEnd` | — (by idleness) |

## Build and environment

- Swift 6, an Xcode project with three targets: `AgentIsland` (the app), `island-hook` (command-line program, copied into `Contents/Helpers`) and `IslandActivity` (widget extension for Live Activities).
- No App Sandbox: the app needs agent configs and a socket in the home folder.
- Minimum macOS 14; Live Activities only on 27.3+ (`if #available`).
- Signing: local for now; Developer ID and notarization for distribution. The Mac App Store is in question because of the sandbox (see open questions in `design.md`).
- No third-party dependencies.
- Private API: `TopSpace`, only next to Alcove-like apps, and from milestone 2 on reading whether the current space is a full-screen one, for quiet mode. Both are looked up at run time and may be missing. It rules out the Mac App Store, which the missing sandbox already does.

## Testing

- Unit tests where mistakes are expensive: parsing each agent's events (from sample JSON), the reply format for each agent, and **every fail-safe path of the bridge** (no app, timeout, garbage, `defer`).
- Everything else is checked by hand on a Mac: real Claude Code, Codex and Antigravity; a notch laptop, a Mac without a notch, a PROLED Mac with the system island (when available), an external display, next to Alcove (collapsed and expanded), full screen, Do Not Disturb.

## Manual checks

Done on 2026-12-17; results and the decisions they led to are in `checks.md`. Still open:
1. `LiveActivityIntent` buttons with Developer ID signing.
2. The real system island on a PROLED Mac (detection signal and look).

## Sources

- Claude Code hooks: https://code.claude.com/docs/en/hooks
- Codex hooks: https://learn.chatgpt.com/docs/hooks
- Antigravity hooks: https://antigravity.google/docs/hooks
- Zed: https://zed.dev/docs/ai/tool-permissions, https://zed.dev/docs/ai/external-agents
