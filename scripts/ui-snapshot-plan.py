#!/usr/bin/env python3
"""Plan the existing AOM previews before allocating an Xcode runner.

Full is the default. Smoke is an explicit, narrow developer check; changed
compares against a supplied commit or the branch point and fails open to
the entire matrix when the change is shared, unknown, or cannot be read.
"""
import json
import os
import re
import subprocess
import sys

TABS = tuple(str(n) for n in range(1, 14))
SIZES = ("980x652", "1320x860")
EXTRAS = ("settings", "launcher", "menubarpanel", "automation-inspector",
          "folderrules-inspector", "files-inspector", "tool-archives", "tool-convert",
          "tool-compare", "tool-pdf-empty", "tool-cheat-empty", "tool-twofactor")
SETUP_STATES = ("setup-guide", "system-stats", "menu-settings")
MENU_STATES = ("menu-live", "menu-selection", "menu-customize")
LAUNCHER_STATES = ("launcher-results", "launcher-detail")
LAUNCHER_PATH = r"Launcher/|Palette/|AOMLauncher|QuickCommandPalette"

# Tab IDs are AOMMainTab.allCases, not the user's reordered sidebar. Extras
# name real --aom-preview-* windows, not an approximation by a nearby tab.
ROUTES = (
    (r"Workspace|HomeDashboard", "1", "menubarpanel"),
    (LAUNCHER_PATH, "", "launcher " + " ".join(LAUNCHER_STATES)),
    (r"MenuBar/|MenuBar[A-Z]|AOMMenuBar|AOMStatusMenu|AOMStatusPanel", "13", "menubarpanel"),
    (r"Automation|Workflow/|ModernGestures|TriggerList|GesturePreview|ActionList", "2", "automation-inspector"),
    (r"ModernWindowSnapping|SnapEditors|SnapZone|WindowPinning", "3", ""),
    (r"Capture|Annotation|Recording|ScreenRuler|PinnedScreenshot", "4", ""),
    (r"Clipboard", "5", ""),
    (r"Audio|AppAudioMixer", "6", ""),
    (r"SystemTools|HardwareCare|SensorsView|Display|MonitorControls", "7", ""),
    (r"Statistics|Insights/", "8", ""),
    (r"FolderRules", "9", "folderrules-inspector"),
    (r"TextActions/", "10", ""),
    (r"Files/", "11", "files-inspector"),
    (r"Focus/", "12", ""),
    (r"Settings|[A-Za-z]+SettingsView", "", "settings"),
    (r"Vault/", "", "tool-twofactor"),
    (r"Convert/", "", "tool-convert"),
    (r"Workflow/WorkflowSupport|WorkflowSupport/GestureHUD|Files/AOMToolWindows", "", "tool-cheat-empty"),
    (r"Files/AOMToolWindows", "", "tool-twofactor"),
    (r"Files/(AOMToolWindows|FilesTools|FileCompare|FolderCompare)", "", "tool-compare"),
    (r"Files/(AOMToolWindows|FilesTools|Archive|Zip|AOMArchive)", "", "tool-archives"),
    (r"Files/(AOMToolWindows|FilesTools|MediaConvert)", "", "tool-convert"),
    (r"Files/(AOMToolWindows|FilesTools|PDFCompare)", "", "tool-pdf-empty"),
)


def changed_paths(base):
    def git(*args):
        return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL).rstrip(b"\n")
    if base and not re.fullmatch(r"[0-9a-fA-F]{40}", base):
        raise ValueError("base_sha must be a full 40-character commit SHA")
    try:
        if not base:
            base = git("merge-base", "origin/main", "HEAD").decode("ascii")
            if base == git("rev-parse", "HEAD").decode("ascii"):
                # On main itself a branch diff would be empty. Compare the
                # preceding release, not just the last (often version-only) commit.
                base = git("describe", "--tags", "--match", "aom-v*", "--abbrev=0", "HEAD^").decode()
        # A rename must cover both its old and new owners. NUL preserves
        # whitespace and newlines in paths. No path enters workflow outputs.
        data = git("diff", "--no-renames", "--name-only", "-z", base, "HEAD", "--")
        return [os.fsdecode(path) for path in data.split(b"\0") if path]
    except (subprocess.CalledProcessError, OSError, UnicodeError):
        return None


def affected(paths):
    if paths is None:
        return None
    tabs, extras = set(), set()
    for path in paths:
        if path.startswith(("docs/", "AllOfMacOSTests/")) or path in ("README.md", "CHANGELOG.md"):
            continue
        if path.startswith("AOMMenuBarNative/"):
            tabs.add("13")
            extras.add("menubarpanel")
            continue
        match = re.fullmatch(r"(?:AllOfMacOS|AOMCore)/(?:Services|Views)/(.+)\.swift", path)
        if not match:
            return None
        source = match.group(1)
        matches = [(tab, windows) for pattern, tab, windows in ROUTES if re.match(pattern, source)]
        if not matches:
            return None
        for tab, windows in matches:
            tabs.update(tab.split())
            extras.update(windows.split())
    return [x for x in TABS if x in tabs], [x for x in EXTRAS + LAUNCHER_STATES if x in extras]


def select(raw, allowed, default):
    words = raw.split()
    if not words:
        return list(default)
    if words == ["none"]:
        return []
    if words == ["all"]:
        return list(allowed)
    if not set(words) <= set(allowed):
        raise ValueError("Expected space-separated choices from: " + " ".join(allowed))
    return list(dict.fromkeys(words))


def plan(env, diff=changed_paths):
    scope = env.get("SNAPSHOT_SCOPE", "") or "full"
    if scope not in ("full", "changed", "smoke"):
        raise ValueError("Expected full, changed or smoke")
    smoke = scope == "smoke"
    sizes = env.get("SNAPSHOT_SIZES", "").split() or list(SIZES[:1] if smoke else SIZES)
    if len(sizes) > 8 or any(not re.fullmatch(r"[1-9][0-9]{2,3}x[1-9][0-9]{2,3}", s) for s in sizes):
        raise ValueError("Expected up to eight window frames, e.g. 980x652 1320x860")
    sizes = list(dict.fromkeys(sizes))
    tabs = select(env.get("SNAPSHOT_TABS", ""), TABS, ("1", "13") if smoke else TABS)
    # Keep the full baseline (including explicit 'all') at 76 launches.
    raw_extras = env.get("SNAPSHOT_EXTRAS", "").strip()
    extras = select(raw_extras, EXTRAS if raw_extras == "all" else EXTRAS + LAUNCHER_STATES + SETUP_STATES + MENU_STATES,
                    ("launcher", "menubarpanel") if smoke else EXTRAS)
    if scope == "changed":
        if any(env.get(k, "").strip() for k in ("SNAPSHOT_TABS", "SNAPSHOT_EXTRAS", "SNAPSHOT_SIZES")):
            raise ValueError("changed chooses its own matrix; use smoke or full for manual selections")
        paths = diff(env.get("SNAPSHOT_BASE", "").strip())
        targets = affected(paths)
        if targets is None:
            scope = "full-fallback"
            # A shared edit must not drop additional, known launcher coverage.
            if any(re.match(r"(?:AllOfMacOS|AOMCore)/(?:Services|Views)/(?:" + LAUNCHER_PATH + ")", p)
                   for p in paths or []):
                extras.extend(LAUNCHER_STATES)
        else:
            tabs, extras = targets
    elif not tabs and not extras:
        raise ValueError("Select a tab or an auxiliary window")
    elif not smoke and (tabs != list(TABS) or extras != list(EXTRAS) or sizes != list(SIZES)):
        scope = "manual"
    modes = ["light"] if smoke else ["light", "dark"]
    count = len(modes) * (len(sizes) * len(tabs) + len(extras))
    return {"scope": scope, "tabs": " ".join(tabs) or "none", "extras": " ".join(extras) or "none",
            "sizes": " ".join(sizes), "modes": json.dumps(modes), "count": count}


if __name__ == "__main__":
    try:
        for key, value in plan(os.environ).items():
            print(f"{key}={value}")
    except ValueError as error:
        sys.exit(str(error))
