#!/usr/bin/env python3
"""7.37 (B1): the benchmark summary is a success only when every run it was
told to expect left complete results. Run: python3 -I scripts/test_summarize_bench.py"""
import importlib.util
import json
import os
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location("summarize_bench", os.path.join(HERE, "summarize-bench.py"))
BENCH = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BENCH)

PAGES = ["Workspace", "Automation", "Capture"]


def bench_rows():
    rows = []
    for page in PAGES[1:]:
        rows.append({"page": page, "kind": "first", "ms": 300.0, "cpu_ms": 280.0})
    for page in PAGES:
        rows.append({"page": page, "kind": "rebuilt", "ms": 250.0, "cpu_ms": 240.0})
        rows.append({"page": page, "kind": "cached", "ms": 40.0, "cpu_ms": 30.0})
    return rows


def reopen_rows():
    return [{"reopen": cycle, "page": "Workspace", "cpu_ms": 60.0, "worst_stall_ms": 30.0} for cycle in range(6)]


class SummarizeBenchTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()

    def write(self, name, content):
        path = os.path.join(self.folder, name)
        with open(path, "w") as handle:
            handle.write(content if isinstance(content, str) else json.dumps(content))
        return path

    def groups(self, runs=3, drop_bench=None, drop_reopen=None, idle_lines=30):
        bench = [self.write(f"bench-{i}.json", bench_rows()) for i in range(1, runs + 1) if i != drop_bench]
        reopen = [self.write(f"reopen-{i}.json", reopen_rows()) for i in range(1, runs + 1) if i != drop_reopen]
        idle = self.write("idle.txt", "".join("1.5 204800\n" for _ in range(idle_lines)))
        return {"bench": bench, "reopen": reopen, "idle": [idle]}

    def test_complete_runs_pass(self):
        summary, _, problems = BENCH.summarize(self.groups(), "test", 3)
        self.assertEqual(problems, [])
        self.assertEqual(summary["pages"]["Capture"]["cached"]["n"], 3)
        self.assertNotIn("first", summary["pages"]["Workspace"])

    def test_a_missing_bench_file_fails(self):
        _, lines, problems = BENCH.summarize(self.groups(drop_bench=2), "test", 3)
        self.assertTrue(any("2 of 3 bench runs read" in problem for problem in problems), problems)
        self.assertIn("## Incomplete", lines)

    def test_an_unreadable_file_fails(self):
        groups = self.groups()
        groups["bench"].append(self.write("bench-4.json", "{not json"))
        _, _, problems = BENCH.summarize(groups, "test", 3)
        self.assertTrue(any(problem.startswith("unreadable") for problem in problems), problems)

    def test_rows_without_cpu_time_fail_instead_of_counting_zero(self):
        rows = bench_rows()
        del rows[0]["cpu_ms"]
        groups = self.groups()
        groups["bench"][0] = self.write("bench-1.json", rows)
        _, _, problems = BENCH.summarize(groups, "test", 3)
        self.assertTrue(any("no cpu_ms" in problem for problem in problems), problems)

    def test_missing_reopen_and_idle_fail(self):
        _, _, problems = BENCH.summarize(self.groups(drop_reopen=3, idle_lines=5), "test", 3)
        self.assertTrue(any("2 of 3 reopen runs read" in problem for problem in problems), problems)
        self.assertTrue(any("idle samples" in problem for problem in problems), problems)

    def test_main_exits_non_zero_when_incomplete(self):
        groups = self.groups(drop_bench=1)
        argv = ["summarize-bench.py", os.path.join(self.folder, "s.md"), os.path.join(self.folder, "s.json"), "test"]
        argv += groups["bench"] + ["--reopen"] + groups["reopen"] + ["--idle"] + groups["idle"] + ["--expect-runs", "3"]
        self.assertEqual(BENCH.main(argv), 1)
        argv_ok = argv[:4] + self.groups()["bench"] + ["--reopen"] + groups["reopen"] + ["--idle"] + groups["idle"]
        argv_ok += ["--expect-runs", "2"]
        self.assertEqual(BENCH.main(argv_ok), 0)


COMPARE_SPEC = importlib.util.spec_from_file_location("compare_bench", os.path.join(HERE, "compare-bench.py"))
COMPARE = importlib.util.module_from_spec(COMPARE_SPEC)
COMPARE_SPEC.loader.exec_module(COMPARE)


class CompareBenchTests(unittest.TestCase):
    """7.37: a baseline measured in the same job reads as a ratio per page,
    overall and per pair of runs."""

    def measured(self, scale, runs=3):
        folder = tempfile.mkdtemp()

        def write(name, content):
            path = os.path.join(folder, name)
            with open(path, "w") as handle:
                handle.write(content if isinstance(content, str) else json.dumps(content))
            return path

        rows = [dict(row, ms=row["ms"] * scale, cpu_ms=row["cpu_ms"] * scale) for row in bench_rows()]
        groups = {"bench": [write(f"bench-{i}.json", rows) for i in range(1, runs + 1)],
                  "reopen": [write(f"reopen-{i}.json", reopen_rows()) for i in range(1, runs + 1)],
                  "idle": [write("idle.txt", "".join("1.5 204800\n" for _ in range(30)))]}
        summary, _, problems = BENCH.summarize(groups, "test", runs)
        self.assertEqual(problems, [])
        write("summary.json", summary)
        return folder

    def test_a_build_that_costs_half_again_reads_one_and_a_half(self):
        result, lines = COMPARE.compare(self.measured(1.0), self.measured(1.5))
        self.assertEqual(result["cells"], 8)
        self.assertAlmostEqual(result["cpu_ratio"], 1.5, places=6)
        self.assertAlmostEqual(result["busy_ratio"], 1.5, places=6)
        self.assertEqual([round(ratio, 6) for ratio in result["run_cpu_ratios"]], [1.5, 1.5, 1.5])
        self.assertIn("Geometric mean over 8 page/switch cells: CPU 1.50, busy 1.50.", lines)

    def test_only_runs_present_on_both_sides_are_paired(self):
        base, head = self.measured(1.0), self.measured(0.8)
        os.remove(os.path.join(head, "bench-2.json"))
        result, lines = COMPARE.compare(base, head)
        self.assertEqual([round(ratio, 6) for ratio in result["run_cpu_ratios"]], [0.8, 0.8])
        self.assertTrue(any("run 1 0.80, run 3 0.80" in line for line in lines), lines)

    def test_main_needs_both_summaries(self):
        self.assertEqual(COMPARE.main(["compare-bench.py", self.measured(1.0), tempfile.mkdtemp()]), 1)
        self.assertEqual(COMPARE.main(["compare-bench.py"]), 2)


if __name__ == "__main__":
    unittest.main()
