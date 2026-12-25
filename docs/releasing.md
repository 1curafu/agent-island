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

`main` always builds, passes the tests and can be used. Nothing is committed to it directly.

- One short branch per change, from `main`: `feat/…`, `fix/…`, `docs/…`, `ci/…`, `release/…`.
- A pull request into `main`, joined with a merge commit, so that the single commits stay. Then the branch is deleted.
- A milestone is not a branch. Each of its tasks is, and the version is released when the last one is in.
- What people will notice gets a line under "Unreleased" in `CHANGELOG.md`, in the same branch.

## Checks

GitHub runs them for every pull request and for `main` (`.github/workflows`):

- `scripts/check_private.py`: no home folders, addresses, session ids, keys or private links, in no file, message or commit in between.
- `scripts/check_version.py`: version, build number and changelog fit together, and change only in a release.
- The tests and a Release build of the app, with Xcode 26 and Xcode 27. `scripts/check_bridge.sh` then asks the bridge that was built, without the app: it must allow nothing.
- CodeQL, only for pull requests into `main`, for `main` itself and once a week.

Dependabot keeps the actions up to date; they are fixed to a commit. There is no tool that writes versions or the changelog: both are for people.

## Releasing

Pushing, merging and publishing need the maintainer's word, each time.

1. Branch `release/X.Y.Z` from `main`.
2. In `project.yml`: the new `MARKETING_VERSION`, and `CURRENT_PROJECT_VERSION` one higher.
3. In `CHANGELOG.md`: "Unreleased" becomes `X.Y.Z — date`, with a new empty "Unreleased" above it.
4. The tests pass, the app builds, and it answers a real request of each agent.
5. Commit `Release X.Y.Z`, pull request, merge.
6. Tag the merge commit and push the tag:

   ```bash
   git tag -a vX.Y.Z -m "Agent Island X.Y.Z"
   ```

   ```bash
   git push origin vX.Y.Z
   ```

7. A GitHub release for the tag, with the changelog's section as its text. Betas are marked as pre-releases. From 1.0.0-beta.1 on the signed and notarized app is attached.

A published tag is never moved. A bad release is followed by the next patch version.

A repair for a released version while `main` already has more: branch `fix/…` from the tag, release from there, then merge it into `main`.
