"""9.2 ("I open the launcher, I take a capture, and AOM's window jumps up").

macOS raises an app's main window by itself whenever the app comes forward with
no other window waiting for the keys. `AOMStandIn` takes its place, but only if
it is there first, so AOM comes forward in one place: a window is shown with
`AOMOverlayActivation.present`, a question asked with `runModal`, a file picker
opened with `begin` or `beginSheet`. Here nothing goes around that. The app
delegate may, to open the main window itself."""
import glob
import os
import re
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHARED = "AOMOverlayActivation.swift"
RULES = (
    (r"\bNSApp(?:lication\.shared)?\.activate\(", {SHARED, "AppDelegate.swift"},
     "brings AOM forward by itself; use AOMOverlayActivation.present, runModal or begin"),
    (r"\.runModal\(\)", {SHARED}, "asks by itself; use AOMOverlayActivation.runModal(…)"),
    (r"\b\w*(?:[pP]anel|[pP]icker|open|save)\.begin\b(?=\s*[({])", {SHARED}, "opens a file picker by itself; use AOMOverlayActivation.begin(…)"),
)


def code(text):
    """The source without its comments, line for line."""
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group().count("\n"), text, flags=re.S)
    return re.sub(r"(?m)(^|[^:\"])//.*$", r"\1", text)


def findings(name, text):
    text = code(text)
    for pattern, allowed, why in RULES:
        if name in allowed:
            continue
        for match in re.finditer(pattern, text):
            yield text.count("\n", 0, match.start()) + 1, why


class AppActivation(unittest.TestCase):
    def test_nothing_brings_the_app_forward_by_itself(self):
        found = []
        for folder in ("AllOfMacOS", "AOMCore", "AOMMain"):
            for path in glob.glob(os.path.join(ROOT, folder, "**", "*.swift"), recursive=True):
                with open(path, encoding="utf-8") as file:
                    for line, why in findings(os.path.basename(path), file.read()):
                        found.append(f"{os.path.relpath(path, ROOT)}:{line} {why}")
        self.assertEqual(found, [], "\n" + "\n".join(found))

    def test_it_sees_each_way_around(self):
        for text in ("NSApp.activate(ignoringOtherApps: true)", "NSApplication.shared.activate()", "guard alert.runModal() == .OK",
                     "panel.begin { response in", "picker.begin(completionHandler: done)", "savePanel.begin {"):
            self.assertEqual(len(list(findings("Page.swift", text))), 1, text)

    def test_it_leaves_the_rest_alone(self):
        for text in ("AOMOverlayActivation.runModal(alert)", "AOMOverlayActivation.begin(panel) { _ in }", "// NSApp.activate() raised it",
                     "app.activate(options: [])", "launcherGate.begin()", "/* panel.begin { */"):
            self.assertEqual(list(findings("Page.swift", text)), [], text)
        self.assertEqual(list(findings(SHARED, "NSApp.activate(ignoringOtherApps: true)")), [])


if __name__ == "__main__":
    unittest.main()
