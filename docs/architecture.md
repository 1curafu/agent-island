# Agent Island — architecture

_Updated 2026-12-16. No code yet; this is how it will be built. What and why — `design.md`._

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

- Ships inside the app: `AgentIsland.app/Contents/Helpers/island-hook`. Agent configs point to its absolute path.
- Invocation: `island-hook --agent claude|codex|antigravity`. Reads the event from stdin (the agent's JSON); the event name comes from the JSON itself.
- Non-blocking events (session start, prompt, tool use, stop) are forwarded to the app; the bridge exits 0 immediately with no output.
- A permission request is forwarded and the bridge waits for the answer, then translates it into the agent's format:
  - Claude Code and Codex: `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`; for a denial, `"deny"` plus `message`.
  - Antigravity (`PreToolUse`): `{"decision":"allow"|"deny"|"ask","reason":"…"}`.
- It also tells the app where it was called from: `cwd`, the parent process chain, `TERM_PROGRAM` / `__CFBundleIdentifier`. "Answer in agent window" and clicks in the overview use this to find the right window.

**Core invariant — fail safe.** If the app is not running, the socket is unavailable, no answer arrives in time, the answer is garbage, or the user pressed "Answer in agent window", the bridge **allows nothing**:
- Claude Code and Codex: exit 0 with no output. The agent continues on its normal path and asks in its own window.
- Antigravity: print `{"decision":"ask"}`. Empty output or a crash there means **allow** (per its docs the hook "fails open" and `decision` defaults to `allow`), so staying silent is not an option.

These paths are covered by tests first.

**Timeouts.** The bridge waits less than the agent's hook timeout: Claude Code and Codex default to 600 s, Antigravity to 30 s. In the Antigravity config we raise `timeout`, and the bridge itself returns `ask` a few seconds before it expires.

### 2. Bridge ↔ app protocol

- Unix socket: `~/Library/Application Support/AgentIsland/island.sock`, mode `0600`, folder `0700`. Only the current user can reach it; there is no network port.
- Messages are JSON lines (one line = one message) with a `v` field (protocol version).
- Bridge → app: `{"v":1,"id":"<uuid>","agent":"claude","event":"PermissionRequest","needsReply":true,"payload":{…the agent's original JSON…},"origin":{…}}`.
- App → bridge: `{"v":1,"id":"<uuid>","decision":"allow"|"deny"|"defer","message":"…","remember":false}`. `defer` means "answer in agent window"; the bridge turns it into the fail-safe path above.
- The agent's JSON is parsed in the app (adapters below); the bridge stays small and dumb.

### 3. AgentIsland.app (SwiftUI + AppKit)

- **Dock icon only while a window is open.** Launches without a Dock icon (`LSUIElement`). When the settings window opens — `NSApp.setActivationPolicy(.regular)` and `activate`; when the last window closes — `.accessory`, and the Dock icon goes away. `applicationShouldTerminateAfterLastWindowClosed` → `false`. ⌘Q while a window is open only closes the window: `applicationShouldTerminate` returns `.terminateCancel` unless the quit came from Quit in the menu bar icon's menu. System logout and restart are never blocked. Launch at login — `SMAppService`.
- **MenuBarItem** — `NSStatusItem` with a monochrome template image (`isTemplate`), 4 states (idle, working, waiting, done). Click — menu: agents with status, quiet mode, connect agents, settings, quit.
- **IslandServer** — listens on the socket, keeps the connections of waiting bridges open, matches answers by `id`.
- **Agent adapters** — `ClaudeAdapter`, `CodexAdapter`, `AntigravityAdapter`. Translate agent events into a common model: `Session` (agent, project, task, status, time, plan) and `PermissionRequest` (what, details, dangerous or not, whether Always is allowed).
- **SessionStore** — live sessions and their status. A session with no events for N minutes counts as idle.
- **RequestQueue** — the request queue, one on screen at a time.
- **DisplayModeResolver** — picks the mode per screen: is there a system Dynamic Island (macOS 27.3+ and a PROLED display; the exact signal to be confirmed on real hardware), is there a notch (`NSScreen.safeAreaInsets.top > 0` / `auxiliaryTopLeftArea`), is Alcove or a similar app running (by bundle id from a list). Recomputes on `didChangeScreenParametersNotification` and on app launch/quit. A manual choice in Settings wins over detection.
- **NotchPanel** — a borderless `NSPanel` that does not take focus (`nonactivatingPanel`), window level above the menu bar and above Alcove. Three shapes: a panel at the notch (Mac with a notch), a pill below the menu bar (no notch, external display), a panel below the system island (PROLED, if Live Activity buttons do not work).
- **LiveActivityPresenter** (macOS 27.3+) — for the PROLED mode: requests and status as a Live Activity via ActivityKit. A separate target — a widget extension with `ActivityConfiguration` and `DynamicIsland` presentations (compact, minimal, expanded). Buttons are `Button(intent:)` with a `LiveActivityIntent`; the intent answers the bridge through the app. If the user turned Live Activities off for the app (`ActivityAuthorizationInfo`) or they are unavailable — fall back to NotchPanel. Documented limits: an activity lives up to 8 hours, data up to 4 KB.
- **Overview** — the agent list: from the icon's menu, and in the notch panel via a global hotkey (configurable, default ⌃⌥I; registered via Carbon `RegisterEventHotKey` or the KeyboardShortcuts library).
- **Notifier** — `UNUserNotificationCenter` for "task done" and quiet-mode reminders.
- **WindowFocuser** — uses `origin` to bring the right app forward (Terminal, iTerm, Ghostty, Zed, Antigravity) via `NSRunningApplication`; jumping to the exact terminal tab is best effort.
- **HookInstaller** — the "Connect agents" screen: shows exactly what will be added, makes a backup, and carefully adds our entries to:
  - `~/.claude/settings.json` → `hooks` (Claude Code);
  - `~/.codex/hooks.json` (Codex);
  - `~/.gemini/config/hooks.json` (Antigravity).
  Never touches other hooks; marks its own entries and can remove them.
- **Settings** — UserDefaults: hotkeys, quiet mode, notifications, the dangerous-command list, which agents are enabled, display mode.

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
- No third-party dependencies, except possibly KeyboardShortcuts (hotkeys).

## Testing

- Unit tests where mistakes are expensive: parsing each agent's events (from sample JSON), the reply format for each agent, and **every fail-safe path of the bridge** (no app, timeout, garbage, `defer`).
- Everything else is checked by hand on a Mac: real Claude Code, Codex and Antigravity; a notch laptop, a Mac without a notch, a PROLED Mac with the system island (when available), an external display, next to Alcove (collapsed and expanded), full screen, Do Not Disturb.

## To check before writing code

1. Claude Code: when the `PermissionRequest` hook returns nothing, does the normal terminal prompt appear right away?
2. Codex: the same.
3. Antigravity: which actions trigger `PreToolUse`, and how does the IDE behave on `ask`?
4. Zed: do Claude Code / Codex / Antigravity hooks fire when Zed launches them?
5. Alcove: what window level its panel uses, so ours is reliably above it.
6. Live Activities on macOS 27.3: can our app (no sandbox, Developer ID) start one; where does it show without PROLED (menu bar); do `LiveActivityIntent` buttons work in it; how fast does it update?

## Sources

- Claude Code hooks: https://code.claude.com/docs/en/hooks
- Codex hooks: https://learn.chatgpt.com/docs/hooks
- Antigravity hooks: https://antigravity.google/docs/hooks
- Zed: https://zed.dev/docs/ai/tool-permissions, https://zed.dev/docs/ai/external-agents
