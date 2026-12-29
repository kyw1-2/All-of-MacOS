"""Release routing and request shapes must agree; no macOS runner needed."""
from pathlib import Path
import os
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ReleaseContract(unittest.TestCase):
    def test_router_and_publish_paths_match_in_both_directions(self):
        release = (ROOT / ".github/workflows/release.yml").read_text()
        paths = release.split("    paths:\n", 1)[1].split("  workflow_dispatch:", 1)[0]
        release_paths = {m.removesuffix("/**") + ("/*" if m.endswith("/**") else "")
                         for m in re.findall(r'^      - "([^"]+)"$', paths, re.M)}
        router = (ROOT / "scripts/ci-change-kind.sh").read_text().split('case "$path" in\n', 1)[1].split(")\n", 1)[0]
        cases = {part.strip() for part in router.replace("\\\n", "").split("|")}
        self.assertTrue(release_paths)
        self.assertEqual(cases, release_paths)

    def test_compiler_selection_ignores_legacy_cache_and_clears_stale_flags(self):
        script = ROOT / "scripts/aom-compile-mode.sh"
        with tempfile.TemporaryDirectory() as directory:
            stub = Path(directory, "swift")
            stub.write_text('#!/bin/bash\nprintf "toolchains: native default \\n"\n')
            stub.chmod(0o755)
            for cache in ("disabled", "exact", "core-only", "cold"):
                for request, mode, flag in (("files", "native-files", "1"), ("whole", "toolchain-wmo", "")):
                    env = {**os.environ, "PATH": directory + ":" + os.environ["PATH"],
                           "ALLOFMACOS_RELEASE_CACHE": cache, "ALLOFMACOS_COMPILE": request, "AOM_COMPILE_BY_FILE": "old"}
                    selectors = subprocess.check_output(["bash", "-c", 'source "$1"; aom_select_release_mode; '
                            'printf "%s|%s" "$compile_mode" "${AOM_COMPILE_BY_FILE:-}"', "test", script],
                            env=env, text=True)
                    self.assertEqual(selectors.splitlines()[-1], mode + "|" + flag)

    def test_representative_product_test_and_document(self):
        for expected, paths in {
            "product": ["AOMMenuBarNative/Example.m", "AOMMain/main.swift", "scripts/aomctl.py", "scripts/build-webp.sh"],
            "tests": ["AllOfMacOSTests/example.swift", "scripts/aom_build_cache.py", "scripts/test_view_opacity.py",
                      "scripts/ci-static-checks.sh"],
            "other": ["docs/design.md"],
        }.items():
            for path in paths:
                out = subprocess.check_output(["bash", ROOT / "scripts/ci-change-kind.sh", "-"], input=path+"\n", text=True)
                self.assertEqual(out.strip(), expected, path)


if __name__ == "__main__":
    unittest.main()
