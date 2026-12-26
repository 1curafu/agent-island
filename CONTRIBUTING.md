# Contributing

Read [docs/design.md](docs/design.md) (what the app does and why) and [docs/architecture.md](docs/architecture.md) (how it is built) first. How to build it is in the [README](README.md). For anything larger than a repair, open an issue before you write code.

## Rules

- A failure never turns into "allow". If anything goes wrong, the agent asks in its own window.
- Hooks of others in an agent's settings are never overwritten.
- Reading what an agent sends, answering it, and every way to fail have tests, written first. The rest is tried by hand; [docs/checks.md](docs/checks.md) has the list of Macs and situations.
- Everything that appears, disappears or changes its size is animated.
- Code, comments, commits and docs are in English. No third-party dependencies.

## A change

What you contribute comes under the [license of this project](LICENSE), GPL-3.0.

One short branch for each (`feature/…`, `fix/…`, `docs/…`, `ci/…`), from `develop` and with a pull request into `develop`. `main` holds what is released. The message of a commit says in plain words what it does. What people will notice gets a line under "Unreleased" in [CHANGELOG.md](CHANGELOG.md). Versions and releases: [docs/releasing.md](docs/releasing.md).

GitHub runs the tests, builds the app and looks for private data and versions that do not fit together. The same here:

```bash
swift test --package-path Core
```

```bash
python3 scripts/check_private.py origin/develop..HEAD
```

```bash
python3 scripts/check_version.py origin/develop
```

This repository is public, with every commit in it: no logs, home folders, names, session ids, keys or private links, also not in a commit that a later one repairs.
