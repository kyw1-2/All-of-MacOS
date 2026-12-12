"""Synthetic CI fixtures for the isolated cache proof. No Swift toolchain required."""
from contextlib import closing
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from aom_build_cache import APP, CORE, DB, MAPS, NATIVE, OBJECTS, SDK_IMPORTS, Snapshot, role, source_keys
import aom_cache_probe as probe

OBJ = bytes.fromhex("cffaedfe0c0000010000000001000000") + bytes(32)
PRODUCT = Path("out/Products/Release") / APP


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return path


def seed(root):
    (root / DB).parent.mkdir(parents=True, exist_ok=True)
    with closing(sqlite3.connect(root / DB)) as conn:
        conn.executescript("create table key_names(id integer); insert into key_names values(1);"
                           "create table rule_results(key_id integer); insert into rule_results values(1);")
    for folder, module in OBJECTS.items():
        put(root / folder / "file.o", OBJ)
        if module != NATIVE:
            put(root / folder / (module + ".swiftmodule"), bytes.fromhex("e29ca80e") + bytes(20))
    put(root / PRODUCT, probe.TITLE).chmod(0o755)


class Proof(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.root = Path(t.name)
        self.scratch = self.root / "scratch"
        self.cache = self.root / "candidate"
        self.obj = next(folder for folder, m in OBJECTS.items() if m == APP) / "file.o"
        seed(self.scratch)

    def snapshot(self):
        result = Snapshot.capture(self.scratch, self.cache, "family", "original")
        shutil.rmtree(self.scratch)
        return result

    def test_allowlist_and_exact_round_trip(self):
        forbidden = ["out/Products/Release/trick.o", "fake.dmg", "keychain.db",
                     "out/Products/Release/AllOfMacOS.dSYM/Contents/file.o",
                     "out/Intermediates.noindex/XCBuildData/attachments/file.o",
                     self.obj.parent / "signing.p12", self.obj.parent / "commands.resp",
                     self.obj.parent / "entitlements.xcent", self.obj.parent / "plugin.dylib",
                     self.obj.parent / "arbitrary.json", self.obj.parent / "other.swiftmodule"]
        for path in forbidden:
            put(self.scratch / path, OBJ)
        stamp = (self.scratch / self.obj).stat().st_mtime_ns
        snap = self.snapshot()
        self.assertEqual(snap.restore("family", "original"), "exact")
        for root in (self.cache, self.scratch):
            self.assertFalse((root / "out/Products").exists())
            self.assertFalse(any((root / p).exists() for p in forbidden))
            self.assertEqual((root / self.obj).stat().st_mtime_ns, stamp)
            self.assertEqual((root / self.obj).read_bytes(), OBJ)

    def test_ui_change_drops_app_and_ambiguous_imports(self):
        put(self.scratch / "out/SDKExplicitPrecompiledModules/Foo.pcm", OBJ)
        snap = self.snapshot()
        self.assertEqual(snap.restore("family", "changed"), "core-only")
        self.assertEqual({role(p.relative_to(self.scratch)) for p in self.scratch.rglob("*")
                          if p.is_file()}, {"db", CORE, NATIVE})

    def test_only_named_driver_files_and_declared_core_imports_survive_edit(self):
        folder = next(p for p, m in OBJECTS.items() if m == CORE)
        source = str(Path.cwd() / CORE / "Sample.swift")
        put(self.scratch / folder / "AOMCore.SwiftFileList", (source + "\n").encode())
        put(self.scratch / folder / "AOMCore-OutputFileMap.json",
            json.dumps({"": {}, source: {"object": str(self.scratch / folder / "file.o")}}).encode())
        put(self.scratch / folder / "AOMCore.abi.json", b'{"ABIRoot":{"kind":"Root"}}')
        put(self.scratch / folder / "AOMCore_const_extract_protocols.json", b'["AppIntent"]')
        put(self.scratch / MAPS / "AOMCore.modulemap",
            b'module AOMCore {\nheader "AOMCore-Swift.h"\nexport *\n}')
        required = put(self.scratch / SDK_IMPORTS / "Imported.pcm", OBJ)
        unused = put(self.scratch / SDK_IMPORTS / "OnlyUI.pcm", OBJ)
        receipt = put(self.scratch / folder / "AOMCore-dependencies-1.json",
                      json.dumps([{"clangModulePath": str(required)}]).encode())
        snap = self.snapshot()
        snap.restore("family", "changed")
        self.assertTrue(required.exists())
        self.assertFalse(unused.exists())
        self.assertFalse(receipt.exists())
        self.assertTrue((self.scratch / folder / "AOMCore.abi.json").is_file())
        self.assertTrue((self.scratch / MAPS / "AOMCore.modulemap").is_file())

    def test_driver_paths_cannot_escape_their_module(self):
        invalid = {"": {"object": str(self.root / "outside.o")}}
        path = put(self.scratch / self.obj.parent / "AllOfMacOS-OutputFileMap.json",
                   json.dumps(invalid).encode())
        with self.assertRaisesRegex(ValueError, "invalid driver metadata"):
            self.snapshot()
        path.unlink()
        put(self.scratch / MAPS / "AOMCore.modulemap", b'module AOMCore { header "/tmp/x" }')
        with self.assertRaisesRegex(ValueError, "invalid driver metadata"):
            self.snapshot()

    def test_manifest_reports_gaps_but_is_never_staged(self):
        omitted = put(self.scratch / self.obj.parent / "flags.resp", b"generated")
        data = {"client": {"file-system": "device-agnostic"},
                "commands": {"SwiftDriver Compilation AOMCore": {
                    "inputs": [str(omitted)], "outputs": [str(self.scratch / self.obj)]}}}
        manifest = DB.parent / "example.xcbuilddata/manifest.json"
        put(self.scratch / manifest, json.dumps(data).encode())
        snap = Snapshot.capture(self.scratch, self.cache, "family", "original")
        with patch.object(probe, "report") as report:
            probe.coverage(snap)
        result = report.call_args[0][0]
        self.assertIn("device-agnostic", result)
        self.assertIn("'.resp': 1", result)
        self.assertNotIn("'.o'", result)
        self.assertFalse((self.cache / manifest).exists())

    def test_wrong_family_never_writes(self):
        with self.assertRaises(ValueError):
            self.snapshot().restore("different", "original")
        self.assertFalse(self.scratch.exists())

    def test_unknown_backend_or_incomplete_database(self):
        legacy = put(self.scratch / "build.db", b"legacy")
        with self.assertRaises(ValueError):
            self.snapshot()
        legacy.unlink()
        wal = put(self.scratch / (str(DB) + "-wal"), b"wal")
        with self.assertRaises(ValueError):
            self.snapshot()
        wal.unlink()
        put(self.scratch / DB, b"SQLite format 3\0" + bytes(100))
        with self.assertRaises(sqlite3.DatabaseError):
            self.snapshot()
        self.assertFalse(self.cache.exists())

    def test_only_dependency_metadata_in_d_files(self):
        path = self.scratch / self.obj.parent / "invalid.d"
        put(path, b"not a compiler dependency")
        with self.assertRaises(ValueError):
            self.snapshot()
        put(path, b"/example/temporary/target.o: /example/input.swift")
        self.snapshot()

    def test_failed_copy_never_publishes_a_partial_tree(self):
        with patch.object(shutil, "copyfile", side_effect=OSError("temporary failure")):
            with self.assertRaises(OSError):
                self.snapshot()
        self.assertFalse(self.cache.exists())
        self.assertTrue((self.scratch / PRODUCT).exists())

    def test_missing_module(self):
        (self.scratch / self.obj.parent / (APP + ".swiftmodule")).unlink()
        with self.assertRaises(ValueError):
            self.snapshot()

    def test_disguised_executable_and_links(self):
        file = self.scratch / self.obj
        for payload in (OBJ[:12] + b"\2" + OBJ[13:], b"#!/bin/sh", b"\xca\xfe\xba\xbe"):
            file.write_bytes(payload)
            with self.assertRaises(ValueError):
                self.snapshot()
        file.write_bytes(OBJ)
        file.chmod(0o755)
        with self.assertRaises(ValueError):
            self.snapshot()
        file.chmod(0o644)
        os.link(file, self.root / "outside")
        with self.assertRaises(ValueError):
            self.snapshot()
        file.unlink()
        file.symlink_to(self.root / "outside")
        with self.assertRaises(ValueError):
            self.snapshot()
        file.unlink()
        file.parent.rename(self.root / "other")
        file.parent.symlink_to(self.root / "other")
        with self.assertRaises(ValueError):
            self.snapshot()

    def test_corruption_and_extra_entries_rejected_atomically(self):
        snap = self.snapshot()
        extra = put(self.cache / PRODUCT, b"stale")
        with self.assertRaises(ValueError):
            snap.restore("family", "original")
        extra.unlink()
        obj = self.cache / self.obj
        stamp = obj.stat().st_mtime_ns
        obj.write_bytes(OBJ[:-1] + b"x")
        os.utime(obj, ns=(stamp, stamp))
        with self.assertRaises(ValueError):
            snap.restore("family", "original")
        obj.unlink()
        with self.assertRaises(ValueError):
            snap.restore("family", "original")
        self.assertFalse(self.scratch.exists())

    def test_never_restore_over_a_partial_scratch(self):
        snap = self.snapshot()
        put(self.scratch / PRODUCT, b"user")
        with self.assertRaises(ValueError):
            snap.restore("family", "original")
        self.assertEqual((self.scratch / PRODUCT).read_bytes(), b"user")

    def project(self):
        repo = self.root / "repo"
        for name in ("Package.swift", "build-and-sign.sh", ".github/workflows/release.yml",
                     "scripts/ci-restore-mtimes.sh", "scripts/aom_build_cache.py",
                     CORE + "/model.swift", NATIVE + "/native.m"):
            put(repo / name, b"input")
        put(repo / probe.EDIT, probe.TITLE)
        return repo

    def test_fingerprints_cover_actual_source_and_context(self):
        repo = self.project()
        original, ui = source_keys(repo, "context")
        self.assertNotEqual(source_keys(repo, "new SDK")[0], original)
        put(repo / probe.EDIT, probe.MARK)
        updated, app = source_keys(repo, "context")
        self.assertEqual(updated, original)
        self.assertNotEqual(app, ui)
        for name in ("Package.resolved", CORE + "/model.swift", NATIVE + "/native.m"):
            put(repo / name, b"different")
            family, _ = source_keys(repo, "context")
            self.assertNotEqual(family, original)
            original = family

    def test_stale_executable_does_not_count_as_success(self):
        shutil.rmtree(self.scratch)

        def stale(*args, **kwargs):
            put(self.scratch / PRODUCT, probe.TITLE).chmod(0o755)
            return subprocess.CompletedProcess(args, 0)

        with patch.object(probe, "output", return_value=str((self.scratch / PRODUCT).parent)), \
                patch.object(probe, "report"), patch.object(subprocess, "run", stale):
            with self.assertRaisesRegex(ValueError, "stale"):
                probe.build("guard", self.scratch, ["swift", "build"], True)

    def test_probe_orders_and_backdated_edit_without_swift(self):
        repo = self.project()
        stamp = (repo / probe.EDIT).stat().st_mtime_ns
        cwd = Path.cwd()
        self.addCleanup(os.chdir, cwd)
        os.chdir(repo)
        shutil.rmtree(self.scratch)

        def fake(*args, **kwargs):
            self.assertEqual(probe.EDIT.stat().st_mtime_ns, stamp)
            if not self.scratch.exists():
                seed(self.scratch)
                phases.append("cold")
            else:
                self.assertFalse((self.scratch / PRODUCT).exists())
                restored_app = (self.scratch / self.obj).exists()
                self.assertEqual(restored_app, probe.EDIT.read_bytes() == probe.TITLE)
                phases.append("warm")
            put(self.scratch / PRODUCT, probe.EDIT.read_bytes()).chmod(0o755)
            return subprocess.CompletedProcess(args, 0)

        def answer(*args):
            return str((self.scratch / PRODUCT).parent) if args[-1] == "--show-bin-path" else "3"

        with patch.object(probe, "output", answer), patch.object(probe, "report"), \
                patch.object(subprocess, "run", fake), patch.dict(os.environ, GITHUB_SHA="fake"):
            for suffix, expected in (("", ["cold", "warm"]), ("-ui", ["cold", "warm", "cold"]),
                                     ("-ui-reverse", ["cold", "cold", "warm"])):
                phases = []
                probe.experiment(self.root, probe.BRANCH + suffix)
                self.assertEqual(phases, expected)
                self.assertEqual(probe.EDIT.read_bytes(), probe.TITLE)
                shutil.rmtree(self.scratch)
                shutil.rmtree(self.cache)


if __name__ == "__main__":
    unittest.main(verbosity=2)
