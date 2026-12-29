"""New Core files do not acquire SwiftUI/AppKit by accident. Explicitly review
each path and framework needed by a UI adapter (not all AppKit APIs are views).
Keep this lightweight: no macOS runner, SDK, AST or type-check build."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / "scripts/baselines/core-ui-imports.txt"
# Catch scoped and qualified imports as well as ordinary import SwiftUI.
PATTERN = re.compile(r"^\s*(?:(?:@[\w.]+(?:\([^()]*\))?|(?:public|open|internal|private|fileprivate|package))\s+)*"
                     r"import\s+(?:(?:struct|class|enum|func|let|var|protocol|typealias)\s+)?"
                     r"(SwiftUI|AppKit)(?=\s|\.|;|$)", re.MULTILINE)


def inventory():
    return {f"{p.relative_to(ROOT).as_posix()}\t{module}"
            for p in (ROOT / "AOMCore").rglob("*.swift")
            for module in PATTERN.findall(p.read_text(encoding="utf-8"))}


class CoreBoundary(unittest.TestCase):
    def test_inventory_only_contains_reviewed_imports(self):
        # A removed dependency must leave the allowlist, so it cannot creep back.
        allowed = {line for line in BASELINE.read_text(encoding="utf-8").splitlines() if line and not line.startswith("#")}
        actual = inventory()
        self.assertEqual(actual - allowed, set(), "Move presentation out of Core, or document why the adapter belongs here")
        self.assertEqual(allowed - actual, set(), "Remove the unused Core dependency from the allowlist")

    def test_import_syntax(self):
        source = "// import SwiftUI\n@preconcurrency import AppKit\npublic import struct SwiftUI.Color\nimport AppKitExtra\n"
        self.assertEqual(PATTERN.findall(source), ["AppKit", "SwiftUI"])


if __name__ == "__main__":
    unittest.main()
