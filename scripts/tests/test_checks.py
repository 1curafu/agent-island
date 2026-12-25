"""Run with: python3 -m unittest discover scripts/tests"""

import pathlib
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import check_private
import check_version

# Put together here, so that the check does not find them in this file.
HOME = "/Us" + "ers/somebody/project"
ADDRESS = "somebody@" + "mail.com"
SESSION = "0f8fad5b-d9cb-469f-" + "a165-70867728950e"


class PrivateText(unittest.TestCase):
    def test_what_is_private_is_found(self):
        for text in [
            HOME, "/ho" + "me/somebody/.zshrc", f"write to {ADDRESS}", f"session {SESSION}", "https://claude.ai/" + "artifact/abc",
            "https://claude.ai/" + "chat/abc", "key = ghp_" + "a" * 36, "sk-ant-" + "api03-" + "a" * 30, "-----BEGIN " + "PRIVATE KEY-----",
            "ssh me at 192.168." + "1.20",
        ]:
            self.assertTrue(check_private.findings(text), text)

    def test_and_what_is_not_is_left_alone(self):
        for text in [
            "~/.claude/settings.json", "/Users/", "/Users/<name>/x", "/Users/$USER/x", "Co-Authored-By: Claude <noreply@anthropic.com>",
            "12345+name@users.noreply.github.com", "a@example.com", "git@github.com:a/b.git", "postgresql://user:password@localhost:5432/a",
            "https://claude.ai/code", "10.5 seconds", "version 1.2.3", "actions/checkout@v7.0.1", "@MainActor", "\\(name)@2x.png",
            "3d3c42e5aac5ba805825da76410c181273ba90b1", "https://docs.example.com/a",
        ]:
            self.assertEqual(check_private.findings(text), [], text)

    def test_a_finding_does_not_repeat_the_private_part_in_a_public_log(self):
        self.assertNotIn(ADDRESS, " ".join(check_private.findings(ADDRESS)))
        self.assertNotIn("somebody", " ".join(check_private.findings(HOME)))


class PrivateHistory(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        self.git("init", "-q", "-b", "main")
        self.commit("a.txt", "nothing")

    def git(self, *arguments):
        own = ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"]
        return subprocess.run(["git", *own, *arguments], cwd=self.folder, check=True, capture_output=True, text=True).stdout

    def commit(self, name, text, message="Change"):
        path = pathlib.Path(self.folder, name)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)

    def check(self, commits=None):
        return check_private.check(self.folder, commits)

    def test_nothing_private(self):
        self.assertEqual(self.check("HEAD"), [])

    def test_in_a_file(self):
        self.commit("docs/ä b.txt", f"one\n{HOME}\n")
        self.assertEqual(len(self.check()), 1)
        self.assertIn("docs/ä b.txt:2", self.check()[0])

    def test_in_the_name_of_a_file(self):
        self.commit(f"{SESSION}.json", "{}")
        self.assertEqual(len(self.check()), 1)

    def test_removed_again_but_still_in_the_history(self):
        self.commit("a.txt", HOME)
        self.commit("a.txt", "nothing")
        self.assertEqual(self.check(), [])
        self.assertEqual(len(self.check("HEAD~2..HEAD")), 1)

    def test_a_line_that_only_goes_away_is_fine(self):
        self.commit("a.txt", HOME)
        self.commit("a.txt", "nothing")
        self.assertEqual(self.check("HEAD~1..HEAD"), [])

    def test_in_a_file_that_git_takes_for_binary(self):
        self.commit("a.bin", f"\0\n{HOME}\n")
        self.commit("b.txt", HOME)
        self.commit(".gitattributes", "b.txt -diff\n")
        self.commit("b.txt", f"{HOME}/more")
        self.git("rm", "-q", "a.bin", "b.txt")
        self.git("commit", "-q", "-m", "Remove them")
        self.assertEqual(self.check(), [])
        self.assertEqual(len(self.check("HEAD~5..HEAD")), 3)

    def test_in_a_message(self):
        self.commit("a.txt", "more", message=f"Change\n\nSeen in {HOME}")
        self.assertEqual(len(self.check("HEAD~1..HEAD")), 1)

    def test_a_range_that_does_not_exist_is_an_error_not_a_pass(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.check("nowhere..HEAD")


PROJECT = 'settings:\n  base:\n    MARKETING_VERSION: "0.2.0"\n    CURRENT_PROJECT_VERSION: "2"\n'
CHANGELOG = "# Changelog\n\n## Unreleased\n\n### Added\n\n## 0.2.0 — 2026-12-27\n\nText\n\n## 0.1.0 — 2026-12-24\n"


class Version(unittest.TestCase):
    def test_all_in_order(self):
        self.assertEqual(check_version.check(PROJECT, CHANGELOG), [])

    def test_what_does_not_fit_together(self):
        for name, project, changelog in [
            ("another version", PROJECT.replace("0.2.0", "0.3.0"), CHANGELOG),
            ("not a version", PROJECT.replace("0.2.0", "0.2"), CHANGELOG),
            ("a leading zero", PROJECT.replace("0.2.0", "0.02.0"), CHANGELOG.replace("0.2.0", "0.02.0")),
            ("no version", "settings:\n", CHANGELOG),
            ("not a build number", PROJECT.replace('"2"', '"2b"'), CHANGELOG),
            ("nothing unreleased", PROJECT, CHANGELOG.replace("## Unreleased\n", "")),
            ("no date", PROJECT, CHANGELOG.replace(" — 2026-12-27", "")),
            ("no such date", PROJECT, CHANGELOG.replace("2026-12-27", "2026-13-27")),
            ("older on top", PROJECT, CHANGELOG.replace("## 0.1.0 —", "## 0.2.1 —")),
            ("twice", PROJECT, CHANGELOG.replace("## 0.1.0 —", "## 0.2.0 —")),
            ("no changelog", PROJECT, ""),
        ]:
            self.assertTrue(check_version.check(project, changelog), name)

    def test_ten_comes_after_nine(self):
        self.assertEqual(check_version.check(PROJECT.replace("0.2.0", "0.10.0"), CHANGELOG.replace("0.2.0", "0.10.0").replace("0.1.0", "0.9.0")), [])

    def test_a_beta(self):
        project = PROJECT.replace("0.2.0", "1.0.0")
        beta = CHANGELOG.replace("0.2.0", "1.0.0-beta.2").replace("0.1.0", "1.0.0-beta.1")
        self.assertEqual(check_version.check(project, beta), [])
        self.assertEqual(check_version.check(project, CHANGELOG.replace("0.2.0", "1.0.0").replace("0.1.0", "1.0.0-beta.1")), [])
        self.assertTrue(check_version.check(project, CHANGELOG.replace("0.2.0", "1.0.0-beta.1").replace("0.1.0", "1.0.0")), "a beta after the release")

    def test_against_what_was_there_before(self):
        old = "# Changelog\n\n## Unreleased\n\n## 0.1.0 — 2026-12-24\n"
        before = PROJECT.replace("0.2.0", "0.1.0").replace('"2"', '"1"')
        self.assertEqual(check_version.check(PROJECT, CHANGELOG, before, old), [])
        self.assertEqual(check_version.check(PROJECT, CHANGELOG, PROJECT, CHANGELOG), [])
        self.assertTrue(check_version.check(PROJECT, CHANGELOG, before.replace('"1"', '"2"'), old), "a release without a new build number")
        self.assertTrue(check_version.check(PROJECT, CHANGELOG, before.replace('"1"', '"0"'), old), "a build number left out")
        self.assertTrue(check_version.check(PROJECT, CHANGELOG, PROJECT.replace('"2"', '"1"'), CHANGELOG), "a new build number without a release")
        self.assertTrue(check_version.check(before, old, PROJECT, CHANGELOG), "goes back")


if __name__ == "__main__":
    unittest.main()
