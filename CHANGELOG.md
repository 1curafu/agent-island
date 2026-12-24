# Changelog

What people using the app will notice. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), the numbers [Semantic Versioning](https://semver.org); what they mean here is in [docs/releasing.md](docs/releasing.md).

## Unreleased

### Added

- Dangerous requests are harder to allow: `rm`, `git push`, `sudo`, scripts straight from the internet and the like, and changes to files that run by themselves or give agents more rights. The dangerous words are red, our own warning stands in place of the agent's explanation, Deny is the white button, and Allow has to be held for 0.9 s. With VoiceOver it has to be pressed twice.

### Changed

- The panel moves as one shape: it grows out of the notch, its lower edge opens like a bat's wing while it moves, and the eyes fly along. Without a notch it grows from a small pill below the menu bar. With Reduce Motion it only fades.
- The eyes are alive: they glance at the command, follow the pointer and blink. After an answer they nod or shake, and a check or a cross stands beside the camera for a moment.
- The menu bar icon fills up when somebody waits. VoiceOver announces requests, and the trackpad taps when one appears and when it is answered.
- The open panel has a soft shadow. Clicks in the shadow go to the window behind it.

### Fixed

- A command allowed in Claude Code's own window leaves the panel at once, not when it has finished. Web pages and connected tools still stay until they are done.
- A command that was allowed on the panel but never ran no longer keeps a later, equal one there. Needs two more hooks, `UserPromptSubmit` and `Interrupt`; see the README.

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
