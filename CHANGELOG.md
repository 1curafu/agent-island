# Changelog

What people using the app will notice. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), the numbers [Semantic Versioning](https://semver.org); what they mean here is in [docs/releasing.md](docs/releasing.md).

## Unreleased

### Added

- Questions with choices from Claude Code are answered on the panel, also in its automatic mode: it comes small, "Choose" shows the choices, then click a row or press ⌃⌥1 to ⌃⌥6. Several questions come one after the other, and where several choices are possible they are ticked. "Answer in your own words" leads to the agent's window, and "Later" puts the question aside. While you are in the app that asks nothing opens, neither for a question nor for a permission request: the eyes look out and blink, with the icon of the app on the other side of the camera, and a click on them shows what waits.
- The panel says when Claude Code or Codex stops with a question, when Claude Code has a plan to review and when it wants to use an app on your Mac, with a button to the agent's window. It goes back behind the eyes after 10 s, and in the agent's app only the eyes tell of it. A wish to use apps can be denied on the panel, and "Continue in Claude" leads to where they are allowed. For this Claude Code needs two more hooks and Codex three, see the README.
- Permission requests always go before questions.

## 0.2.0 — 2026-12-26

The panel as designed. The code is public now, under GPL-3.0. Hooks still have to be set up by hand, and the app has to be built with Xcode 27; it runs on macOS 14 and newer.

### Added

- Dangerous requests are harder to allow: `rm`, `git push`, `sudo`, scripts straight from the internet and the like, throwing away changes that are not committed, deleting in databases and clouds, publishing, and changes to files that run by themselves or give agents more rights. The dangerous words are red, our own warning stands in place of the agent's explanation, Deny is the white button, and Allow has to be held for 0.9 s. With VoiceOver it has to be pressed twice.
- Keys while a request is open: ⌃⌥Y allows, ⌃⌥N denies, ⌃⌥A ticks "Don't ask again". They are shown while Control and Option are held, and belong to other apps again when the panel is gone.
- "Don't ask again" for Claude Code. It shows the rule it would add, and is offered only for harmless commands and for tools of connected servers.
- Edits and patches show what changes, line by line and with line numbers.
- Quiet mode, in the menu or by itself during a full-screen film: requests wait, a strip at the notch or a notification says so, and they come when it is over. macOS asks for permission to send notifications.
- Opening the app again in Finder shows the requests quiet mode holds back.
- The panel follows when displays change or Alcove starts or ends, and stays away while the screen saver runs or the display is dark.

### Changed

- The panel moves as one shape: it grows out of the notch, its lower edge opens like a bat's wing while it moves, and the eyes fly along. Without a notch it grows from a small pill below the menu bar. With Reduce Motion it only fades.
- The eyes are alive: they glance at the command, follow the pointer and blink. After an answer they nod or shake, and a check or a cross stands beside the camera for a moment.
- The menu bar icon fills up when somebody waits. VoiceOver announces requests, and the trackpad taps when one appears and when it is answered.
- The open panel has a soft shadow. Clicks in the shadow go to the window behind it.

### Fixed

- A command allowed in Claude Code's own window leaves the panel at once, not when it has finished. Web pages and connected tools still stay until they are done.
- A command that was allowed on the panel but never ran no longer keeps a later, equal one there. Needs two more hooks, `UserPromptSubmit` and `Interrupt`; see the README.
- Without a display, and for Codex over SSH, also under tmux and screen, the agent asks in its own window at once instead of waiting for a panel nobody can see. With the Mac locked for more than a minute Codex does so too, for those who steer it from a phone.
- On a small screen the buttons of a large request are no longer cut off.
- Codex tasks run by its background service name the app Codex is open in, not the one that started the service.

## 0.1.0 — 2026-12-24

The first version that can be used, set up by hand.

### Added

- Permission requests from Claude Code and Codex, in the terminal and in their desktop apps, appear at the top of the screen and can be allowed, denied or answered in the agent's own window.
- The whole command, edit or address is shown, with hidden characters spelled out and its length when it is long.
- Several requests wait in line. The buttons take a click only after half a second, so that one meant for another window allows nothing.
- The panel shows above full-screen apps and Alcove, and hides while the screen is locked.
- A menu bar icon.

### Security

- Nothing is ever allowed because of a failure. If the app is closed, frozen or gives an answer that cannot be read, the agent asks in its own window as usual.
