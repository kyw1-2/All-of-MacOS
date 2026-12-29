from pathlib import Path
import importlib.util
from unittest import TestCase, main
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("report", Path(__file__).with_name("ci-suite-report.py"))
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)


class SuiteReportTests(TestCase):
    def test_instrumentation_never_extends_xctest_window(self):
        r = report.SuiteReport(set(), clock=lambda: 1000)
        self.assertEqual(r.coverage_budget(1), 1 + 35 * 60)
        r.accept("Test Case '-[Tests.One testExample]' started.")
        self.assertEqual(r.coverage_budget(1), 1000 + 25 * 60)

    def test_compiler_failure_has_an_empty_nonmasking_summary(self):
        r = report.SuiteReport(set())
        with patch.dict("os.environ", {"GITHUB_STEP_SUMMARY": ""}):
            r.summary(strict=False)
            with self.assertRaises(SystemExit):
                r.summary()

    def test_name_timeout_and_skip(self):
        now = [0]
        r = report.SuiteReport({"Live/testHardware"}, clock=lambda: now[0])
        r.accept("Test Case '-[AllOfMacOSTests.Live testHardware]' started.")
        now[0] = 181
        self.assertEqual(r.over_budget(180), "Live/testHardware")
        r.accept("Test Case '-[AllOfMacOSTests.Live testHardware]' skipped (0.003 seconds).")
        self.assertIsNone(r.over_budget(180))
        with patch.dict("os.environ", {"GITHUB_STEP_SUMMARY": ""}):
            r.summary()
            r.accept("Test Case '-[AOM.Fixture testRequired]' skipped (0.001 seconds).")
            with self.assertRaises(SystemExit):
                r.summary()


if __name__ == "__main__":
    main()
