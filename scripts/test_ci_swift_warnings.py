"""The warning ratchet tolerates moved lines, not new sites or other modules."""
import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("ci_swift_warnings", Path(__file__).with_name("ci_swift_warnings.py"))
warnings_module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(warnings_module)
FIXTURES = {"AOMCore/Models/Thing.swift", "AOMCore/Views/Thing.swift", "AOMCore/Views/Another.swift",
            "AOMCore/Thing.swift", "AOMCore/T.swift", "AOMMain/main.swift", "NewUI/Views/Fresh.swift"}


def warnings(lines):
    return warnings_module.warnings(lines, FIXTURES)


class SwiftWarningInventory(unittest.TestCase):
    def test_batch_repetitions_color_and_line_movement_do_not_consume_another_slot(self):
        message = "capture of 'value' with non-Sendable type"
        old = f"/Users/runner/work/AOM/AOM/AOMCore/Models/Thing.swift:21:9: warning: {message} [#SendableClosureCaptures]"
        current = f"AOMCore/Models/Thing.swift:28:11: warning: {message}"
        self.assertEqual(warnings([old, old]), warnings(["\033[33m" + current + "\033[0m", current]))

    def test_incremental_build_cannot_spend_two_slots_in_one_file_or_another_files_slot(self):
        old = "AOMCore/Views/Thing.swift:7:3: warning: accidental cross-actor access"
        duplicate = old.replace(":7:", ":17:")
        other = old.replace("Thing.swift", "Another.swift")
        extra = warnings([old, duplicate, other]) - warnings([old])
        self.assertEqual(sum(extra.values()), 2)
        self.assertEqual({file for file, _ in extra}, {"AOMCore/Views/Thing.swift", "AOMCore/Views/Another.swift"})

    def test_new_target_scanned_without_extending_a_hardcoded_module_list(self):
        lines = ["/runner/work/a/NewUI/Views/Fresh.swift:5:9: warning: new UI issue",
                 "/runner/work/a/.build/checkouts/third-party/NewUI/Other.swift:5:9: warning: vendor"]
        self.assertEqual(warnings(lines), {("NewUI/Views/Fresh.swift", "new UI issue"): 1})

    def test_colorized_typecheck_receipt_ignores_source_excerpt_and_duplicates(self):
        # Matches the ANSI-painted 8.18 code-health artifact, as emitted by
        # Swift Build. Raw and colored diagnostics represent the same site.
        colored = ("AOMCore/Thing.swift:43:38: \033[1;33mwarning: \033[1;39m"
                   "getter for property 'body' took 14756ms to type-check (limit: 150ms)\033[0;0m")
        raw = "AOMCore/Thing.swift:43:38: warning: getter for property 'body' took 14756ms to type-check (limit: 150ms)"
        caret = "    |      `- warning: getter for property 'body' took 14756ms to type-check (limit: 150ms)"
        lines = [colored, raw, caret, "AOMCore/Thing.swift:8:3: warning: expression took 153.5ms to type-check"]
        self.assertEqual(warnings_module.timings(lines, FIXTURES), [(14756, raw), (153.5, lines[-1])])
        self.assertFalse(warnings(lines))

    def test_periphery_38_unquoted_availability_comma_does_not_shift_hint(self):
        header = "Kind,Name,Modifiers,Attributes,Accessibility,IDs,Location,Hints"
        lines = [header,
                 "class,Word,available(macOS 15.0, *),final|public,public,s:Word,AOMCore/Word.swift:6:20,redundantPublicAccessibility",
                 "var.instance,other,,,public,s:other,AOMCore/Word.swift:8:9,unused"]
        self.assertEqual(warnings_module.periphery_counts(lines), {"redundantPublicAccessibility": 1, "unused": 1})
        with self.assertRaises(ValueError):
            warnings_module.periphery_counts([header, "class,truncated"])

    def test_compiler_notes_timing_and_tests_are_not_release_warnings(self):
        lines = ["AOMCore/Thing.swift:1:9: note: this is a note",
                 "AllOfMacOSTests/T.swift:1:9: warning: test-only",
                 "AOMCore/T.swift:1:9: warning: instance method took 152ms to type-check",
                 "signed-release\tBuild\t2026-12-29T11:18:30Z /Users/runner/work/AOM/AOM/AOMMain/main.swift:2:1: warning: new"]
        self.assertEqual(warnings(lines), {("AOMMain/main.swift", "new"): 1})


if __name__ == "__main__":
    unittest.main()
