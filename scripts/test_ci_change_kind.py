"""Check the push classifier against real git diff output in an isolated repo."""
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().with_name("ci-change-kind.sh")


class ChangeKindTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.git("init", "-q")
        self.git("config", "core.quotePath", "true")
        self.git("config", "user.name", "CI Fixture")
        self.git("config", "user.email", "fixture@example.invalid")
        self.base = self.commit()

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, text=True).strip()

    def commit(self, *paths):
        for path in paths:
            file = self.root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(b"fixture")
            self.git("add", "--", path)
        self.git("commit", "-qm", "fixture", "--allow-empty", "--no-gpg-sign")
        return self.git("rev-parse", "HEAD")

    def check(self, expected, base, head):
        result = subprocess.check_output(["bash", SCRIPT, base, head], cwd=self.root, text=True)
        self.assertEqual(result, expected + "\n")

    def test_raw_paths_and_precedence(self):
        docs = self.commit("docs/guide\nAllOfMacOS/not-code.md")
        tests = self.commit("AllOfMacOSTests/한글.swift")
        app = self.commit('AllOfMacOS/quote"\nand-newline.swift')
        more = self.commit("AllOfMacOSTests/another\ntest.swift")
        self.check("other", self.base, docs)
        self.check("tests", docs, tests)
        self.check("product", tests, app)
        self.check("tests", app, more)
        self.check("product", self.base, more)
        self.check("other", more, more)
        self.check("product", "0" * 40, more)

    def test_loopback_harness_runs_tests_without_signing(self):
        harness = self.commit("scripts/ci-remote-loopback.py")
        self.check("tests", self.base, harness)

    def test_move_out_of_product_still_builds(self):
        path = "AOMMain/기존.swift"
        app = self.commit(path)
        self.git("mv", "--", path, "retired.md")
        self.check("product", app, self.commit())

    def test_failed_diff_does_not_emit_a_successful_classification(self):
        result = subprocess.run(["bash", SCRIPT, self.base, "missing-revision"],
                                cwd=self.root, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")


if __name__ == "__main__":
    unittest.main()
