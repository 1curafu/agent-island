# CLAUDE.md

Agent Island — a macOS app that shows coding-agent permission requests at the top of the screen (notch, pill or system Dynamic Island). Read `docs/design.md` and `docs/architecture.md` before changing anything.

## Rules

- Code, comments, commits and docs in English.
- Never let a failure turn into "allow". Every bridge failure path (app not running, timeout, bad reply, "answer in agent window") must fall back to the agent's own prompt — for Antigravity that means printing `{"decision":"force_ask"}` (never `ask` or empty output: both let the command run). Tests cover these paths first.
- Never overwrite other hooks in agent configs; back up before writing, and keep our entries removable.
- Tests where mistakes are expensive (event parsing, replies to agents, fail-safe paths). Everything else is checked by hand on a Mac: notch laptop, Mac without a notch, external display, next to Alcove, full screen, Do Not Disturb.
- Everything that appears, disappears or resizes is animated (see "Motion" in `docs/design.md`).
- This repository is public: never commit logs, home-directory paths, usernames, session ids, emails or links to private documents.
- Branch per change (`feature/…`, `fix/…`, `docs/…`, `ci/…`) from `develop` and back into it, short PR text. `main` holds only what is released: `release/…` and `hotfix/…` go there. Push, merge and tag only when the maintainer says so.
- Versions, changelog and releases: `docs/releasing.md`. What people will notice gets a line in `CHANGELOG.md`; the version number changes only in a release.
- Update `docs/` in the same change when behaviour changes.
