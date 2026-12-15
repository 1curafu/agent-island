# CLAUDE.md

Agent Island — macOS notch app for coding-agent permission requests. Read `docs/design.md` and `docs/architecture.md` before changing anything.

## Rules (kept light on purpose: small personal app)

- Reply to the owner in Russian; code, comments and commits in English.
- Never let a failure turn into "allow". Every bridge failure path (app not running, timeout, bad reply, "answer in agent window") must fall back to the agent's own prompt — for Antigravity that means printing `{"decision":"ask"}`, never empty output. Tests cover these paths first.
- Never overwrite other hooks in agent configs; back up before writing, and keep our entries removable.
- Tests where mistakes are expensive (event parsing, replies to agents, fail-safe paths). Everything else is checked by hand on the Mac: notch laptop, external display, next to Alcove, full screen, Do Not Disturb.
- Branch per change, short PR text. Push only when the owner says so.
- Update `docs/` in the same change when behaviour changes.
