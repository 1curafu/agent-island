#!/usr/bin/env python3
"""Looks for what must never be in this public repository: home folders, addresses, session ids, keys, private links.

    python3 scripts/check_private.py                 every file as it is now
    python3 scripts/check_private.py BASE..HEAD      and what these commits add, also when a later one takes it away again
"""

import re
import subprocess
import sys

KINDS = {
    "a home folder": r"(?<![\w.])/(?:Users|home)/(?!Shared\b)[A-Za-z0-9._-]+",
    "an e-mail address": r"(?<![\w.:%+-])[A-Za-z0-9][A-Za-z0-9._%+-]*@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b",
    "a session id": r"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b",
    "a private link": r"claude\.ai/(?:public/)?(?:artifact|chat|share|project|design)s?/\w+|chatgpt\.com/(?:c|share|g)/\w+",
    "a key": r"\b(?:sk-|ghp_|gho_|ghs_|github_pat_|xox[abprs]-|AKIA)[A-Za-z0-9_-]{16,}|-----BEGIN [A-Z ]*PRIVATE KEY",
    "an address in a private network": r"\b(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b",
}
PLAIN_ADDRESS = re.compile(r"(?i)^noreply@|^git@|@users\.noreply\.github\.com$|@(?:[\w-]+\.)*example\.(?:com|org|net)$|\.(?:png|jpg|svg|swift)$")


def findings(text):
    """The kinds of private things in a text. Not the things: what this prints is public as well."""
    found = []
    for kind, pattern in KINDS.items():
        for match in re.finditer(pattern, text):
            if kind != "an e-mail address" or not PLAIN_ADDRESS.search(match.group(0)):
                found.append(kind)
                break
    return found


def git(folder, *arguments):
    done = subprocess.run(["git", "-c", "core.quotePath=false", *arguments], cwd=folder, check=True, capture_output=True)
    return done.stdout.decode("utf-8", "replace")


def check(folder=".", commits=None):
    problems = []
    for path in git(folder, "ls-files", "-z").split("\0"):
        if not path:
            continue
        problems += [f"the name of a file has {kind}" for kind in findings(path)]
        text = git(folder, "show", f":{path}")
        problems += [f"{path}:{number}: {kind}" for number, line in enumerate(text.split("\n"), 1) for kind in findings(line)]
    if commits:
        for commit in git(folder, "rev-list", commits, "--").split():
            message = git(folder, "show", "-s", "--format=%B", commit)
            problems += [f"message of {commit[:9]}: {kind}" for kind in findings(message)]
            path = "?"
            changes = git(folder, "show", "--format=", "--unified=0", "--no-color", "--no-ext-diff", "--no-textconv", "--text", "--no-renames", "-m", commit)
            for line in changes.split("\n"):
                if line.startswith("+++ "):
                    path = line[4:].removeprefix("b/").rstrip("\t")
                    problems += [f"{commit[:9]} adds a file whose name has {kind}" for kind in findings(path)]
                elif line.startswith("+"):
                    problems += [f"{commit[:9]} adds to {path}: {kind}" for kind in findings(line[1:])]
    return problems


if __name__ == "__main__":
    found = check(".", sys.argv[1] if len(sys.argv) > 1 else None)
    print("\n".join(found) or "Nothing private.")
    sys.exit(1 if found else 0)
