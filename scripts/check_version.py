#!/usr/bin/env python3
"""The version in project.yml, the build number and the changelog have to fit together. The rules are in docs/releasing.md.

    python3 scripts/check_version.py            as it is now
    python3 scripts/check_version.py BASE       and compared with that commit
"""

import datetime
import re
import subprocess
import sys

NUMBER = r"(?:0|[1-9]\d*)"
VERSION = re.compile(rf"({NUMBER})\.({NUMBER})\.({NUMBER})(?:-beta\.([1-9]\d*))?")


def order(version):
    """For comparing: a beta comes before its release."""
    major, minor, patch, beta = VERSION.fullmatch(version).groups()
    return int(major), int(minor), int(patch), beta is None, int(beta or 0)


def setting(project, name):
    match = re.search(rf'^\s*{name}:\s*"?([^"\n]*?)"?\s*$', project, re.MULTILINE)
    return match.group(1) if match else ""


def headings(changelog):
    return re.findall(r"^## (.+?)\s*$", changelog, re.MULTILINE)


def check(project, changelog, project_before=None, changelog_before=None):
    problems = []
    version, build = setting(project, "MARKETING_VERSION"), setting(project, "CURRENT_PROJECT_VERSION")
    if not re.fullmatch(rf"{NUMBER}\.{NUMBER}\.{NUMBER}", version):
        problems.append(f'MARKETING_VERSION is "{version}", not like 1.2.3')
    if not re.fullmatch(NUMBER, build):
        problems.append(f'CURRENT_PROJECT_VERSION is "{build}", not a number')

    first, *released = headings(changelog) or [""]
    if first != "Unreleased":
        problems.append('The changelog does not start with "Unreleased"')
        released = []
    versions = []
    for heading in released:
        name, _, date = heading.partition(" — ")
        try:
            datetime.date.fromisoformat(date)
            versions.append((order(name), name))
        except (ValueError, AttributeError):
            problems.append(f'"{heading}" in the changelog is not like "1.2.3 — 2026-12-31"')
    for (newer, name), (older, other) in zip(versions, versions[1:]):
        if newer <= older:
            problems.append(f"{name} stands above {other} in the changelog")
    if not versions or versions[0][1].partition("-")[0] != version:
        problems.append(f"The newest version in the changelog is not {version}")
    if problems or project_before is None:
        return problems

    def newest(text):
        names = [heading.partition(" — ")[0] for heading in headings(text)]
        return next((name for name in names if VERSION.fullmatch(name)), None)

    now, before = newest(changelog), newest(changelog_before or "")
    build_before = setting(project_before, "CURRENT_PROJECT_VERSION")
    if before and order(now) < order(before):
        problems.append(f"The version goes back from {before} to {now}")
    # Nothing to compare with before there was a changelog.
    if before and build_before.isdecimal():
        expected = int(build_before) + (now != before)
        if int(build) != expected:
            problems.append(f"The build number is {build}, but should be {expected}: one higher with every release, and only then")
    return problems


def show(commit, path):
    done = subprocess.run(["git", "show", f"{commit}:{path}"], capture_output=True, text=True)
    return done.stdout if done.returncode == 0 else ""


if __name__ == "__main__":
    texts = [open(name, encoding="utf-8").read() for name in ("project.yml", "CHANGELOG.md")]
    if len(sys.argv) > 1:
        subprocess.run(["git", "rev-parse", "--verify", "--quiet", f"{sys.argv[1]}^{{commit}}"], check=True, stdout=subprocess.DEVNULL)
        texts += [show(sys.argv[1], name) for name in ("project.yml", "CHANGELOG.md")]
    found = check(*texts)
    print("\n".join(found) or "Version, build number and changelog fit together.")
    sys.exit(1 if found else 0)
