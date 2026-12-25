# Manual checks

_Run 2026-12-17 on a MacBook Pro with a notch, macOS 27.3, Alcove installed. Agent versions: Claude Code 2.1.349, Codex CLI 0.172, Antigravity CLI 1.5.32 plus the Antigravity app, Codex in the ChatGPT app, Zed. A throwaway test hook logged every call and answered silent / allow / deny / hang / garbage / exit 1 on demand. Hooks were set per project only; no global agent config was changed except Codex's hook-trust entries for the test folder._

## Summary

| Question | Answer |
|---|---|
| Claude Code: no decision from `PermissionRequest` → normal prompt? | **Yes**, right away. A hanging hook → prompt after the hook timeout. Garbage → prompt. |
| Codex: the same? | **Yes.** Also for a hook that exits 1. |
| Antigravity: what is the safe reply? | **`force_ask`, not `ask`.** In Auto mode `ask`, silence, a hang, garbage and a crash all let the command run. |
| Do the desktop apps run the same hooks? | **Yes** for Claude Desktop (Code tab), Codex in the ChatGPT app and the Antigravity app — same events, same JSON. |
| Zed | **Out of scope as an agent host:** agents are run as CLIs in Zed's terminal, which behaves like any terminal. Zed's agent panel skips `PermissionRequest` (see below). |
| Can our panel sit above Alcove? | **Yes, but not by window level.** Alcove's windows live in a separate system layer, above every ordinary window whatever its level. A layer of our own one step higher works (corrected 2026-12-23, see below). |
| Live Activities on macOS 27.3 from a non-sandboxed app? | **Yes**, with a working button path (details below). |

## Claude Code (CLI and Claude Desktop)

- Every tool call fires `PreToolUse`, then `PermissionRequest` if the tool needs approval.
- `PermissionRequest` with no output → the normal "Do you want to proceed?" prompt appears at once.
- Hook hangs → Claude waits for the hook timeout, then shows the normal prompt.
- Invalid JSON → normal prompt.
- `allow` → the tool runs without a prompt. `deny` + `message` → the tool is blocked and the agent sees our message.
- A `Bash` request carries the agent's own `description` of the command next to `command` (Codex sends one too).
- `permission_suggestions` rarely fit an "always" button: five of six logged requests offered only `addDirectories` and `setMode: acceptEdits`, both wider than the command on screen. One (Claude Desktop) also had an `addRules` entry with the exact command, saved to the project's local settings. **Only `addRules` may be offered.**
- Claude Desktop's Code tab loads the project's `.claude/settings.local.json` hooks and sends the same JSON (a few extra fields such as `effort` and `context_window`).
- **Changed by 2.1.357:** the CLI shows its own prompt *while* the hook is waiting, and whoever answers first decides. Answering "Yes" in the terminal does not end our hook: it waits on until the session closes or the hook times out. Esc does end it. No event says "allowed in the terminal", so the app watches the session's later events instead (see milestone 1 below).

## Codex (CLI and the ChatGPT app)

- Project hooks (`.codex/hooks.json`) run only after the user trusts them (`/hooks` in the CLI, Settings → Hooks in the app). Trust is stored per hook hash, so **any change to our hook entries asks for trust again** — HookInstaller must explain this.
- `PermissionRequest` silent / garbage / exit 1 → normal prompt. Hang → prompt after the timeout. `allow` and `deny` work ("Blocked by hook" with our message).
- Replying with `PermissionRequest`-shaped JSON to `PreToolUse` or `Stop` is reported as "hook failed: invalid JSON". **The bridge must print nothing for every event except `PermissionRequest`.**
- The ChatGPT app's Codex tab shares `~/.codex` (config, hook trust, session history) with the CLI and sends the same hook JSON.
- The Codex CLI also tells the terminal it is waiting for approval with an escape sequence (`OSC 7501 … kind=permission`). Not needed now; noted as a possible status signal.

## Antigravity (CLI and the Antigravity app)

- `hooks.json` is stricter than the docs suggest: top-level keys are hook names; events with a matcher use `{"matcher", "hooks": [...]}`, events without one (`PreInvocation`, `Stop`) take `{"type":"command","command":...}` directly. **One invalid entry disables the whole file** and only a log line says so. HookInstaller must validate before writing.
- In Auto mode: no output, `{"decision":"ask"}`, a hang past the timeout, invalid JSON and exit 1 **all let the command run**. Only `{"decision":"force_ask"}` shows the IDE's own prompt. `deny` blocks with our reason.
- **Change to the design: the bridge's fail-safe reply for Antigravity is `force_ask`**, and the bridge must answer before Antigravity's timeout, because a hook that times out counts as allow.
- The Antigravity app runs the same workspace hooks with the same JSON.

## Zed

- Decision: Zed's agent panel is not supported. Agents run as CLIs inside Zed's terminal, which is covered by the CLI results above; WindowFocuser brings Zed forward like any terminal app.
- For the record: Claude Code started from Zed's agent panel runs `PreToolUse` and `Stop`, but even in `default` mode no `PermissionRequest` fired — Zed handles approval itself, so the panel could only show status there.

## Alcove

- Alcove owns two transparent 624×320 windows at the notch, at levels 2147483628 (the shielding level) and 2147483629. They never move or resize; the expanded island is drawn inside them.
- **Corrected on 2026-12-23** with a throwaway test window: the highest allowed window level (2147483631) does *not* put a window in front of Alcove. Alcove keeps its windows in a private window-server space with absolute level 400; ordinary windows are in spaces of level 0, and the space decides first.
- A space of our own (`CGSSpaceCreate`, `CGSSpaceSetAbsoluteLevel`, private API) with level 401 or 500 puts our window in front, and clicks go to it. A level of 1000 or the maximum is silently ignored and becomes 0. The window did not take focus or activate our app.
- An ordinary window *behind* Alcove still receives clicks wherever Alcove's window is transparent. So without the private API the panel stays usable and is covered only by what Alcove draws.
- Measured by window order and hit-testing, with Alcove collapsed. Still to see by eye: Alcove expanded, a full-screen app, the lock screen (a space this high can show above it).

## Live Activities (macOS 27.3)

Tested with a small non-sandboxed app signed locally (no developer account), with a widget extension.

- `Activity.request` works; the activity stays active; updates arrive in 1–7 ms.
- On a Mac without the system island, the compact presentation is a dark pill in the menu bar; a click expands the lock-screen presentation (not the `DynamicIsland` expanded regions).
- `Button(intent:)` with a **`LiveActivityIntent`** (runs in the app): never fired with local signing. Retest with Developer ID before relying on it.
- `widgetURL` tap: did not open the app.
- `Button(intent:)` with a plain **`AppIntent`**: works; it runs in the sandboxed widget extension.
- The extension reaches the app with a **Darwin notification** (`CFNotificationCenterGetDarwinNotifyCenter`) in about 6 ms, sandbox or not.
- Activities started by an app that was then killed stay on screen. The same app relaunched from the same path (even a newer build) finds them in `Activity.activities` and can end them; a different copy of the app cannot. The app must end its activities on quit and end leftovers at launch.

**Resulting design:** the widget's Allow / Deny buttons are plain `AppIntent`s that post a Darwin notification naming the request; the app answers the bridge. Darwin notifications carry no payload and any process can post one, so the name alone must never approve anything: it only tells the app to act on a request it already shows, and requests carry an unguessable id.

## Changes to the docs from these checks

- `architecture.md`: Antigravity fail-safe is `force_ask`; the bridge stays silent on every non-`PermissionRequest` event; Antigravity config validation; Codex hook trust; NotchPanel window level; Live Activity buttons via `AppIntent` + Darwin notification.
- Still open: `LiveActivityIntent` with Developer ID signing; the real system island on a PROLED Mac.

## Milestone 1 with real agents (2026-12-24)

Claude Code 2.1.357 and Codex CLI 0.172, driven in a terminal against the real server, queue and panel; the buttons on the panel were pressed by a test stand built from the app's own sources.

| Case | Claude Code CLI | Codex CLI |
|---|---|---|
| Allow | the command runs | the command runs |
| Deny | blocked, the agent sees our message and does not retry | blocked |
| Answer in the agent's window | its own prompt is there and works | its own prompt appears and works |
| Esc in the agent | the panel closes at once | the panel closes at once |
| Answered in the terminal | the panel closes when the tool has run | not possible, the CLI shows nothing while the hook waits |
| Quit the app with both waiting | its own prompt works | its own prompt appears |
| App not running | its own prompt at once | its own prompt at once |

- Claude Desktop (Code tab): allow and deny from the panel work the same way. A request that is handed back is asked in its own window, and nothing runs before the answer there. Answered in that window while it is on the panel, it leaves the panel as soon as the tool has run.
- Quitting the app with a request open, and Esc in the agent, were checked in the CLIs only. The desktop apps use the same hook.
- Two agents at once share one queue; each answer reached the right one.
- Claude Code fires `PermissionRequest` for `AskUserQuestion` and `ExitPlanMode` too. Handing it back shows its own question or plan dialog, as wanted.
- **Hooks Claude Code needs besides `PermissionRequest`:** `PostToolUse`, `PostToolUseFailure`, `PostToolBatch`, `Stop`, `SubagentStop`, and since milestone 2 `Interrupt` and `UserPromptSubmit`. Without them a request answered in the terminal stays on the panel.
- Known gap, closed in milestone 2: a long command allowed in the terminal kept its request on the panel until it finished.
- The panel on a real notch: above Alcove's windows, over a full-screen window, never takes the keyboard, clicks beside it reach the windows below. A 95 KB command opens in 0.18 s.
- **Codex in the ChatGPT app:** allow, deny and handing back work. Requests reach the panel in the "Approve for me" mode too. There, a request handed back goes to Codex's own automatic review, which may allow it without asking anybody.
- **A real mouse:** Allow, Deny and the window icon each answer the right request. A click next to the panel reaches the window behind it, and the app in front stays in front.
- **Displays,** on a 1920 × 1080 @1x monitor above a laptop with a notch, and on virtual ones at 1920 × 1080 @2x, 2560 × 1440 @1x and 1280 × 720 @1x:
  - With a notch the panel stays there, whichever display you work on, also when a display is plugged in or unplugged while a request is open.
  - Without a notch (simulated) it appears on the display you work on, 8 pt below its menu bar. When the cable of that monitor is pulled, the open request is on the other display within 20 ms and can be answered there.
  - Between the monitor and the notch, as when the lid is opened or closed (simulated), the open panel changes its shape as well.
  - With the camera's size at 1024, 1352, 1512 and 1800 points of width (the first three simulated), nothing is drawn under it.
- **Release builds:** a library that says "allow", injected with `DYLD_INSERT_LIBRARIES`, takes over a debug build of the bridge started directly, but not a release build, whether signed ad hoc or with a certificate. Xcode gave release builds the `get-task-allow` entitlement, which lets a debugger attach; it is now left out.
- **Alcove expanded** (by eye): the panel stays on top of it.
- **The real lock screen:** macOS reports the lock about 0.2 s after it has happened. The panel is gone within 5 ms of that report; in the time before, Allow and Deny already refuse, because they ask the system. After 15 s locked the request came back and could be answered.

## Before milestone 2 (2026-12-24)

Small probes on macOS 27.3 with Claude Code 2.1.358, a laptop with a notch and a monitor, and a look at the current hook documentation. No app code was involved.

- **Allowed in the terminal:** Claude Code still leaves the hook waiting. About half a second after the answer it adds a line `{"type":"call-started","sessionId","toolUseId","name","input"}` to the session's transcript, whose path is in every event, and starts the shell. In the CLI all 14 commands that were allowed and ran have the line, and none of the 13 that were refused. Commands that only read do not get one, nor do web searches and connected tools. Claude Desktop writes it as well; how soon after an answer there has not been measured. The transcript is not a documented interface.
- **Refused in the terminal** (2.1.358): "No" ends the hook at once, like Esc. "No" with a comment leaves it waiting, but `PostToolBatch` follows within 0.1 s, and that takes the request off the panel.
- **New events** (documentation): `Interrupt`, since 2.1.335, reports Esc. `PermissionRequest` still has no `tool_use_id`.
- **Rules** (documentation): a command with `*` in it, saved as a rule, is read as a pattern and allows more than that command.
- **Hotkeys:** ⌃⌥Y, N, A and I can be registered without any permission. Y is another physical key on a German layout than on a US one, and Cyrillic layouts have no such letter at all.
- **Full screen:** the type of a display's current space tells it (private API). Neither the public window list nor the behaviour of our own window does: below the notch a full-screen window has the same frame as a large one.
- **What keeps the display awake** is public (`IOPMCopyAssertionsByProcess`), with the process that asks for it. `caffeinate` does it too, so only the full-screen app's own request may count.
- **Do Not Disturb:** the system's file is closed without Full Disk Access. `INFocusStatusCenter` needs the user's permission and, as far as developers report, the entitlement for communication notifications; Focus filters are reported broken on macOS. To try again with a Developer ID.

## Milestone 2 (from 2026-12-24)

- **Allowed in the terminal,** with the app, the real bridge and a transcript written by hand: the bridge is let go 2 ms after the `call-started` line and the panel is gone after its closing animation. Of two equal requests only the one that started leaves. A request without a transcript leaves when its tool has run, as before. The transcript is closed again when nothing waits. With Claude Code 2.1.358 in a terminal (by the owner): after "Yes" there the panel left at once, and the command ran on for 30 s. Still to do with Claude Desktop.
- **One shape that moves,** filmed at 60 frames a second and looked at frame by frame, at the notch and as a pill: opening, the next request with another height, closing, a request taken back while the panel opens, a new one while it closes. With Reduce Motion everything only fades, the shadow too. The clicks, the first half second, the lock screen, a full-screen app and the panel moving to another display with a request open still work as in milestone 1. The window never stays behind: requests taken back after 0 to 40 ms, displays changing at any moment of opening or closing, and four rounds of all that at random.
- **Whose click:** a point just outside a rounded corner and points in the shadow, below and beside, belong to the window behind.
- **Time per frame:** 0.3 ms of work on the main thread, of 8.3 ms at 120 Hz. A command of 95 KB takes 130 ms to lay out before the panel starts to move, and nothing after that. Dropped frames were not measured with Instruments yet: its recording could not be opened.
- **The eyes and the answer,** filmed and looked at frame by frame at the notch, as a pill and with Reduce Motion: they light up, fly down, glance and look back; nod with a check, shake with a cross; with another request in line they react on the open panel. "Answer there" and requests that end elsewhere leave no mark. A new request 30, 600 and 1550 ms after an answer opens the panel again and can be answered. The lock screen takes the strip away at once, displays that change do not disturb it. The pointer is listened to only while a request is open.
- The first version took the panel away at the notch without its closing movement: with nothing to fade, SwiftUI reports the end of the animation at once. The stand now counts the sizes the panel goes through while it leaves.
- **Dangerous requests,** with synthetic presses at the notch, as a pill and with Reduce Motion: a click, a hold of 0.8 s, a hold that leaves the button and a press that began on Deny allow nothing. Held, the request is allowed after 0.91 s, before the finger leaves. A finger that trembles still allows. A press that began in the first half second counts for nothing. A hold ends with the request it was meant for, and when the screen locks; keeping the button pressed allows one request and not the next. Through the accessibility tree the first press on Allow only asks, a double press does not allow, a second one after a second does.
- **Reading commands:** 360,000 random command lines, made of everything that means something to a shell, crash nothing, take at most 5 ms each, and never hide an `rm` that stands before them. Built from one short piece repeated up to 99 KB, 35 different ones, they take 15 to 60 ms in a release build, after the review below 15 to 140 ms. Trying this found three endless or exploding cases (`<<a`, `$((`, `find -exec` in itself) that the tests now cover.
- **An automated security review** of that commit named nine ways around it, and all of them worked: braces (`{/bin/rm,-rf,x}`), variables with several values, `eval a='1; rm x'`, patterns and odd letters in file names, `git -c alias.x='!…'`, `source /dev/stdin`, `node --eval=…`, pipes in awk. They are closed and tested, together with others of their kind that turned up on the way, such as `=(…)` in zsh and `xargs env`. Random commands with these signs added crash nothing either. An APFS disk was asked which odd letters it takes for plain ones.
- **Two more rounds of that review** found a command that crashed the app (quotes and braces inside of `bash -c "…"`; the request would have gone back to the agent's own window, nothing would have been allowed) and more ways around, for example `{,rm,-rf,x}`, `xargs -I %`, `env -S`, more than 16 values for one variable, `sed 'w.envrc'`. All are closed. 68 new cases fail with the code before and pass now. Since then what is not followed counts as unknown instead of being left out.
- **Hidden on purpose:** `rm` in 21 spellings, put into up to six of 35 disguises inside of each other (quotes, `eval`, here-documents, loops, `env -S`, `ssh` …), was found in all of 240,000 random commands. This found one more gap by itself (`env -S 'bash -c' 'A=r; ${A}m x'`). 120,000 random command lines, now also with quotes inside of quotes, crash nothing.
- **Against earlier versions:** after a fourth round of the review, half of it about things the last change had made weaker, 150,000 commands (651 examples from the tests, taken apart and put together at random) are judged by the new code and by two earlier versions. What an earlier one held and the new one does not was read through: this found `env =rm x` in zsh and `time $(ls)a=b`, now closed, and what is left does not run anything dangerous. It also led to `S=ls true; $S rm x`, where `S` is empty and `rm` runs. A first version of that check took 19 seconds for 99 KB of `$a $a …`; now nothing built from one repeated piece takes more than 0.2 seconds.
- **By a person:** the owner went through two dangerous requests on the running app, one to hold and one to deny, and found it fine.
- **Nested too deeply:** the search for hidden commands found one that was taken for harmless, seven shells inside of each other. What is deeper than the check goes is now always held.
- **Keys,** with events sent inside a test app, because pressing real ones needs a permission: ⌃⌥Y allows and ⌃⌥N denies, nothing in the first half second, nothing for an old press delivered late, two quick presses answer one request, and the keys are free without a request and on a locked screen. A dangerous request is allowed 0.915 s after ⌃⌥Y goes down; letting go of Y, ⌃ or ⌥ before that ends it, and so do another keyboard layout and an app that was busy for half a second, the latter for the pointer too. When another app holds ⌃⌥Y exclusively, only ⌃⌥N works and is shown.
- **With real keys,** by the owner, over a terminal and with a Cyrillic layout: allow, deny and a hold came through as meant, but one `^Y` reached the terminal. A window that writes down what arrives showed why: with all three keys pressed at once, Y was faster than ⌥ in 3 of 8 presses, by 2 to 17 ms. Then the system sends no hot key, and Y and all its repeats go to the app in front. It also showed that the repeats go there as soon as a key that is still held is given back. So a key is given back only when it is up. The shortcut pressed with the letter first does nothing, and the letter arrives in the app in front: nothing can be done about that without a permission.
- **The letter cannot be asked for.** For two builds the hold also asked macOS whether Y was down (`CGEventSource.keyState`), and the owner found that it no longer began. That window had been the active app, and there the answer is right. Notes from the real app during three holds, the first let go after 0.87 s and rightly refused: `keyState` said "up" the whole time, in both event sources, while ⌃⌥ were read correctly; `CGPreflightListenEventAccess` is false. The hold follows the reports now, and the owner allowed two dangerous requests with it. On the stand, which now answers as macOS does, a hold began in 0 of 40 presses before and in 40 of 40 after.
- **"Don't ask again":** Claude Code 2.1.358 in the terminal, asked for four harmless commands and left without an answer, suggests `npm test *` for `npm test`, `npm run *` for `npm run build && npm run lint`, the exact command for a `node -e`, and no rule for `mkdir`, only the folder and the mode. These requests and the one recorded with Claude Desktop went through the real bridge with a stand-in for the app: it gives back the very entry, and for every other number nothing, so the terminal asks.
- **A rule for good,** by the owner with Claude Code 2.1.358 in the terminal: after "Always allow" for `npm test` the project's `settings.local.json` holds `Bash(npm test *)` and nothing else, `npm test` then runs again, and `npm run build` still asks.
- **The checkbox,** in the test app: the mouse, ⌃⌥A and the way VoiceOver goes tick it, not in the first half second; Allow then reads and means "Always allow"; Deny just denies; the next request is not ticked; a dangerous one has no box and leaves ⌃⌥A to the app in front. Showing the keys does not wrap the words anew.
- **Which beginnings may be offered:** the first version refused a list of known tricks. All beginnings of the 428 dangerous commands in the tests found two gaps, trying further tools a dozen, and an automated security review of the commit two more kinds (`npm init *`, `go test *`). So it is now a list of what is allowed. On the way `git diff --output=~/.zshrc` turned out to be taken for harmless; it is held now. How Claude Code treats `npm test $(…)` under the rule `npm test *` is not in its documentation and was not tried.
- The system refuses a key only when both apps ask for it exclusively. One that another app holds in the normal way is ours while a request is open.
- **What agents send for a change:** Claude Code 2.1.358 sends `Edit` with `replace_all` always set, `Write` without a word on whether the file is there, and suggests only the "accept edits" mode. All 54 patches written out in the Codex sessions of this Mac are read, with every line kept.
- **Line numbers,** recorded requests of Claude Code sent through the real bridge: right for one place and for several, 6 ms from start to message. The same for a file in Documents, asked from Claude Desktop: macOS raised no question.
- **Real edits,** Claude Code 2.1.358 in a terminal, a project in Documents, answered by a person: an edit of line 42 of 60 and a new file were allowed and made, and macOS logged no question about Documents. `.envrc` had to be held: letting go after 0.69 s did nothing, holding on allowed it after 0.93 s, before the button was let go.
- **An automated security review** of the first version named three ways to edit through a link without a hold: more files than were looked at, a patch whose file names have blanks around them, and a disk too slow for the 200 ms. All were real. Now where a file leads is looked up for all of them first, and what is not known is held. Trying odd names found one more: with an accent at the start of a file name, "/" is another character to Swift, and `LaunchAgents/` was not recognised before it. Three more rounds of the review were about paths that the system and an agent read differently: `link/../notes`, links that lead through such a path themselves, and names with blanks around them. Such an edit is held now.
- **Changes on the panel,** in the test app: short, wrapped, folded, a new file, a dangerous one, a patch of three files, lines that differ in blanks. 40,000 added lines are on screen after 0.17 s in a debug build; only the rows in sight are made.
- **Alcove starts and ends:** macOS sends no launch or quit notification for an app without a Dock icon (tried with a throwaway one), but the list of running apps changes at once, also after a crash.
- **Above Alcove and down again,** in the test app next to the real Alcove, whose start and end were only pretended: with a request open the panel is above within 60 ms and an ordinary window again as fast, without moving. The same while it opens, closes and shows the answer, and thirty times in a row. With nothing to show, nothing appears.
- **The real Alcove 1.7.11, quit and started with a request open:** the way it was before, its windows lie on the panel as soon as they appear, 1.7 s after the start. Now they come up behind the panel, and it stays where it is when Alcove ends. To the eye it is the same while Alcove is collapsed, because it then draws only in the black of the notch. The owner went through it with Claude Code as well.
- **Two real displays,** a MacBook with a notch and a 1080p monitor: the panel is at the notch wherever you work; with the notch taken away it appears where you work, 8 pt below the menu bar, and moves when the notch comes back or goes with a request open.
- **What the system says about the screen saver,** with the owner, on a Mac that locks at once: `SACScreenSaverIsRunning` and the lock's key are both there within a tenth of a second and gone when the screen is unlocked. The call takes 0.1 ms. The notification came 0.2 s later, and so long the panel lay above the beginning saver. It now asks about the lock by itself: in a second run it was gone as soon as the saver began, and both requests, the open one and one that came meanwhile, were back after the unlock with nothing answered. Where the saver does not lock, those 0.3 s remain, but no answer is taken in them.
- **The display turned off** with a request open, on the same Mac, which locks at once then too: the panel was gone within 0.1 s, and a request that came in the dark stayed off the screen. The recording ended before the unlock, so the way back was not seen here.
- **No display,** in the test app, whose list of screens can be emptied: it starts, hands every request back at once, and shows the next one when a display is there. A display that goes while the panel opens, is open, shows the answer or closes leaves no panel behind; an open request goes back to the agent, an allowed one stays allowed.
- **A false report of the saver** hides requests for the grace period and answers nothing.
- **What tells a film from work,** recorded while the owner played one: Safari and Chrome are the app in full screen and keep the display awake under their own name, from the start of the film until it is paused or over. QuickTime keeps it awake under its own name as well (seen in a window). Zed in full screen does not. Beside them a notch app and a `caffeinate` of another program kept the display awake all the time.
- **Quiet mode,** in the test app with pretended films, at the notch, as a pill and with Reduce Motion: a request comes as a strip with a number and one notification, or beside Alcove with the notification alone; the strip, the menu and the end of the film open it, each with a new half second. A pause shows the panel within 2 s, and the film that goes on takes it away without a second notification.
- **Quiet mode with the real Claude Code,** by the owner beside Alcove: a request that came during a full-screen film in Safari stayed away and was on the panel less than a second after the film ended; "Show request" in the menu opened one; one more went back to Claude Code when its terminal came to the front. No notification came. macOS had asked for the permission on top of the film, ended up with "denied", and never asks twice. Each request had asked anew as well, and macOS refuses that while its question is open. Now all wait for one answer, the switch in the menu asks before any film does, and the menu leads to System Settings after a refusal.
- **Notifications under a Focus:** with the permission given, macOS took each of three notifications within 3 s but, because the owner's Work focus was on, showed no banner: they were only in Notification Center. The menu entry did lead to our page in System Settings. A film that repeats itself (`loop`) does not count as one: Safari then lets the display sleep.
- **A click on the notification,** by the owner from Notification Center: the panel opened and Allow reached Claude Code. macOS had made Agent Island the active app, so the keyboard went nowhere until another app was clicked. It is given back now, tried in the test app in both orders of the two events.
- **Quitting with a request held back,** with the real app and bridge, for Claude Code and Codex: after Quit and after a crash the bridge ends at once with nothing printed, so the agent asks itself. The notification goes on Quit, after a crash at the next start.
- **The finished panel against milestone 1,** in the test app: answers, holding, a click beside the panel and below it, focus, full screen, lock, two displays, the display scales, with and without Alcove. All as before. A monitor plugged in and out and a real mouse were not tried again.
- **Reduce Transparency, light and dark:** nothing to change. The panel has its own colours and no system material, and under Reduce Transparency the text arrives without its blur (read in the code, not looked at).
- **What VoiceOver finds,** read from the accessibility tree: the agent, the folder, the whole command and our warning as texts, then "Answer in the agent's window", "Deny" and "Allow" with "Press twice, with a second in between". VoiceOver itself was not on.
- **Codex CLI 0.172 with the app closed:** the hook ends at once, Codex asks in its own window, and nothing is written before an answer there.
- **Claude Code 2.1.358 connected in the user settings,** by the owner's wish and with a backup beside them: a request of a real session reached the panel and Allow reached Claude Code. The other events cost 9 to 15 ms each.
- **Codex CLI on the finished panel,** by the owner: a new file was shown and allowed, and Codex wrote it. The same run showed that a plain command in a read-only sandbox is not asked about, the sandbox just refuses it, and that the hook was run by Codex's background service, so the panel took another app for the agent's window. Fixed; with the real service the bridge now names the app Codex is open in, for changes and for a command with more rights.
- **Codex CLI once more, after the fix,** by the owner: a change allowed, the next change denied (Codex was told "Denied in Agent Island" and went on), and a command with more rights handed back, asked again in the terminal and refused there. Compared with Codex's own record. The terminal was in front all the time, so coming forward from behind another app was not seen.
- **An independent review of the whole milestone,** by four agents, one of them only to check the others: 24 findings, no way to an "allow" that nobody gave. Fixed, each with a test that failed first:
  - Commands that took one press: `git checkout -- .`, `git restore` and `git stash drop`, a command behind the options of `ssh` or on its input, `os.remove` and its kind, programs started by `uv run`, `npm exec` and the like, `gh pr merge` and `npm publish`, a new server for an agent, files deleted by a patch, and Claude Code's `Monitor`. On 37,000 commands from real sessions the judge now holds 7.5 % instead of 7.0 %; those looked at are what the list is for, except for a few scripts that only read such a file.
  - Quiet mode: a request whose agent was in another tab of the app in front went back without a word. A film that was paused once was not noticed when it went on. `caffeinate` in a full-screen terminal counted as a film. After a refusal of notifications beside Alcove nothing told of Codex. Seen in the test app with pretended films.
  - Codex over SSH seemed to hang for ten minutes. Tried with a program named like the one macOS starts for SSH, not with a real login. The panel that moves to another display starts its half second anew.
- **What the review had put off,** fixed afterwards, each with a test that failed first or seen to fail in the test app:
  - More commands are held: databases (`psql -c`, `redis-cli`, a pipe into `sqlite3`), clouds and containers, `rsync --delete`, archives and copies that bring a folder of settings along, code given to `osascript`, PowerShell or a debugger, `npm run env` and `bun run` with a program behind them. Fewer are held for nothing: `git clean -n`, `git push --dry-run`, `eval "$(brew shellenv)"`, `$(which python3)`. Options were tried with the real git, npm, bun and deno: git takes the beginning of an option for it and stops looking for options at the first other word. On the same 37,000 commands 7.6 % are held now, 38 more and 1 less, all looked at.
  - Clients of databases: 45 texts tried with psql 18 and a throwaway server, 20 with sqlite3 3.54. Commands also start after `\g |`, `\o |`, `\w |`, in backquotes that go on in the next line, through a variable set to `|…`, and with a shortened `.sh` or `.sy`. mysql and the others follow their documentation.
  - A skill, a command or a subagent of Claude Code that gives itself rights is held, also when only a value in its first lines changes.
  - On a small screen (1024 × 665 with the Dock, 1280 × 720) the largest requests were up to 130 pt higher than the panel's window, with the buttons below its edge. Measured with six of them on seven screen sizes.
  - Codex under `screen`: with the real `screen` and the real bridge, and a stand-in for SSH. Looked at over SSH it asks itself, also with a second window here; with nobody or only a window here the panel is asked. The same with only `SSH_CONNECTION` set, as below the server of an editor.
  - All of it in the test app once more, with a second display and with two of them: answers, holding, keys, quiet mode, displays, scales, lid open and closed, full screen, Alcove, lock. As before.
  - Two copies of the app: the second one no longer takes the notifications of the first with it. The eyes no longer listen to the pointer when a request goes at the very end of their glance.
- **"It's not legal to call -layoutSubtreeIfNeeded …"** in the system log at every start is not ours: macOS 27 writes it for any menu bar icon, also for that of a ten-line program.
- Still to do by a person: a Keynote show and a call in full screen, a saver and a dark display that do not lock, a request coming back after a dark display, switching to another user and back (this Mac has one account), a Mac with its lid closed and no monitor, a rule saved by Claude Desktop, real keys in password fields, over a full-screen app and with other layouts, the haptic tap, the announcement and the two presses with VoiceOver on, the menu bar icon filling up, a hold known to be by a finger on the trackpad.
