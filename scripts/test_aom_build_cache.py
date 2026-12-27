"""Synthetic CI fixtures for the signed compiler cache. No Swift toolchain required."""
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

from aom_build_cache import APP, CORE, DB, MAIN, MAPS, NATIVE, OBJECTS, SDK_IMPORTS, Snapshot, role, source_keys
from aom_build_cache import stage, recover

EDIT = Path(APP) / "View.swift"
TITLE, MARK = b"before", b"edited"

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
    put(root / PRODUCT, TITLE).chmod(0o755)


class MergeSourceTimes(unittest.TestCase):
    def test_merge_cannot_reuse_other_parents_source_timestamp(self):
        script = Path(__file__).resolve().with_name("ci-restore-mtimes.sh")
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            t0, t1, t2, t3 = range(1_700_000_000, 1_700_000_004)

            def git(*args, at=t0):
                date = f"{at} +0000"
                return subprocess.run(
                    ["git", "-c", "user.name=AOM CI", "-c", "user.email=ci@example.invalid",
                     "-c", "commit.gpgSign=false", *args], cwd=repo, check=True,
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                    env={**os.environ, "GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date},
                ).stdout.strip()

            git("init", "-b", "published")
            stable = put(repo / "Unchanged.swift", b"same")
            source = put(repo / "Input.swift", b"base")
            git("add", "Unchanged.swift", "Input.swift")
            git("commit", "-m", "base")
            base = git("rev-parse", "HEAD")
            put(source, b"cached")
            git("commit", "-am", "published", at=t2)
            subprocess.run(["bash", script], cwd=repo, check=True)
            self.assertEqual(int(source.stat().st_mtime), t2)

            git("checkout", "-b", "candidate", base)
            put(source, b"edited")  # same length, different contents
            git("commit", "-am", "candidate", at=t1)
            git("merge", "--no-ff", "-s", "ours", "published", "-m", "keep candidate", at=t3)
            subprocess.run(["bash", script], cwd=repo, check=True)
            self.assertEqual(source.read_bytes(), b"edited")
            self.assertEqual(int(source.stat().st_mtime), t3)
            self.assertEqual(int(stable.stat().st_mtime), t0)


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

    def test_merged_arm64_header_and_unexpected_header(self):
        header = put(self.scratch / MAPS / "AOMCore-Swift.h",
                     b"#if 0\n#elif defined(__arm64__) && __arm64__\n// Generated by Apple Swift version 6.4\n")
        from aom_build_cache import fingerprint
        fingerprint(header)
        header.write_bytes(b"#if 0\n#else\nnot a compiler header")
        with self.assertRaisesRegex(ValueError, "unexpected compiler format"):
            fingerprint(header)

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
                     CORE + "/model.swift", NATIVE + "/native.m", MAIN + "/main.swift"):
            put(repo / name, b"input")
        put(repo / EDIT, TITLE)
        return repo

    def test_fingerprints_cover_actual_source_and_context(self):
        repo = self.project()
        original, ui = source_keys(repo, "context")
        self.assertNotEqual(source_keys(repo, "new SDK")[0], original)
        put(repo / APP / "App/Info.plist", b"new build number")
        self.assertEqual(source_keys(repo, "context"), (original, ui))
        stamp = (repo / EDIT).stat().st_mtime_ns
        put(repo / EDIT, MARK)
        os.utime(repo / EDIT, ns=(stamp, stamp))
        updated, app = source_keys(repo, "context")
        self.assertEqual(updated, original)
        self.assertNotEqual(app, ui)
        put(repo / MAIN / "main.swift", b"different")
        self.assertEqual(source_keys(repo, "context"), (original, source_keys(repo, "context")[1]))
        self.assertNotEqual(source_keys(repo, "context")[1], app, "the executable's file is app source")
        for name in ("Package.resolved", CORE + "/model.swift", NATIVE + "/native.m"):
            put(repo / name, b"different")
            family, _ = source_keys(repo, "context")
            self.assertNotEqual(family, original)
            original = family

    def archive(self):
        self.family, self.app = "a" * 64, "b" * 64
        key = stage(self.scratch, self.cache, self.family, self.app)
        shutil.rmtree(self.scratch)
        return key

    def test_archived_exact_and_changed_app(self):
        stamp = (self.scratch / self.obj).stat().st_mtime_ns
        key = self.archive()
        os.utime(self.cache / "files" / self.obj, (1, 1))
        self.assertEqual(recover(self.scratch, self.cache, self.family, self.app, key), "exact")
        self.assertEqual((self.scratch / self.obj).stat().st_mtime_ns, stamp)
        self.assertFalse((self.scratch / PRODUCT).exists())
        shutil.rmtree(self.scratch)
        self.assertEqual(recover(self.scratch, self.cache, self.family, "c" * 64, key), "core-only")
        self.assertFalse((self.scratch / self.obj).exists())
        self.assertFalse((self.scratch / PRODUCT).exists())

    def test_archived_wrong_scope_or_modified_inventory(self):
        key = self.archive()
        for bad in (key.replace("v2", "v1"), key.replace(self.app, "d" * 64),
                    key.replace(self.family, "d" * 64), key + "-extra"):
            with self.assertRaises(ValueError):
                recover(self.scratch, self.cache, self.family, self.app, bad)
        index = self.cache / "inventory.json"
        index.write_bytes(index.read_bytes() + b" ")
        with self.assertRaises(ValueError):
            recover(self.scratch, self.cache, self.family, self.app, key)
        self.assertFalse(self.scratch.exists())

    def test_archive_damaged_object_and_index_symlink(self):
        key = self.archive()
        (self.cache / "files" / self.obj).write_bytes(OBJ[:-1] + b"x")
        with self.assertRaises(ValueError):
            recover(self.scratch, self.cache, self.family, "c" * 64, key)
        index = self.cache / "inventory.json"
        index.rename(self.root / "outside")
        index.symlink_to(self.root / "outside")
        with self.assertRaises(ValueError):
            recover(self.scratch, self.cache, self.family, self.app, key)
        self.assertFalse(self.scratch.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
