# Agent Island — product design

_Updated 2026-12-23. Mockups are kept outside this repository. Manual check results: `checks.md`._

## Why

Coding agents (Claude Code, Codex, Antigravity — as CLIs or in their desktop apps) regularly stop and wait for permission: run a command, edit a file, open a page. If you are in another window, the agent sits idle until you notice. Agent Island brings that request to the top of the Mac screen, where you can answer it without switching to the agent's window.

## Goals

- A permission request from any connected agent appears at the top of the screen. "Allow" or "Deny" goes straight back to the agent.
- You can answer from the keyboard without leaving the window you are in.
- A hotkey or a click on the menu bar icon shows an overview of all sessions: agent, project, current task, status, elapsed time.
- When a task finishes, a regular macOS notification appears (can be turned off).
- It coexists quietly with notch apps such as Alcove: if one owns the notch, we keep only a small menu bar icon, like any other app.

## Non-goals

- We do not replace agent windows: chat, full diffs and history stay there.
- No cloud, accounts or sync — everything stays local on one Mac.
- No statistics or request history of our own in v1.

## Anti-goals (a failure even if it "works")

- An agent receives "allow" that you did not press. Any failure (app closed, crashed, timed out) must fall back to the agent's own prompt, never to a silent allow.
- The panel gets in the way: idles in the bar, covers another notch app for no reason, steals focus from the current window.
- The app breaks agent setups: corrupts their configs or overwrites other people's hooks.

## How it looks

**Display modes per Mac.** The app picks a mode at launch and whenever displays change; Settings can override it ("Auto / Own panel / System island only"). The menu bar icon is present in every mode.

- **MacBook Pro with the camera hole-punch (PROLED, macOS 27):** the notch area belongs to the system Dynamic Island. We draw no window of our own there; a request is shown as a Live Activity in the system island. If buttons inside a Live Activity do not work on the Mac, a click on the island opens our panel below it.
- **Mac with a notch, no Alcove-like app:** our own black panel in the Alcove style, blending into the notch. Collapsed: Notch the bat on the left of the notch, status on the right. Expanded: the request.
- **Mac without a notch, or an external display:** a small island of our own — a black pill centred just below the menu bar, visible only when there is something to show. A request expands it into a card.
- **Alcove (or a similar app) is running:** items 1–7 below — the notch belongs to it, we live in the menu bar, requests appear above everything.

1. **Normally — only the menu bar icon** (Alcove mode). The notch and its panels belong to Alcove, however wide it expands. We show a white monochrome icon on the right, like other apps: Notch's silhouette. Icon states — see item 8. A click opens a menu: agents with status, Quiet mode, Connect agents…, Settings…, Quit.
   **Close ≠ quit.** The app has a window (settings, connecting agents). While it is open, the app is in the Dock and ⌘Tab. Closing the window (red button, ⌘W, or ⌘Q while the window is open) removes the Dock icon, but the app keeps running in the menu bar: requests still arrive. Only Quit in the icon's menu stops it completely. After a full quit, agents ask in their own windows as usual — nothing is ever allowed silently.
2. **A permission request appears above everything.** A black panel slides out of the notch (same shape and corner radius as Alcove), above Alcove even when it is expanded. Inside: agent, project, what it wants to do (command, file edit with a short diff, URL), and buttons Deny, Allow, Always (Claude Code only: the other agents do not accept a lasting rule from a hook) and "Answer in agent window". Several requests queue up ("1 of 3"). Once answered, the panel disappears. A request that ends elsewhere (answered in the agent, cancelled, agent closed) disappears too. Buttons ignore clicks for the first half second, so a click aimed at another window cannot approve anything. Questions that need more than yes or no (a choice, a plan to review) go straight to the agent's window.
3. **Dangerous actions** (rm, git push, sudo and the like) are highlighted and have no Always button.
4. **Task finished** — a macOS notification that respects Do Not Disturb.
5. **Overview** — a click on the menu bar icon or a hotkey (configurable, default ⌃⌥I). We do not use hover over the notch: it belongs to Alcove.
6. **Quiet mode** (full-screen app, Do Not Disturb): the panel does not slide out by itself; the request waits and a notification reminds you.
7. Panel keys: allow, deny, always (configurable, default ⌥Y / ⌥N / ⌥A).
8. **Mascot and logo — Notch**, a lavender bat hanging under the notch. The silhouette reads by its pointed ears and scalloped wings, and the bat fills the icon. While agents work on their own it sleeps, wrapped in its wings; when an answer is needed it wakes and spreads its wings, and the request panel "grows" out of them. After Allow it squints happily and goes back into the notch; after Deny it shakes its head. The app icon follows the macOS 27 style (depth, highlight, thin rim); the final version is built in layers in Icon Composer. The menu bar icon shows state by silhouette: wings folded (sleeping; working — eyes open), wings spread (waiting for you), a check mark (done). Colours: night `#23257a`, lavender `#a99cff`→`#7d6bea`, wings `#6553d6`→`#4a3bb0`, notch `#000`.

## Motion

Everything that appears, disappears or changes size is animated. The app is not finished without it. Timings below are starting points, tuned on a real Mac.

- **Springs, not linear transitions.** SwiftUI `.spring` / `.interpolatingSpring`: expanding is springy with a slight overshoot (the Dynamic Island feel), about 0.45 s; collapsing is faster with no overshoot, about 0.3 s.
- **The panel grows out of the notch** (or the pill, or the system island): one continuous shape changes width, height and corner radius — never "a new window on top". Content appears after the shape, ~80 ms later, with a light fade and a 4→0 px blur.
- **Collapsed ↔ expanded ↔ next request in the queue** — one morphing shape; text changes smoothly (`contentTransition(.numericText)` for counters, cross-fade for text).
- **Notch:** wakes (eyes open, wings unfold) in sync with the panel expanding; after Allow — squints, nods, rises back into the notch; after Deny — shakes its head; when idle — breathes (a barely visible sway every few seconds); while agents work — its wings twitch.
- **Menu bar icon:** a state change is a short morph of the silhouette (wings unfolding), not an abrupt image swap; "done" draws its check mark as a stroke.
- **Buttons:** pressing scales to ~0.96 and springs back; Allow flashes green, Deny red, then the panel collapses.
- **Dangerous request** — one soft orange "breath" around the panel edge when it appears, no blinking.
- **Haptics** on the trackpad (`NSHapticFeedbackManager`) when a request appears and when it is answered — optional.
- **Respect system settings:** Reduce Motion replaces springs with short cross-fades and keeps Notch still; Reduce Transparency removes blur.
- **Performance:** 120 Hz on ProMotion with no dropped frames; animation never blocks the socket work.

## Approaches considered

**What to build the app with**
- **Native Swift app (chosen).** Only a native app can keep a window above the notch over all other windows, receive agent events over a local socket and register a global hotkey.
- A web page wrapped as a Mac app: cannot place a window over the notch or receive local events. Rejected.
- Electron/Tauri: possible but heavier, and the notch window still needs native code. Rejected.

**Coexisting with Alcove**
- A satellite on the right, a satellite on the left, a small ring on the right: status always visible, but they take menu bar space, and Alcove can expand, so a satellite would have to chase its edge.
- **Hide (chosen):** nothing of ours next to the notch; only requests come out. "Done" goes to a notification; the overview opens from the menu bar icon or a hotkey.

**How requests reach us** — see `architecture.md`. In short: one small "bridge" helper that agents call as a hook; it passes the request to the app and waits for the answer.

## Support (checked by hand on 2026-12-17)

| Agent | Permission request | Answer from the panel | Status and task |
|---|---|---|---|
| Claude Code | `PermissionRequest` hook | yes | session, prompt, tool and `Stop` hooks |
| Codex CLI | `PermissionRequest` hook | yes | the same events |
| Antigravity (CLI and app) | `PreToolUse` hook (no separate event) | yes, via `allow` / `deny` / `force_ask` | `PreInvocation`, `Stop` |
| Claude Desktop, Codex in ChatGPT | the same hooks as the CLIs | yes | yes |
| Zed | not supported as an agent host; agents run as CLIs in Zed's terminal | — | — |

## Left to the build

- Exact expand animation and timings — by feel on a real Mac.
- The list of "dangerous" commands — a starting set, configurable afterwards.
- Where settings live (UserDefaults is enough).

## Open questions

- Distribution: sell directly (Developer ID + notarization), open-source on GitHub, or the Mac App Store. The App Store is the hardest path: it requires the sandbox, while the app has to write hook settings into `~/.claude`, `~/.codex` and `~/.gemini`. Decided closer to release; the website comes after the app.
- Naming: "Dynamic Island" is Apple's term; we do not use it in the name or marketing.
- Antigravity: the hook fires on every matching action, not only those that need permission. Actions that only read never reach us (decided). For actions that change something, two things are settled when connecting Antigravity: whether every one goes to the panel, and what happens while the app is not running — always ask (`force_ask`, the current rule) or fall back to the IDE's own mode, as if we were not installed.
