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
- **Mac with a notch, no Alcove-like app:** our own black panel, one shape with the notch. Collapsed: Notch's face to the left of the camera, a number or a check to the right — never words, there is no room for them. Expanded: the request. With no agent running, nothing is drawn.
- **Mac without a notch, or an external display:** a small island of our own — a black pill just below the menu bar with the same face and number, visible only when there is something to show. A request expands it into the same panel with all corners rounded.
- **Alcove (or a similar app) is running:** items 1–7 below — the notch belongs to it, we live in the menu bar, requests appear above everything.

1. **Normally — only the menu bar icon** (Alcove mode). The notch and its panels belong to Alcove, however wide it expands. We show a monochrome icon on the right, like other apps: Notch's outline. Icon states — see item 8. A click opens a menu: agents with status, Quiet mode, Connect agents…, Settings…, Quit.
   **Close ≠ quit.** The app has a window (settings, connecting agents). While it is open, the app is in the Dock and ⌘Tab. Closing the window (red button, ⌘W, or ⌘Q while the window is open) removes the Dock icon, but the app keeps running in the menu bar: requests still arrive. Only Quit in the icon's menu stops it completely. After a full quit, agents ask in their own windows as usual — nothing is ever allowed silently.
2. **A permission request appears above everything.** A black panel slides out of the notch, above Alcove even when it is expanded. Several requests queue up ("1 of 3" to the right of the camera). Once answered, the panel disappears. A request that ends elsewhere (answered in the agent, cancelled, agent closed) disappears too. Buttons ignore clicks for the first half second, so a click aimed at another window cannot approve anything. Questions that need more than yes or no (a choice, a plan to review) go straight to the agent's window. From top to bottom:
   - agent and project, small;
   - **what it wants to do, the largest text on the panel** — the command, file or address you are deciding about. A file edit adds a short diff below;
   - one quiet line of explanation. Claude Code and Codex send a description with a command, and we show it. These are the agent's own words: they never replace the command and never affect whether it counts as dangerous;
   - Deny and Allow, with their keys;
   - "Don't ask again for …" and "Answer in agent window" as small text buttons. The first one appears only when Claude Code itself suggests a rule for this very action, and it quotes that rule. Claude Code's other suggestions (switch the mode, open a folder) allow more than the panel shows, so we never offer them. Codex and Antigravity do not accept a lasting rule from a hook.
3. **Dangerous actions** (rm, git push, sudo and the like): the dangerous part of the command is coral, the explanation is our own warning, Deny is the bright button, and Allow has to be held for 0.9 s (so does its key; with VoiceOver it asks once more instead). Letting go early does nothing. There is no "Don't ask again".
4. **Task finished** — a macOS notification that respects Do Not Disturb.
5. **Overview** — a click on the menu bar icon or a hotkey (configurable, default ⌃⌥I). We do not use hover over the notch: it belongs to Alcove. One row per session, **project first**, then the agent: with three Claude Code sessions open, the project is what tells them apart. Under it the current task; on the right, plan steps (where the agent has a plan) and time. Whoever is waiting for you is on top, on a tinted card, with Deny and Allow right in the row (the half-second guard starts again whenever rows move); a dangerous request opens the panel instead.
6. **Quiet mode** (full-screen app, Do Not Disturb): the panel does not slide out by itself; the request waits and a notification reminds you. When quiet mode ends, the panel appears; when you open the agent's own window first, the request moves there, because until then the agent shows no sign that it is waiting.
7. Panel keys: allow, deny, don't ask again (configurable, default ⌃⌥Y / ⌃⌥N / ⌃⌥A). They work only while a request is on screen. Plain ⌥ is not used: ⌥N starts ñ and ã on many layouts, and typing a letter must never answer an agent.
8. **Mascot — Notch**, a bat drawn with one line: pointed ears, a small peak on the forehead, two eyes. No mouth, pupils or fur. The head is black, so on the panel it looks drawn on the notch itself. Only the eyes change: closed (nobody needs you), open (agents work), wide (your answer is needed), squinting (allowed). The menu bar icon is the same outline: eyes closed, eyes open, wings spread, a check mark.
9. **App icon:** the same head as a black silhouette with white eyes on lavender, under a black notch. The silhouette stays readable at 16 px, where the outline does not. Built in layers in Icon Composer.

**Sizes.** The notch differs between Macs and display scales (220 × 38 pt on the test machine), so its size is always read from the system and nothing is ever placed under it. The panel is 480 pt wide, or the notch plus 100 pt on each side if that is more. The top row is as high as the notch and holds the face and the counter; content starts right below.

**Colours.** One accent, lavender `#A99CFF` with `#120E2B` text on it, means "yes" and "yours to answer". Coral `#FF8A78` means danger and nothing else. Everything else is black, white and grey: agents are named in text, without coloured tiles or coloured statuses. Panel `#000`, secondary text `#A09EAE`, Deny `#24232C`, inner boxes `#17161D`, waiting row `#1C1930`, hold button `#38150F` filling with `#B33A26`. Diffs keep green and red, with + and − signs.

## Motion

Everything that appears, disappears or changes size is animated. The app is not finished without it. Timings below are starting points, tuned on a real Mac.

- **Springs, not linear transitions.** Expanding: `.spring(duration: 0.4, bounce: 0.16)`. Collapsing: `.spring(duration: 0.32, bounce: 0)`. A new request in the middle of an animation continues from where the shape is now.
- **The panel grows out of the notch** (or the pill, or the system island): one continuous shape changes width, height and corner radius — never "a new window on top".
- **The wing.** While the panel moves, its bottom edge stretches into four scallops, like the edge of a bat's wing, and settles into a straight line. Their depth follows the speed of the edge (about 1.3 % of it, 20 pt at most), so at rest there is nothing to see.
- **Content** follows the shape after ~70 ms: a fade, an 8 pt slide and a 5→0 pt blur over 0.3 s, clipped to the shape.
- **Collapsed ↔ expanded ↔ next request in the queue** — one morphing shape; text changes smoothly (`contentTransition(.numericText)` for counters, cross-fade for text).
- **Notch:** blinks every few seconds; while the panel is open its eyes follow the pointer; after Allow it squints and nods, after Deny it shakes its head.
- **The answer** shows as a check or a cross to the right of the camera for about 1.5 s, then the panel is gone. No coloured flashes.
- **Menu bar icon:** a state change is a short morph (wings unfolding), not an abrupt image swap; "done" draws its check mark as a stroke.
- **Buttons:** pressing scales to 0.97 and springs back; the hold button fills from left to right while held and empties in 0.16 s when released.
- **Haptics** on the trackpad (`NSHapticFeedbackManager`) when a request appears and when it is answered — optional.
- **Respect system settings:** Reduce Motion replaces springs with short cross-fades, drops the wing and keeps Notch still; Reduce Transparency removes blur.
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
- System Dynamic Island: the mockup shows our panel inside it, but the system decides its size and layout, and that has not been seen on a real PROLED Mac yet.
- Naming: "Dynamic Island" is Apple's term; we do not use it in the name or marketing.
- Antigravity: the hook fires on every matching action, not only those that need permission. Actions that only read never reach us (decided). For actions that change something, two things are settled when connecting Antigravity: whether every one goes to the panel, and what happens while the app is not running — always ask (`force_ask`, the current rule) or fall back to the IDE's own mode, as if we were not installed.
