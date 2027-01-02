#!/usr/bin/env python3
"""Plan the existing AOM previews before allocating an Xcode runner.

Full is the default. Smoke is an explicit, narrow developer check; changed
compares against a supplied commit or the branch point and fails open to
the entire matrix when the change is shared, unknown, or cannot be read.
"""
import html
import json
import math
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import NamedTuple

TABS = tuple(str(n) for n in range(1, 14))
SIZES = ("980x652", "1320x860")
MIN_CONTENT = (980, 600)
MIN_FRAME = (980, 652)
ACCESSIBILITY = {
    "standard": (False, False, False),
    "reduce-transparency": (True, False, False),
    "increase-contrast": (False, True, False),
    "reduce-motion": (False, False, True),
    "combined": (True, True, True),
}
AX_KEYS = ("reduceTransparency", "increaseContrast", "reduceMotion")
RUNNER_NATIVE = "runner-native"
EXTRAS = ("settings", "launcher", "menubarpanel", "island", "automation-inspector",
          "folderrules-inspector", "files-inspector", "tool-archives", "tool-convert",
          "tool-compare", "tool-pdf-empty", "tool-cheat-empty", "tool-twofactor")
SETUP_STATES = ("setup-guide", "system-stats", "menu-settings")
MENU_STATES = ("menu-live", "menu-selection", "menu-customize")
LAUNCHER_STATES = ("launcher-results", "launcher-detail", "launcher-actions")
# 7.53: asked for by name only (it changes the input source while it runs).
LAUNCHER_PROBES = ("launcher-inactive",)
DESIGN_LAUNCHER_STATES = ("launcher-actions-filter", "launcher-actions-hotkey", "launcher-actions-alias")
HUD_PROBE = ("feedback-hud", "feedback-hud-textedit")
# 9.2: everything that comes up over another app, AOM's main window open behind it and closed.
# And AOM started by macOS at login, which shows no window.
OVERLAY_PROBE = ("overlay-raise", "login-start")
# 9.3 (U1): every state of a task, and drops in the two-pane browser, by name.
# 9.3 (U2): the Quick Access card, two pins and the large preview, with the pointer on them.
# 9.3 (U3 to U8): the shared parts on one sheet.
JOB_STATES = ("jobs", "tool-panes", "tool-submission", "tool-returns", "capture-surfaces", "parts", "clip-shelf", "settings-keys", "new-windows", "utilities", "recording-editor", "settings-pages", "settings-lower", "panel-calendar")
LAUNCHER_PATH = r"Launcher/|Palette/|AOMLauncher|QuickCommandPalette"

# Tab IDs are AOMMainTab.allCases, not the user's reordered sidebar. Extras
# name real --aom-preview-* windows, not an approximation by a nearby tab.
ROUTES = (
    (r"Workspace|HomeDashboard", "1", "menubarpanel"),
    (LAUNCHER_PATH, "", "launcher " + " ".join(LAUNCHER_STATES)),
    (r"MenuBar/|MenuBar[A-Z]|AOMMenuBar|AOMStatusMenu|AOMStatusPanel", "13", "menubarpanel"),
    (r"Island/|AOMIsland|HUDPresenter", "", "island"),
    (r"Automation|Workflow/|ModernGestures|TriggerList|GesturePreview|ActionList", "2", "automation-inspector"),
    (r"Tiling/|ModernWindowSnapping|SnapEditors|SnapZone|WindowPinning", "3", ""),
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
    (r"Files/(AOMToolWindows|FilesTools|CompareView|FileCompare|FolderCompare)", "", "tool-compare"),
    (r"Files/(AOMToolWindows|FilesTools|Archive|Zip|AOMArchive)", "", "tool-archives"),
    (r"Files/(AOMToolWindows|FilesTools|MediaConvert)", "", "tool-convert"),
    (r"Files/(AOMToolWindows|FilesTools|CompareView|PDFCompare)", "", "tool-pdf-empty"),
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


# Explicit-only reviews. One entry is one launch per appearance, with no
# size cross-product and no new work in full, changed, "all" or smoke.
# The shell reads this same registry (TSV, never eval), preserving queries
# with spaces. Secondary widths refer to Settings, not Workspace behind it.
class Fixture(NamedTuple):
    args: tuple
    title: str
    frame: tuple
    section: str
    expected: dict
    layout: bool = False

    @property
    def windows(self):
        if self.section == "launcher.favoriteUnavailable":
            return 3  # Workspace, actual Settings and its sheet.
        if self.section in ("launcher.quick", "launcher.favorites.row", "launcher.chips", "launcher.quickKey", "capture.shelf"):
            return 2  # Workspace and the focused launcher panel, or the strip of captures
        return 2 if self.section.startswith(("settings.", "menu.editor.", "workspace.customize", "selection.panel")) else 1


def settings(width, section, expected, *args):
    return Fixture(("--aom-preview-settings", "--aom-preview-settings-width", str(width), *args),
                   "", (width,), "settings." + section, expected)


def scroll_setting(section, expected):
    # Search owns its native 900 pt Settings frame. The settings resize
    # seam accepts only 680, 780, 800, 920 or 1100 pt; do not pass it an unused width.
    return Fixture(("--aom-preview-settings", "--aom-preview-settings-query", "wheel controls",
                    "--aom-preview-scroll-controls"), "Search Results", (900,), "settings.scroll." + section, expected)


def page(tab, title, size, section, expected, *args, layout=False):
    return Fixture(("--aom-preview-tab", str(tab), "--aom-preview-size", size,
                    "--aom-preview-sample-data", *args), title, tuple(map(int, size.split("x"))),
                   section, expected, layout)


def access(ready, expanded=False):
    return dict(checking=False, complete=ready, monitoringPending=not ready, optionalExpanded=expanded)


FIXTURES = {
    "launcher-favorites-manager": Fixture(("--aom-preview-settings", "--aom-preview-settings-width", "800",
                                          "--aom-preview-settings-pane", "general", "--aom-preview-launcher-manager"),
                                         "", (), "launcher.favoriteUnavailable",
                                         dict(reason="Not in launcher list", count=3, keyWindow=True)),
    **{f"settings-shortcuts-{width}": settings(width, "shortcuts",
        dict(launcherRegistered=False, entryRegistered=False), "--aom-preview-settings-pane", "shortcuts")
       for width in (800, 920, 1100)},  # Isolated previews never register system keys.
    "settings-search-launcher": settings(800, "hit.launcherShortcut", dict(selected=True),
                                         "--aom-preview-settings-query", "런처 단축키"),
    "settings-search-quick": settings(920, "hit.quickEntryShortcut", dict(selected=True),
                                      "--aom-preview-settings-query", "빠른 입력"),
    "settings-search-scope-800": settings(800, "scope",
        dict(scope="general", hasAlternatives=True, narrowed=True, inPane=True),
        "--aom-preview-settings-query", "런처", "--aom-preview-settings-scope", "general"),
    # 9.0-g: the Appearance page at the new default width, Contexts at the minimum.
    "settings-appearance": settings(780, "theme", dict(hue=286, contrast=30, thumbnails=2),
        "--aom-preview-settings-pane", "appearance"),
    "settings-contexts": settings(680, "contexts", dict(count=3), "--aom-preview-settings-pane", "contexts"),
    # 9.4 (U12): what differs from its default, and Capture Options' first screen.
    "settings-changed": settings(780, "changed", dict(changed=4, log=3, others=2),
        "--aom-preview-settings-pane", "changed", "--aom-preview-settings-changed"),
    "capture-options": Fixture(("--aom-preview-settings", "--aom-preview-settings-pane", "capture",
                                "--aom-preview-settings-sheet", "captureDetail"),
                               "", (), "capture.options", dict(setups=3, folded=11)),
    "settings-access-partial": settings(800, "access", access(False),
        "--aom-preview-settings-pane", "permissions", "--aom-preview-access-partial"),
    "settings-access-ready": settings(1100, "access", access(True, True),
        "--aom-preview-settings-pane", "permissions", "--aom-preview-access-ready", "--aom-preview-access-expanded"),
    "welcome-access": page(1, "Today", SIZES[0], "welcome", dict(page=1, **access(False, True)),
        "--aom-preview-welcome-access", "--aom-preview-access-partial", "--aom-preview-access-expanded"),
    "welcome-ready": page(1, "Today", SIZES[0], "welcome", dict(page=2, **access(False)),
        "--aom-preview-welcome-ready", "--aom-preview-access-partial"),
    "welcome-complete": page(1, "Today", SIZES[0], "welcome", dict(page=2, **access(True)),
        "--aom-preview-welcome-ready", "--aom-preview-access-ready"),
    "clipboard-plain-apps": Fixture(("--aom-preview-settings", "--aom-preview-settings-pane", "clipboard",
                                     "--aom-preview-settings-sheet", "clipboardDetail", "--aom-preview-clipboard-plain-apps"),
                                    "", (), "clipboard.plainApps",
                                    dict(bundleIDs=["com.apple.terminal", "com.microsoft.vscode"], directPaste=True)),
    "scroll-app-exceptions": scroll_setting("smoothing", dict(enabled=True, exceptions=["com.example.DAW"])),
    "scroll-horizontal": scroll_setting("horizontal",
                                        dict(mode=0, optionTitles=["Same as vertical", "Don't reverse", "Always reverse"])),
    "audio-alert-unavailable": page(6, "Audio", SIZES[0], "audio.alerts",
        dict(unavailable=True, muteAvailable=False, applying=False), "--aom-preview-alert-unavailable"),
    # Wait for Workspace activation before opening, just like launcher-results.
    "launcher-quick-copy": Fixture(("--aom-preview-launcher", "--aom-preview-launcher-global",
                                    "--aom-preview-palette-query", "2+2"),
        "All of MacOS Launcher", (760,), "launcher.quick", dict(kind="copy", key="⌘↩")),
    "launcher-favorites": Fixture(("--aom-preview-launcher", "--aom-preview-launcher-global",
                                    "--aom-preview-launcher-favorites"),
        "All of MacOS Launcher", (760,), "launcher.favorites.row",
        dict(id="window.screen.layouts", index=0, favorited=True, searching=False)),
    "launcher-favorites-typed": Fixture(("--aom-preview-launcher", "--aom-preview-launcher-global",
                                          "--aom-preview-launcher-favorites", "--aom-preview-palette-query", "window"),
        "All of MacOS Launcher", (760,), "launcher.favorites.row",
        dict(id="window.screen.layouts", favorited=False, searching=True)),
    # 9.2.1: ⇧⌘6 over whatever is open, two captures chosen.
    "capture-shelf": Fixture(("--aom-preview-capture-shelf", "--aom-preview-sample-data"),
        "Capture History", (), "capture.shelf", dict(count=12, chosen=2, filter="All")),
    # 9.0-f: the scope chips (Tools chosen by ⌘1) and a Quick Key two rows share.
    "launcher-chips": Fixture(("--aom-preview-launcher", "--aom-preview-launcher-global",
                               "--aom-preview-launcher-scope", "Tools", "--aom-preview-palette-query", "window"),
        "All of MacOS Launcher", (760,), "launcher.chips", dict(scope="Tools", count=7)),
    "launcher-quick-keys": Fixture(("--aom-preview-launcher", "--aom-preview-launcher-global",
                                    "--aom-preview-quick-keys", "--aom-preview-palette-query", "cap"),
        "All of MacOS Launcher", (760,), "launcher.quickKey", dict(key="cap", shared=2)),
    "launcher-toggle-hidden": page(1, "Today", SIZES[0], "Launcher Toggle",
        dict(initiallyHidden=True, coldKeptMainHidden=True, rapidReopenKeptMainHidden=True, closedWithMainHidden=True,
             transientReopenBlocked=True, warmReopenKeptMainHidden=True, settledWithMainHidden=True,
             deliberateReopenOpenedMain=True, explicitOpenOutlastedTransition=True),
        "--aom-preview-launcher-toggle-hidden", layout=True),
    "audio-outputs": page(6, "Audio", SIZES[0], "audio.outputs",
        dict(count=2, sampleSpeakers=True, headphones=True)),
    # 9.4 (U15): a line for each app that plays, to the output it goes to.
    "audio-lines": page(6, "Audio", SIZES[0], "audio.lines",
        dict(lines=5, quiet=0, outputs=3, used=3), "--aom-preview-mix-on"),
    # 9.4: the Mac with its score worked out, and its fans' curve.
    "mac-score": page(7, "System Tools", SIZES[1], "tools.health",
        dict(score=96, findings=1, parts=7, care=0, showsScore=True), "--aom-preview-mac-score"),
    "mac-heat": page(7, "System Tools", SIZES[1], "tools.fanCurve",
        dict(points=5, canChange=True, floor=1200), "--aom-preview-mac-heat"),
    "audio-mixing-off": page(6, "Audio", SIZES[0], "Audio Mixing",
        dict(enabled=False, savedPreview=True, master="Native", masterAdjustable=True, rows=5,
             liveMeters=0, appliedRows=0), layout=True),
    "audio-mixing-on": page(6, "Audio", SIZES[0], "Audio Mixing",
        dict(enabled=True, savedPreview=False, master="Applied", masterAdjustable=True, rows=5,
             liveMeters=2, appliedRows=3), "--aom-preview-mix-on", layout=True),
    "automation-filtered": page(2, "Automation", SIZES[0], "automation.filters",
        dict(scope=False, input=True, results=1, selected=False, preview=True), "--aom-preview-automation-filter"),
    "automation-no-match": page(2, "Automation", SIZES[0], "automation.recovery",
        dict(input=True, search=True, results=0, selected=False, preview=False),
        "--aom-preview-automation-filter", "--aom-preview-automation-no-match"),
    "folderrules-mixed": page(9, "Folder Rules", SIZES[0], "folderRules.scope",
        dict(scope="All", total=11, ready=8, other=3, picked=0, pageSize=8),
        "--aom-preview-rules-mixed"),
    # 9.0-h (spec §7): this week's poster and the hour-by-day heatmap.
    "recap-poster": page(8, "Recap", SIZES[0], "recap.poster", dict(figures=3, days=7),
        "--aom-preview-insights-sample"),
    "recap-heat": page(8, "Recap", SIZES[0], "recap.heat", dict(rows=7, columns=24, chosen=False, asTable=False, legend=4),
        "--aom-preview-insights-sample", "-AOMInsightsShowsHours", "YES"),
    "recap-table": page(8, "Recap", SIZES[1], "recap.heat", dict(rows=7, columns=24, chosen=False, asTable=True),
        "--aom-preview-insights-sample", "-AOMInsightsShowsHours", "YES", "-AOMInsightsHoursAsTable", "YES"),
    "activity-peak": page(8, "Recap", SIZES[0], "activity.scope",
        dict(focused=True, runsOnly=False, hasDetections=True, hasRuns=True, events=50),
        "--aom-preview-insights-sample", "--aom-preview-activity-peak",
        "--aom-preview-scroll-to", "recap.log"),
    "audio-channels": page(6, "Audio", SIZES[0], "Audio Mixing",
        dict(enabled=True, savedPreview=False, master="Applied", masterAdjustable=True, rows=5,
             liveMeters=2, appliedRows=3, channelStrips=5),
        "--aom-preview-audio-channels", "--aom-preview-mix-on", layout=True),
    "focus-low-memory": page(12, "Focus", SIZES[0], "focus.idleControls",
        dict(quitTimer=False, lowMemory=True, ruleEnabled=True), "--aom-preview-focus-low-memory",
        "--aom-preview-scroll-to", "focus.idle"),
    "tiling-draft": page(3, "Window Tiling", SIZES[0], "tiling.destination",
        dict(draft=True, savedCount=0, selectedSource=True, sameScreen=True, fullArea=True),
        "--aom-preview-zone-draft"),
    # The zone editor's sheet, on three columns that share two borders.
    "tiling-zones": Fixture(("--aom-preview-tab", "3", "--aom-preview-size", SIZES[1], "--aom-preview-sample-data",
        "--aom-preview-zones"), "", (), "tiling.zones", dict(shown=3, borders=2)),
    "text-sample-json": page(10, "Text Actions", SIZES[0], "textActions.sample",
        dict(state="off", item="formatJSON", enabled=False, localOnly=True, sample="json"),
        "--aom-preview-text-actions-item", "formatJSON", "--aom-preview-text-actions-names"),
    "text-sample-korean": page(10, "Text Actions", SIZES[0], "textActions.sample",
        dict(state="on", item="translate", enabled=True, localOnly=True, sample="korean"),
        "--aom-preview-text-actions-item", "translate", "--aom-preview-text-actions-on"),
    "text-sample-read-only": page(10, "Text Actions", SIZES[0], "textActions.sample",
        dict(state="off", item="formatJSON", enabled=False, localOnly=True, sample="json", readOnly=True),
        "--aom-preview-text-actions-item", "formatJSON", "--aom-preview-text-read-only"),
    "workspace-tools": page(1, "All Tools", SIZES[0], "workspace.tools",
        dict(count=12, utilities=18, filtered=False, scope="All Tools"), "--aom-preview-workspace-tools", "--aom-preview-sidebar-shown"),
    "workspace-paused": page(1, "Today", SIZES[0], "workspace.status",
        dict(state="paused", overview=True), "--aom-preview-workspace-paused"),
    # The receipt belongs to the sheet. Its parent, not the sheet, was asked for 1320×860.
    "workspace-customize": Fixture(("--aom-preview-tab", "1", "--aom-preview-size", SIZES[1],
        "--aom-preview-sample-data", "--aom-preview-workspace-customize"), "", (),
        "workspace.customize", dict(cards=9, recent=False)),
    # Record says what it is missing beside its button.
    "capture-step": page(4, "Capture", SIZES[1], "capture.tiles", dict(count=6, step="Microphone is off"),
        "--aom-preview-recording-step"),
    # Today's two lists in both widths, and with every card turned on. How many rows are
    # still ahead depends on the hour the picture is taken, so the wide one counts them all.
    "today-lists": page(1, "Today", SIZES[1], "today.board", dict(live=False, rows=6)),
    "today-narrow": page(1, "Today", SIZES[0], "today.board", dict(live=False, shown=4)),
    "today-cards": page(1, "Today", SIZES[1], "today.sky", dict(weather=True), "--aom-preview-today-cards",
        "--aom-preview-scroll-bottom"),
    "menu-context-draft": Fixture(("--aom-preview-menu-editor", "--aom-preview-menu-context-draft"),
        "Edit AOM Menu", (), "menu.editor.context.selection",
        dict(selected="clip.stack", inGroup=True, canMoveUp=False, canMoveDown=True, draftOnly=True)),
    "menu-editor-draft": Fixture(("--aom-preview-menu-editor",), "Edit AOM Menu", (),
        "menu.editor.panel.controls", dict(selected="clip.stack", included=True, inclusionEnabled=True,
             moveEarlierEnabled=True, moveLaterEnabled=True, draftOnly=True,
             draftOrder=["aom.launcher", "clip.stack", "focus.awake"])),
    # Normal tab previews collapse the sidebar at minimum size. Keep an
    # explicit opt-in pair for checking selected and idle symbols in contrast.
    # 9.0-d: the check measures the sidebar's last row, System Tools.
    **{f"sidebar-{name}{suffix}": page(tab, title, SIZES[0], "sidebar.layout",
        dict(narrow=True, shown=True), "--aom-preview-sidebar-shown", *flags)
       for name, tab, title in (("workspace", 1, "Today"), ("last", 7, "System Tools"))
       for suffix, flags in (("", ()), ("-contrast", ("--aom-preview-accessibility", "increase-contrast")))},
    "clipboard-pinboard-search": page(5, "Clipboard", SIZES[0], "clipboard.pinboard.scope",
        dict(narrowed=True, matches=1), "--aom-preview-sidebar-shown", "--aom-preview-clipboard-pinboard-search"),
    "capture-studio-list": page(4, "Capture", SIZES[0], "capture.studio.return",
        dict(destination="List", selected=True, frames=12), "--aom-preview-sidebar-shown",
        "--aom-preview-capture-selection", "--aom-preview-capture-list", "--aom-preview-capture-studio-list"),
    "clipboard-ages": page(5, "Clipboard", SIZES[0], "clipboard.ages", dict(pinned=2, today=2, archive=2),
        "--aom-preview-clipboard-age-sections"),
    "audio-effects-saved": page(6, "Audio", SIZES[0], "Audio Mixing",
        dict(enabled=False, compactRows=True, effectsDetail="Saved"),
        "--aom-preview-compact-audio", "--aom-preview-audio-effects", layout=True),
    "audio-effects-applied": page(6, "Audio", SIZES[0], "Audio Mixing",
        dict(enabled=True, compactRows=True, effectsDetail="Applied"),
        "--aom-preview-compact-audio", "--aom-preview-audio-effects", "--aom-preview-mix-on", layout=True),
    "display-draft": page(7, "System Tools", SIZES[1], "display.draft",
        dict(sample=True, count=2, selected=1, hasDraft=True), "--aom-preview-displays"),
    "capture-list": page(4, "Capture", SIZES[0], "capture.list",
        dict(listView=True, selected=True, kept=True, unsaved=True),
        "--aom-preview-sidebar-shown", "--aom-preview-capture-selection", "--aom-preview-capture-list"),
    "capture-selection": page(4, "Capture", SIZES[0], "Capture", dict(singleUnsavedSelection=True),
        "--aom-preview-capture-selection", layout=True),
    "selection-actions": Fixture(("--aom-preview-tab", "5", "--aom-preview-size", SIZES[0],
        "--aom-preview-sample-data", "--aom-preview-clipboard-selection", "--aom-preview-actions"),
        "", (), "selection.panel", dict(copy=True, deleteIsDestructive=True, unique=True)),
    "clipboard-facets": page(5, "Clipboard", SIZES[0], "clipboard.facets",
        dict(typeActive=True, appActive=True, dateActive=False, selected=True, matches=5),
        "--aom-preview-sidebar-shown", "--aom-preview-clipboard-selection", "--aom-preview-clipboard-facets"),
    "clipboard-selection": page(5, "Clipboard", SIZES[0], "Clipboard", dict(selectedActionBar=True),
        "--aom-preview-clipboard-selection", layout=True),
    "files-recent": page(11, "Files", SIZES[0], "files.recent",
        dict(selected=True, sourceInHeader=True, hasSize=True, isFolder=False), "--aom-preview-files-recent"),
    "files-missing": page(11, "Files", SIZES[1], "Files", dict(missingInspector=True),
        "--aom-preview-files-missing", layout=True),
    "tiling-profile": page(3, "Window Tiling", SIZES[1], "Window Tiling",
        dict(profileMatched=True, displayCount=2, zoneCount=2, status="Not listening", sideBySide=True),
        "--aom-preview-tiling-profile", layout=True),
}
NAMED_EXTRAS = EXTRAS + LAUNCHER_STATES + LAUNCHER_PROBES + SETUP_STATES + MENU_STATES + tuple(FIXTURES) + DESIGN_LAUNCHER_STATES + HUD_PROBE + OVERLAY_PROBE + JOB_STATES
DESIGN_EXTRAS = ("sidebar-workspace", "sidebar-last", "clipboard-ages", "audio-effects-saved",
                 "audio-effects-applied", "launcher-actions", "menu-editor-draft") + DESIGN_LAUNCHER_STATES


def fixture_rows(raw):
    if raw.strip() == "all":
        return
    for key in select(raw, NAMED_EXTRAS, ()):
        if key in FIXTURES:
            item = FIXTURES[key]
            yield (key, str(item.windows), *item.args, "--aom-preview-journey", "--aom-preview-activate")


def check_fixture(folder, key, mode):
    item = FIXTURES[key]
    if mode not in ("light", "dark"):
        raise ValueError("Unexpected appearance")
    prefix = f"{key}-{mode}"
    reports = []
    for path in folder.glob(prefix + "-w*.json"):
        info = json.loads(path.read_text())
        if item.title and info.get("title") != item.title:
            continue
        facts = info.get("layout" if item.layout else "sections", {}).get(item.section)
        if facts is None:
            continue
        if not path.with_suffix(".png").is_file():
            raise ValueError(f"{prefix}: missing PNG for {item.section}")
        reports.append((info, facts))
    if len(reports) != 1:
        raise ValueError(f"{prefix}: expected a single visible {item.section}, found {len(reports)}")
    info, facts = reports[0]
    frame = info["frame"]
    if any(abs(frame[i] - pt) > 0.5 for i, pt in enumerate(item.frame)):
        raise ValueError(f"{prefix}: frame {frame}, expected {item.frame}")
    if any(abs(info["png"][i] - frame[i] * info["backingScaleFactor"]) > 1 for i in range(2)):
        raise ValueError(f"{prefix}: PNG does not match the window frame")
    if not item.layout:
        if (facts.get("appearance") != mode or min(facts["visible"]) <= 0 or
                facts["visible"][0] + 1 < facts["size"][0]):
            raise ValueError(f"{prefix}: wrong appearance, empty or horizontally clipped section: {facts}")
        if item.section.startswith("settings.") and "settings.window" not in info["sections"]:
            raise ValueError(f"{prefix}: not the actual Settings window")
    if key == "launcher-favorites-manager":
        if not full_marker(facts) or info.get("sheetParent", {}).get("frame", [])[:1] != [800]:
            raise ValueError(f"{prefix}: clipped favorite or not attached to the compact Settings window")
    if key in ("workspace-customize", "workspace-tools", "settings-search-scope-800",
               "clipboard-facets", "launcher-quick-copy", "launcher-favorites", "launcher-favorites-typed",
               "activity-peak", "recap-poster", "menu-context-draft", "focus-low-memory",
               "capture-list", "selection-actions", "files-recent", "automation-filtered",
               "tiling-draft", "tiling-zones", "text-sample-json", "text-sample-korean") and not full_marker(facts):
        raise ValueError(f"{prefix}: clipped primary control: {facts}")
    if key in ("launcher-quick-copy", "launcher-favorites", "launcher-favorites-typed", "launcher-chips",
               "launcher-quick-keys"):
        keyboard = info.get("launcherKeyboard", {})
        if not all(keyboard.get(k) is True for k in ("key", "visible", "editor")):
            raise ValueError(f"{prefix}: launcher did not receive query focus")
    if key in ("launcher-favorites", "launcher-favorites-typed"):
        sections = info["sections"]
        favorite = sections.get("launcher.favorites.heading")
        suggestion = sections.get("launcher.suggestions.heading")
        if key == "launcher-favorites":
            if (not favorite or not suggestion or not full_marker(favorite) or not full_marker(suggestion)
                    or favorite.get("appearance") != mode or suggestion.get("appearance") != mode
                    or favorite.get("title") != "Favorites" or favorite.get("index") != 0
                    or suggestion.get("title") != "Suggestions" or suggestion.get("index") != 1):
                raise ValueError(f"{prefix}: pinned result must lead the visible Suggestions section")
        elif favorite is not None or suggestion is not None:
            raise ValueError(f"{prefix}: typed search still shows a Favorites or Suggestions header")
    # The status is the whole page's; the way back is a row in Waiting for You.
    if key == "workspace-paused" and not full_marker(info.get("sections", {}).get("today.waiting", {})):
        raise ValueError(f"{prefix}: Resume AOM is missing or clipped")
    if key == "workspace-tools":
        grid = info.get("sections", {}).get("workspace.tools", {})
        if (grid.get("filtered") is not False or grid.get("count") != 12 or grid.get("utilities") != 18
                or grid.get("scope") != "All Tools" or grid.get("appearance") != mode or not full_marker(grid)):
            raise ValueError(f"{prefix}: incomplete directory inventory or clipped scope/summary control")
    if key == "audio-channels":
        strip = info.get("sections", {}).get("audio.lastChannel", {})
        if (strip.get("isLast") is not True or strip.get("total") != 5 or strip.get("appearance") != mode
                or not full_marker(strip)):
            raise ValueError(f"{prefix}: final channel is missing, clipped or in the wrong state")
    if key == "workspace-customize":
        if info.get("sheetParent") != {"title": "Today", "frame": [1320, 860]}:
            raise ValueError(f"{prefix}: expected the actual Today customization sheet at wide size")
    if item.section == "sidebar.layout":
        if "sidebar.navigation" not in info.get("sections", {}):
            raise ValueError(f"{prefix}: fixed Today/All Tools destinations not captured")
        check_sidebar(info, selected=item.title == "System Tools", mode=mode, shown=True)
        if key.endswith("-contrast"):
            check_accessibility(info, "increase-contrast", mode)
    if key in ("menu-editor-draft", "menu-context-draft") and info.get("contentLayoutRect") != [960, 600]:
        raise ValueError(f"{prefix}: wrong menu editor content size")
    if key == "menu-editor-draft":
        if not full_marker(facts):
            raise ValueError(f"{prefix}: the selected draft controls are clipped: {facts}")
        drag = info["sections"].get("menu.editor.panel.drag.clip.stack", {})
        if drag.get("command") != "clip.stack" or drag.get("appearance") != mode or not full_marker(drag):
            raise ValueError(f"{prefix}: the selected draft drag handle is not fully visible: {drag}")
        timed = info.get("layout", {}).get("Menu Bar Timed Keep Awake", {})
        if (timed.get("fixture") is not True or timed.get("title", "").strip() != "Awake 18m" or
                timed.get("accessibilityLabel") != "All of MacOS, Everyday context, Keep Awake, 18 minutes remaining"):
            raise ValueError(f"{prefix}: timed menu item receipt missing")
    if key in ("clipboard-pinboard-search", "capture-studio-list") and not full_marker(facts):
        raise ValueError(f"{prefix}: clipped library control: {facts}")
    if key in ("automation-no-match", "folderrules-mixed", "text-sample-read-only") and not full_marker(facts):
        raise ValueError(f"{prefix}: clipped recovery, scope or sample feedback: {facts}")
    if key == "text-sample-read-only":
        last_row = info["sections"].get("textActions.clickHints", {})
        if last_row.get("appearance") != mode or not full_marker(last_row):
            raise ValueError(f"{prefix}: clipped or missing Click Hints shortcut: {last_row}")
    for field, value in item.expected.items():
        actual = facts.get(field)
        if type(actual) is not type(value) or actual != value:
            raise ValueError(f"{prefix}: expected {field}={value}, found {actual}")
    print(f"{prefix}: {item.section} visible at {frame}, state verified")


def full_marker(facts):
    visible, size = facts.get("visible", []), facts.get("size", [])
    return (isinstance(visible, list) and isinstance(size, list) and len(visible) == len(size) == 2
            and all(type(n) in (int, float) and math.isfinite(n) and n > 0 for n in visible + size)
            and all(abs(shown - extent) <= 1 for shown, extent in zip(visible, size)))


def exact_minimum(info):
    frame = info.get("frame")
    scale = info.get("backingScaleFactor")
    if (info.get("reached") is not True or frame != list(MIN_FRAME) or info.get("requested") != list(MIN_FRAME)
            or info.get("contentLayoutRect") != list(MIN_CONTENT) or not isinstance(scale, (int, float)) or scale <= 0
            or any(abs(pixel - pt * scale) > 1 for pixel, pt in zip(info.get("png", []), frame))
            or len(info.get("png", [])) != 2):
        raise ValueError("not captured at the exact minimum window and content sizes")


def check_sidebar(info, selected, mode, shown):
    exact_minimum(info)
    sections = info.get("sections", {})
    layout = sections.get("sidebar.layout", {})
    row, footer = sections.get("sidebar.last", {}), sections.get("sidebar.footer", {})
    navigation = sections.get("sidebar.navigation", {})
    if layout.get("appearance") != mode or layout.get("narrow") is not True or layout.get("shown") is not shown:
        raise ValueError(f"expected the minimum-size sidebar {'open' if shown else 'collapsed'}: {layout}")
    if not shown:
        if row or footer or navigation:
            raise ValueError("the collapsed sidebar still has visible content")
        return
    if navigation:
        # The desktop sidebar is a scrollable native list; the fixed
        # workspace navigation and Settings footer must remain completely
        # visible. A *selected* last native row must still be fully hittable.
        # For a baseline revision without these markers, retain its older
        # all-rows-visible check below.
        if (navigation.get("appearance") != mode or not full_marker(navigation)
                or navigation.get("destinations") != ["Today", "All Tools"]
                or navigation.get("pageCount") != 12
                or navigation.get("homeSelected") is not (not selected)
                or footer.get("appearance") != mode or not full_marker(footer)):
            raise ValueError(f"fixed navigation or Settings footer clipped/incorrect: {navigation}, {footer}")
        if not selected:
            if row.get("selected") is True or row.get("nativeSelected") is True:
                raise ValueError("wrong native sidebar selection")
            return
    if (row.get("appearance") != mode or footer.get("appearance") != mode
            or row.get("last") is not True or row.get("hittable") is not True
            or row.get("selected") is not selected or row.get("nativeSelected") is not selected
            or row.get("rowHeight", 0) <= 0 or row.get("visibleHeight", 0) + 0.5 < row["rowHeight"]
            or row.get("bottom", 0) - footer.get("top", MIN_FRAME[1]) < 8):
        raise ValueError(f"last sidebar row clipped, blocked or not selected as expected: {row}, {footer}")
    print(f"{mode}: last row {row['rowHeight']} pt hittable, selected={selected}, "
          f"clearance {row['bottom'] - footer['top']} pt")


def main_capture(folder, prefix):
    reports = []
    for path in folder.glob(prefix + "-w*.json"):
        info = json.loads(path.read_text())
        if info.get("requested") is not None:
            image = path.with_suffix(".png")
            if not image.is_file() or image.stat().st_size == 0:
                raise ValueError(f"{prefix}: missing PNG")
            reports.append((info, image.name))
    if len(reports) != 1:
        raise ValueError(f"{prefix}: expected one main frame, got {len(reports)}")
    return reports[0]


def check_accessibility(info, case, mode):
    report = info.get("accessibility", {})
    source, system = report.get("source"), report.get("system", {})
    section = info.get("sections", {}).get("accessibility", {})
    if (report.get("requested") != case or source not in ("system", "app-fixture")
            or any(type(system.get(key)) is not bool for key in AX_KEYS) or section.get("appearance") != mode):
        raise ValueError(f"missing accessibility evidence: {report}, {section}")
    effective = {key: section.get(key) for key in AX_KEYS}
    if case == RUNNER_NATIVE:
        if source != "system" or any(effective[key] is not system[key] for key in AX_KEYS):
            raise ValueError(f"native comparison requires real runner flags, not a fixture: {report}, {section}")
        return source, system, effective
    requested = dict(zip(AX_KEYS, ACCESSIBILITY[case]))
    native_expected = (dict(requested, reduceTransparency=True)
                       if requested["increaseContrast"] and system["reduceTransparency"] else requested)
    native_matches = system == native_expected
    expected = native_expected if source == "system" else requested
    if (any(effective.get(key) is not value for key, value in expected.items())
            or native_matches != (source == "system")):
        raise ValueError(f"requested {requested}, received {effective}; {source} system={system}")
    return source, system, effective


def check_design(folder, case):
    if case not in ACCESSIBILITY:
        raise ValueError("Unknown accessibility case")
    count = {"system": 0, "app-fixture": 0}
    for mode in ("light", "dark"):
        for tab in TABS:
            tag = f"tab{int(tab):02d}-{SIZES[0]}-{mode}"
            info, image = main_capture(folder, tag)
            exact_minimum(info)
            source, system, effective = check_accessibility(info, case, mode)
            if tab in ("1", "8"):
                check_sidebar(info, selected=tab == "8", mode=mode, shown=False)
            count[source] += 1
            print(f"{image}: {source}, OS={system}, AOM={effective}")
    print(f"{case}: {count['system']} native, {count['app-fixture']} AOM fixtures")
    return count


def comparison_case(standard_folder):
    """If even one standard frame was simulated, compare fresh native frames."""
    native = True
    for mode in ("light", "dark"):
        for tab in TABS:
            info, _ = main_capture(standard_folder, f"tab{int(tab):02d}-{SIZES[0]}-{mode}")
            exact_minimum(info)
            source, _, _ = check_accessibility(info, "standard", mode)
            native = native and source == "system"
    return "standard" if native else RUNNER_NATIVE


def compare_design(folder, baseline, candidate):
    if not all(re.fullmatch(r"[0-9a-fA-F]{40}", sha) for sha in (baseline, candidate)):
        raise ValueError("Comparison requires exact commit SHAs")
    case = comparison_case(folder / "standard")
    pairs, observed, baseline_receipts = [], None, 0
    for mode in ("light", "dark"):
        for tab in TABS:
            tag = f"tab{int(tab):02d}-{SIZES[0]}-{mode}"
            old, old_image = main_capture(folder / "baseline", tag)
            new, new_image = main_capture(folder / case, tag)
            exact_minimum(old)
            exact_minimum(new)
            if any(old.get(key) != new.get(key) for key in ("title", "frame", "png", "backingScaleFactor")):
                raise ValueError(f"{tag}: incomparable baseline/candidate")
            source, system, _ = check_accessibility(new, case, mode)
            if source != "system" or (observed is not None and observed != system):
                raise ValueError(f"{tag}: the runner's native flags changed during the comparison")
            observed = system
            if (old_receipt := old.get("accessibility")) is not None:
                if old_receipt.get("source") != "system" or old_receipt.get("system") != system:
                    raise ValueError(f"{tag}: baseline/candidate native accessibility flags differ")
                baseline_receipts += 1
            pairs.append(dict(page=new["title"], tab=int(tab), appearance=mode, frame=new["frame"], png=new["png"],
                              baseline="baseline/" + old_image, candidate=f"{case}/" + new_image))
    comparison = dict(baseline=baseline, candidate=candidate, comparisonCase=case, candidateOS=observed,
                      baselineOSReceipts=baseline_receipts, pairs=pairs)
    (folder / "comparison.json").write_text(json.dumps(comparison, indent=2) + "\n")
    pictures = []
    for pair in pairs:
        heading = f"{pair['page']} · {pair['appearance'].title()}"
        sides = "".join(f'<a href="{html.escape(pair[key])}"><figure>'
                        f'<img loading="lazy" src="{html.escape(pair[key])}" alt="{html.escape(heading)} {label}">'
                        f'<figcaption>{label}</figcaption></figure></a>'
                        for key, label in (("baseline", "Before"), ("candidate", "After")))
        pictures.append(f"<section><h2>{html.escape(heading)}</h2><div>{sides}</div></section>")
    (folder / "comparison.html").write_text(
        '<!doctype html><html lang="en"><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        "<title>AOM minimum window comparison</title>"
        "<style>body{font:1rem system-ui;margin:1.5rem;color-scheme:light dark}section{margin:2rem 0}"
        "section>div{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(25rem,100%),1fr));gap:1rem}"
        "img{width:100%;height:auto}figure{margin:0}</style>"
        "<h1>AOM minimum window comparison</h1>"
        f"<p>980 × 652 pt · <code>{baseline[:12]}</code> → <code>{candidate[:12]}</code></p>"
        f"<p>Same runner, native settings ({html.escape(case)}): {html.escape(str(observed))}."
        f" Baseline OS receipts: {baseline_receipts}/{len(pairs)}.</p>"
        + "".join(pictures), encoding="utf-8")
    print(f"{baseline} → {candidate}: {len(pairs)} matched before/after screenshots, native OS={observed}")
HUD_PANEL_TRUE = ("panel", "visible", "notKey", "notMain", "nonactivating", "borderless",
                  "ignoresMouse", "allSpaces", "fullScreenAuxiliary", "sharingNone", "noShadow")
HUD_FOCUS_TRUE = ("mainWasKey", "mainStillKey", "appWasActive", "appStillActive", "keptFirstResponder")


def check_hud(folder, mode):
    if mode not in ("light", "dark"):
        raise ValueError("Unexpected appearance")
    prefix = "feedback-hud-" + mode
    reports = []
    for path in sorted(folder.glob(prefix + "-w*.json")):
        image = path.with_suffix(".png")
        if not image.is_file() or image.stat().st_size == 0:
            raise ValueError(f"{prefix}: missing PNG for {path.name}")
        report = json.loads(path.read_text())
        frame, png, scale = report.get("frame", []), report.get("png", []), report.get("backingScaleFactor", 0)
        if (len(frame) != 2 or len(png) != 2 or type(scale) not in (int, float) or scale <= 0
                or min(frame) <= 0 or any(abs(pt * scale - px) > 1 for pt, px in zip(frame, png))):
            raise ValueError(f"{prefix}: wrong window geometry or PNG: {frame}, {png}, {scale}")
        reports.append(report)

    mains = [r for r in reports if "requested" in r and "hudFocus" in r]
    panels = [r for r in reports if r.get("hudPanel", {}).get("identifier") == "aom.transient.hud"]
    if len(reports) != 2 or len(mains) != 1 or len(panels) != 1:
        raise ValueError(f"{prefix}: expected only the main window and one feedback panel")
    main, hud = mains[0], panels[0]
    if (main.get("title") != "Window Tiling" or main["frame"] != [980, 652]
            or main.get("contentLayoutRect") != [980, 600] or main["requested"] != [980, 652]
            or main.get("reached") is not True):
        raise ValueError(f"{prefix}: did not capture the actual minimum main window: {main['frame']}")
    focus = main["hudFocus"]
    if (any(focus.get(key) is not True for key in HUD_FOCUS_TRUE)
            or focus.get("otherWindowsBecameKey") != 0 or focus.get("mainResignations") != 0):
        raise ValueError(f"{prefix}: the HUD or another window took focus: {focus}")

    panel = hud["hudPanel"]
    if (hud.get("title") != "AOM Feedback" or panel.get("appearance") != mode
            or not 100 <= hud["frame"][0] <= 360 or not 24 <= hud["frame"][1] <= 84
            or any(panel.get(key) is not True for key in HUD_PANEL_TRUE)
            or panel.get("visibleCount") != 1 or panel.get("ownedCount") != 1):
        raise ValueError(f"{prefix}: not one real compact passive panel with the expected appearance: {panel}")
    replay = hud.get("layout", {}).get("HUD Feedback", {})
    number = panel.get("windowNumber", 0)
    if (type(number) is not int or number <= 0 or replay.get("simulated") is not True
            or replay.get("volumeTicks") != 10 or replay.get("windowIDs") != [number] * 10
            or replay.get("frameStable") is not True or replay.get("snapAttempts") != 20
            or replay.get("snapPresentations") != 0):
        raise ValueError(f"{prefix}: volume/snap replay did not match the live HUD window: {replay}")

    print(f"{prefix}: {hud['frame'][0]:g}×{hud['frame'][1]:g} pt, "
          "10 simulated volume ticks → one native window, 20 simulated snaps → no HUD, "
          "main stayed key; no capture stream or external app was tested")


def check_hud_textedit(folder, mode):
    if mode not in ("light", "dark"):
        raise ValueError("Unexpected appearance")
    for path in folder.glob(f"feedback-hud-textedit-{mode}-w*.json"):
        info = json.loads(path.read_text())
        if info.get("requested") != [980, 652] or info.get("frame") != [980, 652]:
            continue
        facts = info.get("layout", {}).get("HUD TextEdit", {})
        if (not path.with_suffix(".png").is_file() or any(facts.get(key) is not True for key in
                ("frontmost", "hudVisible", "noHUDKey")) or facts.get("sampledSeconds", 0) < 1.2):
            raise ValueError(f"TextEdit frontmost state was not maintained: {facts}")
        print(f"TextEdit stayed frontmost for {facts['sampledSeconds']:.2f}s; actual HUD was visible and did not take key.")
        return
    raise ValueError("Missing the TextEdit focus fixture's main-window receipt")


def plan(env, diff=changed_paths):
    scope = env.get("SNAPSHOT_SCOPE", "") or "full"
    if scope not in ("full", "changed", "smoke"):
        raise ValueError("Expected full, changed or smoke")
    accessibility = env.get("SNAPSHOT_ACCESSIBILITY", "").strip() or "none"
    compare = env.get("SNAPSHOT_COMPARE", "").strip().lower()
    if accessibility not in ("none", "contrast", "individual", "combined"):
        raise ValueError("Accessibility must be none, contrast, individual or combined")
    if compare and not re.fullmatch(r"[0-9a-fA-F]{40}", compare):
        raise ValueError("compare_sha must be a full 40-character commit SHA")
    if compare and env.get("SNAPSHOT_TABS", "").strip():
        # 9.1: one step of a redesign: the pages and windows it changed, before
        # and after, under every setting asked for (ui-snapshot-step.sh).
        if scope != "full" or env.get("SNAPSHOT_BASE", "").strip():
            raise ValueError("A step compares two exact revisions; it takes no scope or base")
        tabs = select(env["SNAPSHOT_TABS"], TABS, ())
        extras = select(env.get("SNAPSHOT_EXTRAS", "").strip() or "none", NAMED_EXTRAS, ())
        sizes = env.get("SNAPSHOT_SIZES", "").split() or [SIZES[0]]
        if any(size not in SIZES for size in sizes) or not (tabs or extras):
            raise ValueError("A step needs a tab or a window, at " + " or ".join(SIZES))
        cases = list(ACCESSIBILITY)[: {"none": 1, "contrast": 3, "individual": 4, "combined": 5}[accessibility]]
        return {"scope": "design", "step": "yes", "tabs": " ".join(tabs) or "none", "sizes": " ".join(sizes),
                "extras": " ".join(extras) or "none", "modes": json.dumps(["light", "dark"]),
                "count": 4 * len(cases) * (len(sizes) * len(tabs) + len(extras)), "cases": " ".join(cases), "compare": compare}
    if accessibility != "none" or compare:
        if (scope != "full" or env.get("SNAPSHOT_BASE", "").strip()
                or env.get("SNAPSHOT_TABS", "").strip()
                or env.get("SNAPSHOT_SIZES", "").strip() not in ("", SIZES[0])):
            raise ValueError("Design review uses all 13 tabs at 980x652 in both appearances")
        requested_extras = env.get("SNAPSHOT_EXTRAS", "").strip()
        extras = select(requested_extras, EXTRAS if requested_extras == "all" else NAMED_EXTRAS, DESIGN_EXTRAS)
        cases = list(ACCESSIBILITY)[: {"none": 1, "contrast": 3, "individual": 4, "combined": 5}[accessibility]]
        # Before and after under every setting asked for.
        count = 2 * (len(TABS) * len(cases) * (2 if compare else 1) + len(extras))
        return {"scope": "design", "tabs": " ".join(TABS), "sizes": SIZES[0], "extras": " ".join(extras) or "none",
                "modes": json.dumps(["light", "dark"]), "count": count, "cases": " ".join(cases), "compare": compare}
    smoke = scope == "smoke"
    sizes = env.get("SNAPSHOT_SIZES", "").split() or list(SIZES[:1] if smoke else SIZES)
    if len(sizes) > 8 or any(not re.fullmatch(r"[1-9][0-9]{2,3}x[1-9][0-9]{2,3}", s) for s in sizes):
        raise ValueError("Expected up to eight window frames, e.g. 980x652 1320x860")
    sizes = list(dict.fromkeys(sizes))
    tabs = select(env.get("SNAPSHOT_TABS", ""), TABS, ("1", "13") if smoke else TABS)
    # Keep the full baseline (including explicit 'all') at 76 launches.
    raw_extras = env.get("SNAPSHOT_EXTRAS", "").strip()
    extras = select(raw_extras, EXTRAS if raw_extras == "all" else NAMED_EXTRAS,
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
        if len(sys.argv) == 3 and sys.argv[1] == "--fixture-args":
            for row in fixture_rows(sys.argv[2]):
                print("\t".join(row))
        elif len(sys.argv) == 5 and sys.argv[1] == "--check-fixture":
            check_fixture(Path(sys.argv[2]), sys.argv[3], sys.argv[4])
        elif len(sys.argv) == 4 and sys.argv[1] == "--check-design":
            check_design(Path(sys.argv[2]), sys.argv[3])
        elif len(sys.argv) == 3 and sys.argv[1] == "--comparison-case":
            print(comparison_case(Path(sys.argv[2])))
        elif len(sys.argv) == 5 and sys.argv[1] == "--compare-design":
            compare_design(Path(sys.argv[2]), sys.argv[3], sys.argv[4])
        elif len(sys.argv) == 4 and sys.argv[1] == "--check-hud":
            check_hud(Path(sys.argv[2]), sys.argv[3])
        elif len(sys.argv) == 4 and sys.argv[1] == "--check-hud-textedit":
            check_hud_textedit(Path(sys.argv[2]), sys.argv[3])
        elif len(sys.argv) == 1:
            for key, value in plan(os.environ).items():
                print(f"{key}={value}")
        else:
            sys.exit("Expected a plan, --fixture-args, --check-fixture, --check-design, --comparison-case or --compare-design")
            sys.exit("Expected a plan, --fixture-args names, --check-fixture folder name mode or --check-hud folder mode")
    except ValueError as error:
        sys.exit(str(error))
