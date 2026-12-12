"""Cheap Linux-only receipt tests. No Swift build, app, screenshots or external service."""
import importlib.util
import json
import os
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("trial", Path(__file__).with_name("ci-shared-debug-report.py"))
trial = importlib.util.module_from_spec(spec)
spec.loader.exec_module(trial)


class Evidence(unittest.TestCase):
    def log(self, a="passed", b="skipped"):
        return (f"Test Case '-[T a]' started.\nTest Case '-[T a]' {a} (0.3 seconds).\n"
                f"Test Case '-[T b]' started.\nTest Case '-[T b]' {b} (0.2 seconds).\n"
                "Executed 2 tests, with 1 test skipped and 0 failures (0 unexpected)")

    def test_equal_totals_different_skipped_identity(self):
        self.assertNotEqual(trial.tests(self.log()), trial.tests(self.log("skipped", "passed")))

    def test_missing_skip_name(self):
        with self.assertRaises(ValueError):
            trial.tests(self.log().replace("'-[T b]' skipped", "skip"))

    def test_duplicate_case(self):
        with self.assertRaises(ValueError):
            trial.tests(self.log().replace("[T b]", "[T a]"))

    def test_no_hidden_failure(self):
        with self.assertRaises(ValueError):
            trial.tests(self.log("failed"))

    def test_no_partial_skip_set(self):
        with self.assertRaises(ValueError):
            trial.tests(self.log("passed", "passed"))

    def file(self, root, name, title, size=(980, 652)):
        path = Path(root, name + ".png")
        path.write_bytes(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" + struct.pack(">II", *size)
                         + b"\0\0\0\0IEND\xaeB\x60\x82")
        path.with_suffix(".json").write_text(json.dumps(dict(
            title=title, frame=size, png=size, layout={}, tables=[], contract="frame",
            backingScaleFactor=1, contentLayoutRect=size)))
        return path

    def test_receipt_pairs_by_role_not_window_index(self):
        with tempfile.TemporaryDirectory() as d:
            items = [self.file(d, "w0", "Workspace"), self.file(d, "w1", "", (640, 540))]
            self.assertEqual(trial.scene("setup-guide-light", "light", items),
                             trial.scene("setup-guide-light", "light", items[::-1]))

    def test_workspace_alone_is_not_a_setup_guide(self):
        with tempfile.TemporaryDirectory() as d, self.assertRaises(ValueError):
            trial.scene("setup-guide-light", "light", [self.file(d, "w0", "Workspace")])

    def test_missing_target_even_when_two_windows(self):
        with tempfile.TemporaryDirectory() as d, self.assertRaises(ValueError):
            trial.scene("menu-settings-light", "light",
                        [self.file(d, "w0", "Workspace"), self.file(d, "w1", "General")])

    def test_wrong_extent(self):
        with tempfile.TemporaryDirectory() as d, self.assertRaises(ValueError):
            trial.scene("setup-guide-light", "light",
                        [self.file(d, "w0", "Workspace"), self.file(d, "w1", "", (640, 450))])

    def test_changed_table_state_detected(self):
        with tempfile.TemporaryDirectory() as d:
            p = self.file(d, "w0", "Files")
            before = trial.window(p)
            meta = json.loads(p.with_suffix(".json").read_text())
            meta["tables"] = [{"rows": 99}]
            p.with_suffix(".json").write_text(json.dumps(meta))
            self.assertNotEqual(before, trial.window(p))

    def test_missing_png_trailer(self):
        with tempfile.TemporaryDirectory() as d, self.assertRaises(ValueError):
            p = self.file(d, "w0", "Files")
            p.write_bytes(p.read_bytes()[:-1])
            trial.window(p)

    def test_pixel_size_mismatch(self):
        with tempfile.TemporaryDirectory() as d, self.assertRaises(ValueError):
            p = self.file(d, "w0", "Files")
            p.write_bytes(p.read_bytes()[:16] + struct.pack(">II", 800, 652) + p.read_bytes()[24:])
            trial.window(p)

    def timing(self, change=None):
        t = lambda second: f"2026-12-12T12:00:{second:02d}Z"
        run = dict(id=123, head_sha="head", event="push", run_attempt=1, created_at=t(0))
        gate = dict(name="Freeze fixture", conclusion="success", run_attempt=1, completed_at=t(4))
        records = [gate]
        for lane in trial.LANES:
            steps = ["Require an existing debug executable without a fallback build"]
            steps += (["Helper and extension checks", "Full swift test"] if lane in ("suite", "shared")
                      else ["Independent swift build"])
            if lane != "suite":
                steps += ["Render selected appearances"]
            records.append(dict(name="Cold " + lane, run_attempt=1, conclusion="success", created_at=t(5),
                                started_at=t(8), completed_at=t(28), steps=[
                                    dict(name=n, conclusion="success", started_at=t(10), completed_at=t(12))
                                    for n in steps]))
        if change:
            change(records[-1])
        with patch.dict(os.environ, GITHUB_RUN_ID="123", GITHUB_SHA="head"):
            return trial.timings(run, records, 1)

    def test_different_clocks(self):
        row = self.timing()["shared"]
        self.assertEqual((row["queue"], row["running"], row["from_gate"], row["from_trigger"]),
                         (3, 20, 24, 28))

    def test_failed_lane_invalidates_timing(self):
        with self.assertRaises(ValueError):
            self.timing(lambda row: row.update(conclusion="failure"))

    def test_stale_attempt_invalidates_timing(self):
        with self.assertRaises(ValueError):
            self.timing(lambda row: row.update(run_attempt=2))

    def test_no_silent_fallback_or_missing_render(self):
        with self.assertRaises(ValueError):
            self.timing(lambda row: row["steps"].pop())


if __name__ == "__main__":
    unittest.main()
