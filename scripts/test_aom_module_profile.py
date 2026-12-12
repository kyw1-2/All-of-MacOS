"""Synthetic, Linux-only preflight; no Swift invocation or network."""
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from aom_module_profile import (API, APP, BODY_MARK, BODY_OLD, CORE, NEW, OLD, TEXT, UI,
                                driver_flags, edit, phases,
                                swiftmodule_hash, validate_flags)


class ModuleProfileTests(unittest.TestCase):
    def test_requirements_and_compilation_are_not_frontend_counts(self):
        flags = driver_flags([
            "builtin-Swift-Compilation-Requirements -- /bin/swiftc -module-name AllOfMacOS -O -whole-module-optimization",
            "builtin-Swift-Compilation -- /bin/swiftc -module-name AllOfMacOS -O -whole-module-optimization",
            "swift-frontend -module-name AOMCore -O -wmo",
            "swiftc -module-name AllOfMacOSTests -Onone",
        ])
        self.assertEqual(flags, {APP: ["-O", "-whole-module-optimization"], CORE: ["-O", "-wmo"]})
        validate_flags(flags, {APP, CORE}, "release")
        validate_flags({APP: ["-Onone"]}, {APP}, "debug")

    def test_missing_and_conflicting_release_flags_fail_closed(self):
        for flags in ([], ["-O"], ["-Osize", "-wmo"], ["-O", "-Onone", "-wmo"],
                      ["-O", "-wmo", "-no-whole-module-optimization"]):
            with self.assertRaises(ValueError):
                validate_flags({APP: flags}, {APP}, "release")

    def test_repeated_frontends_do_not_double_count_overlap(self):
        with TemporaryDirectory() as temp:
            def record(program, module, start, end):
                p = Path(temp) / f"stats-{start * 1000000}-{program}-{module}-all-arm64-o-O-1.json"
                p.write_text(json.dumps({"time.swift.SIL.wall": 3.0, "time.swift.SIL.user": 1.5,
                                         "unrelated.wall": 999}))
                os.utime(p, (end, end))
            record("swift-frontend", CORE, 100, 106)
            record("swift-frontend", CORE, 102, 108)
            record("swift-frontend", TEXT, 104, 111)
            record("swift-frontend", APP, 112, 118)
            record("swift-driver", APP, 99, 120)
            record("swift-frontend", "Foundation", 99, 100)
            totals, overlap = phases(Path(temp).glob("*.json"))
            self.assertEqual(totals, {CORE: {"swift.SIL": 6}, TEXT: {"swift.SIL": 3}, APP: {"swift.SIL": 3}})
            self.assertEqual(overlap, 4)
            self.assertEqual(phases([]), ({}, None))

    def test_edits_are_isolated_and_same_size_ui_is_not_reapplied(self):
        for side, path in API.items():
            with TemporaryDirectory() as temp:
                root = Path(temp)
                (root / UI).parent.mkdir(parents=True)
                (root / UI).write_bytes(OLD)
                (root / path).parent.mkdir(parents=True)
                (root / path).write_bytes(BODY_OLD + b"\n")
                edit(root, side, "ui")
                self.assertEqual((root / UI).read_bytes(), NEW)
                self.assertEqual(len(NEW), len(OLD))
                with self.assertRaises(ValueError):
                    edit(root, side, "ui")
                edit(root, side, "body")
                self.assertEqual((root / path).read_bytes(), b'guard text != "' + BODY_MARK
                                 + b'", let input = normalized(text) else { return nil }\n')
                edit(root, side, "api")
                self.assertIn("public static var aomBoundaryProbe749", (root / path).read_text())

    def test_public_module_receipt_supports_both_swift_build_layouts(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            with self.assertRaises(ValueError):
                swiftmodule_hash(root, TEXT)
            direct = root / "Objects-normal" / (TEXT + ".swiftmodule")
            direct.parent.mkdir()
            direct.write_bytes(b"before")
            before = swiftmodule_hash(root, TEXT)
            nested = root / (TEXT + ".swiftmodule") / "arm64-apple-macos.swiftmodule"
            nested.parent.mkdir()
            nested.write_bytes(b"before")
            self.assertEqual(swiftmodule_hash(root, TEXT), before)
            nested.write_bytes(b"after")
            self.assertNotEqual(swiftmodule_hash(root, TEXT), before)


if __name__ == "__main__":
    unittest.main()
