#!/usr/bin/env python3
"""No Swift invocation. Fail closed on unsupported, duplicated or stale evidence."""
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("probe", Path(__file__).with_name("ci_variant_proof.py"))
p = importlib.util.module_from_spec(spec)
spec.loader.exec_module(p)


class Proof(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.scratch = self.root / ".build"
        self.start = time.time_ns() - 10**9
        self.end = self.start + 120 * 10**9
        self.inputs = {str(self.root / f): f for f in (p.ENTRY, "AllOfMacOS/Views/A+B.swift")}
        self.trace = p.Trace()
        self.objects, self.maps, self.lists, self.commands = {}, {}, {}, {}
        self.symbols = {}
        self.header = bytes.fromhex("cffaedfe0c0000010000000001000000") + bytes(16)
        for role in ("product", "testable"):
            folder = self.scratch / "out/Intermediates.noindex/AllOfMacOS.build/Debug" / (
                "AllOfMacOS-p.build" if role == "product" else "AllOfMacOS-t.build") / "Objects-normal/arm64"
            folder.mkdir(parents=True)
            target = "AllOfMacOS" if role == "product" else "AllOfMacOS--1234567890ABCDEF-testable"
            self.maps[role] = folder / (target + "-OutputFileMap.json")
            self.lists[role] = folder / (target + ".SwiftFileList")
            self.lists[role].write_text("\n".join(self.inputs) + "\n")
            entries = {"": {"swift-dependencies": str(folder / "AllOfMacOS.swiftdeps")}}
            for source, name in self.inputs.items():
                obj = folder / (Path(name).stem + ".o")
                obj.write_bytes(self.header + (role if name == p.ENTRY else "unchanged").encode())
                entries[source] = {"object": str(obj)}
                self.objects[role, name] = obj
                if name == p.ENTRY:
                    self.symbols[obj] = {"main" if role == "product" else "AllOfMacOS_main"}
            self.maps[role].write_text(json.dumps(entries))
            extra = (" -Xfrontend -entry-point-function-name -Xfrontend AllOfMacOS_main"
                     if role == "testable" else "")
            self.commands[role] = (
                'builtin-SwiftDriver -- /toolchain/swiftc -module-name AllOfMacOS '
                '-Onone -enable-testing -parse-as-library -target arm64-apple-macos14.0 '
                '-swift-version 5 -output-file-map "' + str(self.maps[role]) +
                '" @"' + str(self.lists[role]) + '" -DSYNTHETIC_DO_NOT_PUBLISH' + extra
            ).encode()
            self.trace.consume(self.commands[role])

    def collect(self):
        return p.variants(self.trace, self.inputs, self.scratch, self.start, self.end, self.symbols.get)

    def test_pinned_manifest(self):
        self.assertEqual(len(p.sources(Path.cwd())), 572)

    def test_multiple_wrapper_lines_are_not_compiles(self):
        for marker in [b"builtin-Swift-Compilation-Requirements", b"builtin-Swift-Compilation"]:
            self.trace.consume(self.commands["product"].replace(b"builtin-SwiftDriver", marker))
        result = self.collect()
        self.assertEqual(result["distinct_driver_maps"], 2)
        self.assertEqual(result["distinct_objects"], 4)
        self.assertEqual(result["identical_object_bytes_by_source"], 1)
        self.assertEqual(result["tracked_flag_differences"], ["entry"])
        self.assertNotIn("SYNTHETIC", json.dumps(result))
        self.assertNotIn(str(self.root), json.dumps(result))

    def test_supported_target_name_and_quoted_response(self):
        self.lists["product"].write_text("\n".join('"' + s + '"' for s in self.inputs))
        for app in ("AllOfMacOS", "AllOfMacOS-A78FB-testable"):
            with self.subTest(app=app):
                old = self.maps["testable"]
                new = old.with_name(app + "-OutputFileMap.json")
                target = old.with_name(app + ".SwiftFileList")
                old.rename(new)
                self.lists["testable"].rename(target)
                self.trace.plans[new] = (target, *self.trace.plans.pop(old)[1:])
                self.assertEqual(self.collect()["variants"]["testable"]["target_suffix"], app != p.APP)
                self.trace.plans[old] = (self.lists["testable"], *self.trace.plans.pop(new)[1:])
                new.rename(old)
                target.rename(self.lists["testable"])

    def test_foreign_target_name_rejected(self):
        path = self.maps["testable"]
        self.trace.plans[path.with_name("AOMCore-OutputFileMap.json")] = self.trace.plans.pop(path)
        with self.assertRaisesRegex(p.EvidenceError, "driver-metadata-path"):
            self.collect()

    def test_no_proof_from_warnings_or_repeated_commands(self):
        self.trace = p.Trace()
        self.trace.consume(b"warning: AllOfMacOS-product and AllOfMacOS")
        self.trace.consume(self.commands["product"])
        self.trace.consume(self.commands["product"])
        with self.assertRaisesRegex(p.EvidenceError, "need-two"):
            self.collect()

    def test_compiler_label_only_or_requirements_only(self):
        self.assertIsNone(p.driver("warning: -module-name AllOfMacOS -output-file-map fake"))
        self.assertIsNone(p.driver("file:1: warning: " + self.commands["testable"].decode()))
        self.trace = p.Trace()
        for cmd in self.commands.values():
            self.trace.consume(cmd.replace(b"builtin-SwiftDriver", b"builtin-Swift-Compilation-Requirements"))
        self.assertEqual(self.collect()["distinct_objects"], 4)

    def test_variant_roles_cannot_be_guessed_from_directory(self):
        self.trace = p.Trace()
        self.trace.consume(self.commands["product"])
        self.trace.consume(self.commands["testable"].split(b" -Xfrontend")[0])
        with self.assertRaisesRegex(p.EvidenceError, "duplicate-entry"):
            self.collect()

    def test_entry_symbol_required_for_each_role(self):
        self.symbols[self.objects["testable", p.ENTRY]] = {"main"}
        with self.assertRaisesRegex(p.EvidenceError, "symbol"):
            self.collect()

    def test_nm_ignores_undefined_symbols(self):
        with patch.object(p, "run", return_value=" U _main\n00000000 T _AllOfMacOS_main\n0001 T _notmain\n"):
            self.assertEqual(p.symbols("entry.o"), {"AllOfMacOS_main"})

    def test_conflicting_driver(self):
        with self.assertRaisesRegex(p.EvidenceError, "conflicting"):
            self.trace.consume(self.commands["product"].replace(b"-enable-testing", b""))

    def test_bad_driver_flags(self):
        for token in (b"-O", b"-O -Onone", b"-Osize"):
            with self.subTest(token=token), self.assertRaises(p.EvidenceError):
                self.trace.consume(self.commands["product"].replace(b"-Onone", token))

    def test_missing_driver_source_list(self):
        with self.assertRaisesRegex(p.EvidenceError, "unsupported-driver"):
            self.trace.consume(self.commands["product"].replace(b".SwiftFileList", b".ignored"))

    def test_wrong_filelist(self):
        self.lists["testable"].write_text((next(iter(self.inputs)) + "\n") * 2)
        with self.assertRaisesRegex(p.EvidenceError, "filelist-source"):
            self.collect()

    def test_wrong_output_map(self):
        path = self.maps["testable"]
        data = json.loads(path.read_text())
        del data[next(iter(self.inputs))]
        path.write_text(json.dumps(data))
        with self.assertRaisesRegex(p.EvidenceError, "map-source"):
            self.collect()

    def test_map_cannot_claim_the_other_variant(self):
        self.maps["testable"].write_bytes(self.maps["product"].read_bytes())
        with self.assertRaisesRegex(p.EvidenceError, "foreign-object"):
            self.collect()

    def test_no_duplicate_map_fields(self):
        self.maps["testable"].write_text('{"":{},"":{}}')
        with self.assertRaisesRegex(p.EvidenceError, "duplicate-json"):
            self.collect()

    def test_stale_or_substituted_object(self):
        path = self.objects["product", p.ENTRY]
        os.utime(path, (1, 1))
        with self.assertRaisesRegex(p.EvidenceError, "stale"):
            self.collect()
        path.write_bytes(b"fake executable")
        with self.assertRaisesRegex(p.EvidenceError, "mach-o"):
            self.collect()
        path.unlink()
        path.symlink_to(self.objects["testable", p.ENTRY])
        with self.assertRaisesRegex(p.EvidenceError, "unsafe-output"):
            self.collect()

    def test_hard_link_not_two_receipts(self):
        path = self.objects["testable", p.ENTRY]
        path.unlink()
        os.link(self.objects["product", p.ENTRY], path)
        with self.assertRaisesRegex(p.EvidenceError, "unsafe-output"):
            self.collect()

    def test_explicit_frontend_clocks_not_driver_counts(self):
        for n in (1, 2):
            (self.root / f"stats-{n}-swift-frontend-AllOfMacOS-id.json").write_text(
                '{"time.swift-frontend.AllOfMacOS-example.wall":2.5,"time.swift.IRGen.wall":1.25}')
        (self.root / "stats-3-swift-frontend-AllOfMacOSTests-id.json").write_text("{}")
        result = p.frontend(self.root, self.start, self.end)
        self.assertEqual(result["reports"], 2)
        self.assertEqual(result["frontend_wall_sum_s"], 5)
        self.assertFalse(result["per_variant_attribution"])
        self.assertFalse(result["additive_elapsed"])
        (self.root / "stats-4-swift-frontend-AllOfMacOS-id.json").write_text(
            '{"time.swift-frontend.AllOfMacOS-example.wall":-1}')
        with self.assertRaisesRegex(p.EvidenceError, "timer"):
            p.frontend(self.root, self.start, self.end)

    def test_no_clocks_no_verified_result(self):
        with self.assertRaisesRegex(p.EvidenceError, "unsupported-frontend"):
            p.frontend(self.root, self.start, self.end)

    def test_unbounded_line_rejected(self):
        with self.assertRaisesRegex(p.EvidenceError, "verbose-bound"):
            self.trace.consume(b"x" * p.LIMIT)

    def test_missing_or_changed_suite(self):
        self.trace.consume(b"Executed 1421 tests, with 17 tests skipped and 0 failures")
        with self.assertRaisesRegex(p.EvidenceError, "suite-identities"):
            self.trace.tests()
        with self.assertRaisesRegex(p.EvidenceError, "test-terminal"):
            self.trace.consume(b"Test Case 'fake' passed")

    def test_unexpected_exception_must_not_leak_paths(self):
        with patch.dict(os.environ, RUNNER_TEMP=str(self.root)), patch("builtins.print"), \
                patch.object(p, "measure", side_effect=RuntimeError("SECRET_EXAMPLE")):
            self.assertEqual(p.main(), 1)
        text = (self.root / "aom-751-variant-summary.json").read_text()
        self.assertFalse(json.loads(text)["verified"])
        self.assertNotIn("SECRET_EXAMPLE", text)


if __name__ == "__main__":
    unittest.main()
