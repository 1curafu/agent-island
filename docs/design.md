# Agent Island — product design

_Updated 2026-12-24. Mockups are kept outside this repository. Manual check results: `checks.md`._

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

**The idea: eyes in the dark.** The app is black, like the notch it lives in, and it talks with a pair of eyes: closed — nobody needs you, open — an agent is working, amber — an agent waits for you. The panel itself is the animal, a bat: the notch is its body, and its wings show only while it moves. The same eyes are the status in every list and the switches in Settings. So there are no status dots, badges, coloured tiles, cards or gradients anywhere, and colour appears only when it means something.

**Display modes per Mac.** The app picks a mode at launch and whenever displays change; Settings can override it ("Auto / Own panel / System island only"). The menu bar icon is present in every mode.

- **MacBook Pro with the camera hole-punch (PROLED, macOS 27):** the notch area belongs to the system Dynamic Island. We draw no window of our own there; a request is shown as a Live Activity in the system island. If buttons inside a Live Activity do not work on the Mac, a click on the island opens our panel below it.
- **Mac with a notch, no Alcove-like app:** our own black panel, one shape with the notch. Collapsed: a pair of eyes to the left of the camera; to the right the icon of the app where somebody waits, their number when there are several, or a check — never words, there is no room for them. Expanded: the request. With no agent running, nothing is drawn.
- **Mac without a notch, or an external display:** a small island of our own — a black pill just below the menu bar with the same eyes and number, visible only when there is something to show. A request expands it into the same panel with all corners rounded.
- **Alcove (or a similar app) is running:** items 1–7 below — the notch belongs to it, we live in the menu bar, requests appear above everything.

1. **Normally — only the menu bar icon** (Alcove mode). The notch and its panels belong to Alcove, however wide it expands. We show a monochrome icon on the right, like other apps: the panel in small. Icon states — see item 8. A click opens **our own menu**, a black panel that grows out of the icon: the same agent rows as in the overview (a waiting request can be answered right there), then Quiet mode, Settings and Quit. It works like a system menu: a click outside or Esc closes it, arrow keys and Return move through it, VoiceOver reads it.
   **Close ≠ quit.** The app has a window (settings, connecting agents). While it is open, the app is in the Dock and ⌘Tab. Closing the window (red button, ⌘W, or ⌘Q while the window is open) removes the Dock icon, but the app keeps running in the menu bar: requests still arrive. Only Quit in the icon's menu stops it completely. After a full quit, agents ask in their own windows as usual — nothing is ever allowed silently.
2. **A permission request appears above everything,** unless you are in the app that asks (item 4). A black panel slides out of the notch, above Alcove even when it is expanded. Several requests queue up ("2 more", in amber, at the end of the explanation line). Once answered, the panel disappears. A request that ends elsewhere (answered in the agent, cancelled, agent closed) disappears too. Buttons ignore clicks for the first half second, so a click aimed at another window cannot approve anything. Questions that need more than yes or no: item 4. From top to bottom:
   - the agent to the left of the camera, the project to the right;
   - the eyes beside the text, amber, at the height of the command. They come down there from beside the camera, glance at the command, then look at you;
   - **what it wants to do, the largest text on the panel** — the command, file or address you are deciding about. A file edit adds a short diff below, across the full width. The line of explanation then says what becomes of the file: "Create a file", "Replace the whole file", "Edit a file, 3 places";
   - one quiet line of explanation. Claude Code and Codex send a description with a command, and we show it. These are the agent's own words: they never replace the command and never affect whether it counts as dangerous;
   - a checkbox, "Don't ask again about …". It is a condition of the answer, not a third answer, so it sits with the text and not among the buttons; when ticked, Allow reads "Always allow". It appears only when Claude Code itself suggests a rule for this very action, and it quotes that rule. Claude Code's other suggestions (switch the mode, open a folder) allow more than the panel shows, so we never offer them. Codex and Antigravity do not accept a lasting rule from a hook;
   - three buttons that follow the shape of the panel: the icon of the app the agent runs in ("answer there"), Deny, Allow. Their keys show while ⌃⌥ is held, or always if switched on in Settings.
3. **Dangerous actions** (rm, git push, throwing away changes, publishing, sudo and the like, and edits of files that later run by themselves or give the agent more rights: shell profiles, keys, agent settings, git hooks): the dangerous part of the command is red, the explanation is our own warning, Deny is the white button, and Allow has to be held for 0.9 s (0.5–2 s in Settings; the same for its key). Letting go early, or leaving the button, does nothing. Who can only press (VoiceOver, Switch Control) presses twice, at least 0.9 s apart. Where the red words may be out of sight, in a long command or a patch, the warning quotes them. What counts as dangerous is judged by the command itself, however it is written; what cannot be read counts too. There is no "Don't ask again".
4. **An agent asks you something** — also in an automatic mode, where hardly any permission request comes.
   - **A question with choices** is answered on the panel, but with all of them it takes a third of the screen, so it comes small: the question itself without what leads up to it, how many choices there are, "Later" and "Choose". After 10 s it goes behind the eyes. "Choose" or a click on the eyes unfolds it: the whole question, below it one row for each choice, with its description and a number. Unfolded it stays. A click sends the answer. With several questions, or where several choices may be ticked, a white button below leads on. The last row, "Answer in your own words", opens the agent's window, and "Later" at its end puts the question behind the eyes.
   - **While you are in the app of the agent that asks,** nothing opens, neither a question nor a permission request: it stands there as well. The eyes look out at the notch and blink a few times, with the icon of that app on the other side of the camera, also beside a notch app, where they go again after five and a half seconds. A click on them opens what waits. A panel that is open leaves when you go to that app. Codex shows nothing in its window while it waits for us, so a request of the very session you look at goes back to it at once.
   - **A question in words, a plan to review or access to an app** can only be answered there. The panel shows who asks and what, with "Later" and "Answer in …". Access to an app can be refused right there, with "Deny" in place of "Later", but never given: that is up to the agent's window, and "Continue in …" leads to it. It goes back into the eyes by itself after 10 s; in the app of that agent only the eyes tell of it. A question the session you look at has just ended with does not call at all. They stay until you have answered or have been there. A question or a request nobody has answered for almost ten minutes stays behind the eyes as well, because the agent's window still asks.
   - Permission requests always go first. An answer to a question never allows anything.
   **Task finished** — a macOS notification that respects Do Not Disturb (later in milestone 3).
5. **Overview** — a click on the menu bar icon or a hotkey (configurable, default ⌃⌥I). We do not use hover over the notch: it belongs to Alcove. One row per session, **project first**, then the agent: with three Claude Code sessions open, the project is what tells them apart. Under it the current task, with plan steps where the agent has a plan ("Writing tests, 3 of 5"); eyes on the left, time on the right. Whoever is waiting for you is on top, with amber eyes and with Deny and Allow right in the row (the half-second guard starts again whenever rows move); a dangerous request opens the panel instead.
6. **Quiet mode** (switched on in the menu, Do Not Disturb, or a full-screen app that keeps the display awake: a film, a presentation, a call): the panel does not slide out by itself. An editor, a terminal or a page with text in full screen is not quiet, because that is how many people work; the request waits and a notification reminds you. When quiet mode ends, the panel appears; when you go to the agent's app first, the request moves there, because until then some agents show no sign that they are waiting. A request that comes while you are in that app waits like any other: the agent may be in another tab. Where no other app owns the notch, a strip stays there meanwhile, with amber eyes and the number of requests; a click on it, on the notification, on "Show request" in the menu or on the app in Finder opens the panel. The notification says which agent waits and in which project, never what for. If you have not allowed notifications, the menu says so and leads to System Settings; where no strip can stay either, such an agent asks in its own window at once.
7. Panel keys: allow, deny, tick "don't ask again" (configurable, default ⌃⌥Y / ⌃⌥N / ⌃⌥A). They work only while a request is on screen. Plain ⌥ is not used: ⌥N starts ñ and ã on many layouts, and typing a letter must never answer an agent.
8. **Mascot — Notch, a bat that is the panel.** There is no drawn character: no head, ears or outline, only two upright eyes on black. They are closed (nobody needs you), open and white (agents work), larger and amber (your answer is needed) or squinting (allowed). The bat is seen for a moment, when the panel opens or closes and its edge turns into wings. A drawn outline head was tried and dropped: with folded wings it read as a cat and looked stuck on.
   **The menu bar icon** is the panel in small, in one colour: a rounded outline with closed eyes, open eyes or a check mark. It is filled, with the eyes cut out, only while somebody waits for you.
9. **App icon:** two amber eyes on black, nothing else. It holds at 16 px. Built in layers in Icon Composer.
10. **Settings — a window of our own**, with a sidebar and no system form controls. Our live panel sits at the top of the content, at the notch, at real size, and every setting is seen on it at once: move the hold slider and try the button above it. Below are plain rows without boxes or icon tiles, one control each.
    - General (where requests appear, shown as three small screens; open at login; full screen; Do Not Disturb; the eyes follow the pointer), Requests (explanation, diff, sound, reminder), Dangerous commands (hold time, the list), Keys (each shortcut can be changed: click it and press the new one; it needs two modifiers, or one that types nothing, says so when another app holds it, and can be set back; show them always);
    - Claude Code, Codex, Antigravity — each with its eyes in the sidebar, asleep until connected. A page says which file gets an entry before anything is written, and has Connect / Disconnect and Test, which shows a harmless test request;
    - About.
    The switch is an eye: closed on grey, open on amber. Light and dark appearance follow the system; the panel stays black in both.

**Choices.** Rows without boxes, like every list here: label 15/20 semibold, description 13/18 grey, both at 85 pt, the number in SF Mono 13 ends at 71 like the line numbers of a diff, at least 54 pt high. Under the pointer a capsule in `#262626`, 8 pt from the edges, and the number turns amber. Where several can be ticked, the box of "Don't ask again" stands in place of the number.

**Sizes.** The notch differs between Macs and display scales (220 × 38 pt on the test machine), so its size is always read from the system and nothing is ever placed under it. The panel is 480 pt wide, or the notch plus 100 pt on each side if that is more; bottom corners 34 (without a notch, all corners 32). The top row is as high as the notch; content starts right below. The eyes are 16 pt high beside the camera and 22 beside the command (amber ones 12 % larger); each is an ellipse 0.63 as wide as it is high, centres 1.18 heights apart; the text column starts at 85 pt. The command is SF Mono 17/24, the explanation 13.5. Diffs are SF Mono 12.5 in rows of 22, number and sign end at 71 pt, the text starts at 85; long lines wrap. Anything longer than 160 pt scrolls (less on a small screen, so that the buttons never end up below its edge), and the line of explanation says how long it is. Buttons are 50 pt high, 8 from the edge and 6 apart, with corners of 12 inside and 26 where they touch the corner of the panel. Section titles in Settings are SF Pro Expanded; everything else is the system font.

**Colours.** Black `#000`, white, neutral grey `#A6A6A6` for secondary text and `#262626` for fills. Amber `#FFC63D` means "waiting for you" or "switched on" and nothing else. Red `#FF5B45` means danger and nothing else; the hold button is `#3B130D` filling with `#D93A24`, the warning line `#FFA294`. Allow is white. Diffs keep green and red, with line numbers and − / + signs: removed `#FFA294` on 17 % red, added `#93E3B0` on 15 % green `#4CC97A`, unchanged lines grey, "⋯" where lines are left out. Agents are named in text, never by colour. Nothing is told by colour alone: the eyes change shape too.

## Motion

Everything that appears, disappears or changes size is animated. The app is not finished without it. Timings below are starting points, tuned on a real Mac.

- **Springs, not linear transitions.** Expanding takes 0.4 s with a damping of 0.84, collapsing 0.32 s without any swing: smaller than the notch, the panel would not cover it. A new request in the middle of an animation continues from where the shape is now, at the speed it has.
- **The eyes fly with the panel.** When a request opens they turn amber, move from beside the camera to beside the command and stretch a little along the way; on close they go back. Their own springs, a little looser than the panel's: 0.46 s, damping 0.8 across and 0.74 down. They start near the left edge of the notch or the pill, not in the middle: from there they would fly across the command. Once there, a short glance at the command (from 260 to 900 ms), then at you.
- **The panel grows out of the notch** (or the pill, or the system island): one continuous shape changes width, height and corner radius — never "a new window on top". The pill also fades, in 0.12 s when it comes and in the last 0.18 s when it goes; at the notch black grows out of black.
- **The wing.** While the panel moves, its bottom edge stretches into four scallops, like the edge of a bat's wing, and settles into a straight line. Their depth follows the speed of the edge (1.4 % of it, 20 pt at most, and never more than 0.4 of a scallop's width: on the small pill deep ones look like teeth), so at rest there is nothing to see. While the panel closes, they bulge by up to 8 pt instead.
- **Content** follows the shape in order: the top row and the command after 60 ms, the explanation after 90, the buttons after 190 — a fade, a slide of 10 pt and a blur of 4 pt over 0.32 s (the buttons 0.24 s), clipped to the shape. It moves along with the left edge of the panel, so that the names are never cut off at the start and the eyes stay beside the text. It leaves in 110 ms, before the panel gets small.
- **The shadow** of the open panel is black at 34 %, 22 pt wide and 10 down. It grows with the panel; what is only a strip is part of the menu bar and has none.
- **Collapsed ↔ expanded ↔ next request in the queue** — one morphing shape; text changes smoothly (`contentTransition(.numericText)` for counters, cross-fade for text).
- **Eyes:** they blink every 3 to 7 seconds, twice in quick succession when they call you, never in step with each other; on the open panel, after their glance at the command, the large ones follow the pointer (by up to 3.2 across and 3.4 up or down, of the 24 they are high, once it is 70 pt away). Status changes open or close them. After Allow they squint and nod (5 down), after Deny they turn white and shake from side to side (6), both in 0.46 s. With another request in line they do that on the open panel and go back to waiting after 0.7 s.
- **Lists:** when someone starts or stops waiting, rows slide to their new places.
- **Menu:** grows out of the menu bar icon in 0.26 s and goes back into it.
- **Settings:** the selection slides along the sidebar, the page rises by 8 pt, the switch's eye opens as it moves, the live panel plays its real animation on every change.
- **The answer** to the last request: the panel closes into a strip as high as the menu bar, 46 pt wide on each side of the camera, with the eyes on the left and a check or a cross on the right, drawn like with a pen in 0.26 s. 1.5 s after the answer the strip goes back into the notch; without a notch the small pill fades. A request that ended in another way closes without a mark. No coloured flashes.
- **Menu bar icon:** a state change is a short morph (the outline fills up when somebody waits), not an abrupt image swap; "done" draws its check mark as a stroke.
- **Buttons:** pressing scales to 0.97 and springs back; the hold button fills from left to right while held, empties in 0.16 s when released and stays full once it has allowed. The fill stays with Reduce Motion: it says how long is left.
- **Haptics** on the trackpad (`NSHapticFeedbackManager`) when a request appears and when it is answered — optional.
- **VoiceOver** announces a request when it comes to the front: the agent, the command (its first 300 characters and then how long it is) and the explanation. The panel never takes the keyboard, so nothing else would tell.
- **Respect system settings:** Reduce Motion replaces springs with cross-fades of 0.16 s, drops the wing and the flight, and the eyes only change state; Reduce Transparency removes blur.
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

- Final timings — by feel on a real Mac, starting from the ones above.
- The list of "dangerous" commands — a starting set, configurable afterwards.
- Where settings live (UserDefaults is enough).

## Open questions

- Distribution: the code is open under GPL-3.0. Whether the finished app is also sold, directly (Developer ID + notarization) or in the Mac App Store, is open. The App Store is the hardest path: it requires the sandbox, while the app has to write hook settings into `~/.claude`, `~/.codex` and `~/.gemini`. Decided closer to release; the website comes after the app.
- System Dynamic Island: the mockup shows our panel inside it, but the system decides its size and layout, and that has not been seen on a real PROLED Mac yet.
- Naming: "Dynamic Island" is Apple's term; we do not use it in the name or marketing.
- Antigravity: the hook fires on every matching action, not only those that need permission. Actions that only read never reach us (decided). For actions that change something, two things are settled when connecting Antigravity: whether every one goes to the panel, and what happens while the app is not running — always ask (`force_ask`, the current rule) or fall back to the IDE's own mode, as if we were not installed.
