"""LLVM repeated regions, absent files and non-executable lines do not inflate coverage."""
from pathlib import Path
import importlib.util
import unittest

path = Path(__file__).with_name("ci_changed_coverage.py")
spec = importlib.util.spec_from_file_location("coverage_diff", path)
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)


class CoverageTests(unittest.TestCase):
    def test_scoped_unique_executable_lines(self):
        result = m.coverage({"A.swift": {2, 4, 6}, "B.m": {7}}, [
            "SF:/ci/A.swift", "DA:2,1", "DA:4,0", "DA:2,9", "DA:3,1", "end_of_record",
            "SF:/external/A.swift", "DA:6,1", "end_of_record"], Path("/ci"))
        self.assertEqual(result, {"changed_source_lines": 4, "covered_changed_lines": 1,
                                  "executable_changed_lines": 2, "unmapped_files": ["B.m"]})

    def test_hunk_ranges(self):
        self.assertEqual(m.HUNK.findall("@@ -2,0 +3,3 @@\n@@ -56 +59 @@ fn\n@@ -80,2 +82,0 @@"),
                         [("3", "3"), ("59", ""), ("82", "0")])


if __name__ == "__main__":
    unittest.main()
