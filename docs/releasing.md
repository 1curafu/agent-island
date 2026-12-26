# Versions, branches and releases

## Version numbers

[Semantic Versioning 2.0.0](https://semver.org): `MAJOR.MINOR.PATCH`. What counts as the interface here is what somebody else relies on:

- the hook entries in the agents' configs and the command line of `island-hook`;
- what `island-hook` prints for each agent;
- the settings the app keeps;
- the oldest macOS it runs on.

The messages between bridge and app are not part of it: they belong together, and a mismatch falls back to the agent's own prompt.

| Change | Before 1.0.0 | From 1.0.0 on |
|---|---|---|
| Something people set up stops working until they act: hooks have to be added again, settings are lost, a macOS version is dropped | MINOR | MAJOR |
| Something new: a feature, another agent | MINOR | MINOR |
| A repair, also of a security hole | PATCH | PATCH |
| Docs, tests, clean-up | no release | no release |

| Version | What it is |
|---|---|
| 0.1.0 | Milestone 1: a real request, answered |
| 0.2.0 | Milestone 2: the panel as designed |
| 0.3.0 | Milestone 3: who is doing what |
| 0.4.0 | Milestone 4: set up without a terminal |
| 1.0.0-beta.1, … | Milestone 5, for testers |
| 1.0.0 | The release: signed, notarized, for everybody |

A repair in between gets its own patch version when somebody needs it before the next milestone.

The version is written in one place, `MARKETING_VERSION` in `project.yml`, and changes only in a release. `CURRENT_PROJECT_VERSION` is the build number: one higher with every release and beta, never reset. macOS accepts only numbers in a version, so `-beta.1` is in the tag and the changelog, and the app itself says 1.0.0 with its build number.

## Branches

Two branches stay for good. Both always build and pass the tests, and nothing is committed to them directly:

- `main`: what is released. Every merge into it is a version with a tag.
- `develop`: what the next version will be. The daily work goes here.

All others are short and go away when they are merged:

| Branch | From | Into | For |
|---|---|---|---|
| `feature/…` | `develop` | `develop` | Something new |
| `fix/…` | `develop` | `develop` | A bug |
| `docs/…`, `ci/…` | `develop` | `develop` | Docs, and what runs on GitHub |
| `release/X.Y.Z` | `develop` | `main`, then back into `develop` | Getting a version ready: only its number, the changelog and last repairs |
| `hotfix/X.Y.Z` | `main` | `main`, then back into `develop` | A repair that cannot wait for the next version |

- One branch per change, joined by a pull request with a merge commit, so that the single commits stay.
- A milestone is not a branch. Each of its tasks is, and the version is released when the last one is in `develop`.
- What people will notice gets a line under "Unreleased" in `CHANGELOG.md`, in the same branch.

Until 2026-12-26 the branches started from `main` and went back there; `develop` starts where that ended.

## Checks

GitHub runs them for every pull request and for `main` and `develop` (`.github/workflows`):

- `scripts/check_private.py`: no home folders, addresses, session ids, keys or private links, in no file, message or commit in between.
- `scripts/check_version.py`: version, build number and changelog fit together, and change only in a release.
- The tests and a Release build of the app, with Xcode 27. `scripts/check_bridge.sh` then asks the bridge that was built, without the app: it must allow nothing.
- CodeQL, for pull requests into `main` and `develop`, for both themselves and once a week.

Dependabot keeps the actions up to date; they are fixed to a commit. There is no tool that writes versions or the changelog: both are for people.

## Releasing

Pushing, merging and publishing need the maintainer's word, each time.

1. Branch `release/X.Y.Z` from `develop`.
2. In `project.yml`: the new `MARKETING_VERSION`, and `CURRENT_PROJECT_VERSION` one higher.
3. In `CHANGELOG.md`: "Unreleased" becomes `X.Y.Z — date`, with a new empty "Unreleased" above it.
4. The tests pass, the app builds, and it answers a real request of each agent.
5. Commit `Release X.Y.Z`, pull request into `main`, merge.
6. Tag the merge commit on `main` and push the tag:

   ```bash
   git tag -a vX.Y.Z -m "Agent Island X.Y.Z"
   ```

   ```bash
   git push origin vX.Y.Z
   ```

7. A GitHub release for the tag, with the changelog's section as its text. Betas are marked as pre-releases. From 1.0.0-beta.1 on the signed and notarized app is attached.
8. Merge `main` back into `develop` with a pull request, so that the number and the changelog are there as well.

A published tag is never moved. A bad release is followed by the next patch version.

A repair that cannot wait: `hotfix/X.Y.Z` from `main`, with the next patch version, then the same steps from 2 on.
