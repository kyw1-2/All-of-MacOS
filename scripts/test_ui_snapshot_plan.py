#!/usr/bin/env python3
"""Exercise the CI planner and the real matrix's non-rendering enumeration on Linux."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location("ui_snapshot_plan", HERE / "ui-snapshot-plan.py")
PLAN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PLAN)
MENU_SPEC = importlib.util.spec_from_file_location("ui_snapshot_menu", HERE / "ui-snapshot-menu.py")
MENU = importlib.util.module_from_spec(MENU_SPEC)
MENU_SPEC.loader.exec_module(MENU)


class SnapshotPlanTests(unittest.TestCase):
    def enumerate(self, plan):
        env = dict(os.environ, SNAPSHOT_LIST_ONLY="1", SNAPSHOT_EXTRAS=plan["extras"],
                   SNAPSHOT_MODES=" ".join(json.loads(plan["modes"])))
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder) / "unused"
            result = subprocess.run(
                ["bash", str(HERE / "ui-snapshot-matrix.sh"), "unused", str(out), plan["sizes"], plan["tabs"]],
                check=True, env=env, capture_output=True, text=True, timeout=10)
            self.assertFalse(out.exists())
            self.assertFalse(result.stderr)
        rows = result.stdout.splitlines()
        self.assertEqual(len(rows), plan["count"])
        self.assertEqual(len(set(row.split()[0] for row in rows)), len(rows))
        return rows

    def test_unavailable_launcher_favorite_needs_an_unclipped_focused_settings_sheet(self):
        key = "launcher-favorites-manager"
        item = PLAN.FIXTURES[key]
        self.assertEqual(item.windows, 3)
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            report = out / f"{key}-light-w2.json"
            report.with_suffix(".png").write_bytes(b"paired image")
            def write(width=800, **overrides):
                facts = item.expected | dict(appearance="light", size=[426, 36], visible=[426, 36]) | overrides
                report.write_text(json.dumps(dict(frame=[484, 376], backingScaleFactor=1, png=[484, 376],
                                                  sheetParent=dict(frame=[width, 620]), sections={item.section: facts})))
            write()
            PLAN.check_fixture(out, key, "light")
            for change in (dict(width=900), dict(visible=[426, 24]), dict(reason=""), dict(count=2),
                           dict(keyWindow=False), dict(appearance="dark")):
                write(**change)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, key, "light")

    def test_full_is_still_the_default(self):
        plan = PLAN.plan({})
        self.assertEqual(plan["count"], 78)
        self.assertEqual(plan, PLAN.plan({"SNAPSHOT_EXTRAS": "all"}))
        rows = self.enumerate(plan)
        for mode in ("light", "dark"):
            for name in PLAN.EXTRAS:
                self.assertTrue(any(row.startswith(f"{name}-{mode} ") for row in rows))
            self.assertTrue(any(row.startswith(f"tab13-1320x860-{mode} ") for row in rows))

    def test_setup_destinations_are_explicit_previews(self):
        plan = PLAN.plan({"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": "setup-guide system-stats menu-settings"})
        rows = self.enumerate(plan)
        self.assertEqual(len(rows), 6)
        for flag in ["--aom-preview-setup-guide", "--aom-preview-menubar-tab stats", "--aom-preview-menu-settings"]:
            self.assertEqual(sum(flag in row for row in rows), 2)

    def test_menu_states_are_real_panels_and_tabs_in_both_appearances(self):
        plan = PLAN.plan({"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": "menu-live menu-selection menu-customize"})
        rows = self.enumerate(plan)
        self.assertEqual(len(rows), 6)
        for mode in ("light", "dark"):
            self.assertIn(f"menu-live-{mode} 2 --aom-preview-menubar-panel --aom-preview-menubar-sample "
                          "--aom-preview-menu-live --aom-preview-journey --aom-preview-activate", rows)
            for state, flag in [("selection", "menu-selection --aom-preview-scroll-to menu.selected --aom-preview-journey"),
                                ("customize", "menubar-tab aomMenu")]:
                self.assertIn(f"menu-{state}-{mode} 1 --aom-preview-tab 13 --aom-preview-size 980x652 "
                              f"--aom-preview-menubar-sample --aom-preview-{flag} --aom-preview-activate", rows)

    def test_layout_receipt_rejects_a_clipped_or_missing_first_icon(self):
        ids = [str(n) for n in range(18)]
        frames = {key: [10 + (i % 6) * 85, 5 + (i // 6) * 30, 70, 25] for i, key in enumerate(ids)}
        info = {"menuBarSample": dict(shown=ids[:9], hidden=ids[9:15], alwaysHidden=ids[15:]),
                "layout": {"Menu Bar": {"laneSize": [550, 95], "names": True, "selected": ids[0]},
                           "Menu Bar Lanes": frames}, "contentLayoutRect": [980, 600]}
        with self.assertRaises(ValueError):
            MENU.check_lanes(info, selection=True, mode="light")
        marker = {"groups": 3, "selected": True, "appearance": "light", "visible": [550, 95], "size": [550, 95]}
        info["sections"] = {"menu.placementBoard": marker}
        MENU.check_lanes(info, selection=True, mode="light")
        with self.assertRaises(ValueError):
            MENU.check_lanes(info, selection=True, mode="dark")
        for clipped in ([550, 77], [520, 95], [550, float("nan")]):
            marker["visible"] = clipped
            with self.assertRaises(ValueError):
                MENU.check_lanes(info, selection=True, mode="light")
        marker["visible"] = [550, 95]
        frames[ids[0]][0] = -15
        with self.assertRaises(ValueError):
            MENU.check_lanes(info)
        del frames[ids[0]]
        with self.assertRaises(ValueError):
            MENU.check_lanes(info)

    def test_smoke_does_not_launch_unrelated_tools(self):
        plan = PLAN.plan({"SNAPSHOT_SCOPE": "smoke"})
        self.assertEqual({row.split()[0] for row in self.enumerate(plan)},
                         {"tab01-980x652-light", "tab13-980x652-light", "launcher-light", "menubarpanel-light"})

    def test_launchers_are_panels_not_tabs(self):
        plan = PLAN.plan({"SNAPSHOT_SCOPE": "changed"}, lambda _: [
            "AllOfMacOS/Views/Launcher/QuickCommandPalette+Results.swift",
            "AllOfMacOS/Services/Palette/PaletteRoutes/PaletteUninstallFlow.swift",
            "AllOfMacOSTests/AOMLauncherUninstallSafetyTests.swift"])
        query = " --aom-preview-palette-query window"
        global_reopen = " --aom-preview-launcher-global --aom-preview-launcher-reopen"
        states = [("launcher", ""), ("launcher-results", query + global_reopen),
                  ("launcher-detail", query + " --aom-preview-palette-detail"),
                  ("launcher-actions", query + " --aom-preview-palette-actions")]
        self.assertEqual(self.enumerate(plan),
                         [f"{state}-{mode} 2 --aom-preview-launcher{flags} --aom-preview-activate"
                          for mode in ("light", "dark") for state, flags in states])
        detail = PLAN.plan({"SNAPSHOT_SCOPE": "smoke", "SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": "launcher-detail"})
        self.assertEqual(self.enumerate(detail), [self.enumerate(plan)[2]])
        mixed = PLAN.plan({"SNAPSHOT_SCOPE": "changed"}, lambda _: [
            "AllOfMacOS/Views/Shell/MainShell.swift", "AllOfMacOS/Views/Launcher/QuickCommandPalette.swift"])
        self.assertEqual((mixed["scope"], len(self.enumerate(mixed))), ("full-fallback", 84))

    def test_change_union_and_inspectors(self):
        plan = PLAN.plan({"SNAPSHOT_SCOPE": "changed"}, lambda _: [
            "AllOfMacOS/Views/Files/FileCompareView.swift", "AllOfMacOS/Views/Automation/AutomationRows.swift",
            "AllOfMacOS/Views/MenuBar/MenuBarLayoutEditor.swift", "docs/readme.md"])
        self.assertEqual(plan["tabs"], "2 11 13")
        self.assertEqual(plan["extras"], "menubarpanel automation-inspector files-inspector tool-compare")
        self.assertEqual(len(self.enumerate(plan)), 20)

    def test_unavailable_alert_preview_uses_the_minimum_audio_window_in_both_modes(self):
        key = "audio-alert-unavailable"
        plan = PLAN.plan({"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": key})
        self.assertEqual(self.enumerate(plan), [
            f"{key}-{mode} 1 --aom-preview-tab 6 --aom-preview-size 980x652 --aom-preview-sample-data "
            "--aom-preview-alert-unavailable --aom-preview-journey --aom-preview-activate"
            for mode in ("light", "dark")])
        self.assertEqual(PLAN.FIXTURES[key].section, "audio.alerts")
        self.assertFalse(PLAN.FIXTURES[key].layout)

    def test_audio_mix_preview_separates_saved_and_live_states(self):
        plan = PLAN.plan({"SNAPSHOT_SCOPE": "full", "SNAPSHOT_TABS": "none",
                          "SNAPSHOT_EXTRAS": "audio-mixing-off audio-mixing-on"})
        cases = self.enumerate(plan)
        self.assertEqual(len(cases), 4)
        for row in cases:
            self.assertIn("--aom-preview-sample-data", row)
            self.assertEqual("--aom-preview-mix-on" in row, row.startswith("audio-mixing-on-"))

    def test_explicit_previews_and_legacy_inputs(self):
        plan = PLAN.plan({"SNAPSHOT_EXTRAS": "tool-compare", "SNAPSHOT_TABS": "none"})
        self.assertTrue(all("--aom-preview-file-tool compare:" in row for row in self.enumerate(plan)))
        legacy = PLAN.plan({"SNAPSHOT_TABS": "4 6", "SNAPSHOT_SIZES": "980x652"})
        self.assertEqual(len(self.enumerate(legacy)), 30)
        tabs_only = PLAN.plan({"SNAPSHOT_EXTRAS": "none", "SNAPSHOT_TABS": "4 4"})
        self.assertEqual(len(self.enumerate(tabs_only)), 4)

    def test_shared_changes_and_unavailable_baselines_preserve_full_checks(self):
        for paths in [None, ["AllOfMacOS/Views/Design/AOMTokens.swift"], ["Package.swift"], ["unknown/path"],
                      ["AllOfMacOS/Views/Files/FilesPage.swift", "AllOfMacOS/Views/Shell/MainWindow.swift"]]:
            plan = PLAN.plan({"SNAPSHOT_SCOPE": "changed"}, lambda _: paths)
            self.assertEqual((plan["scope"], plan["count"]), ("full-fallback", 78))
        self.assertEqual(PLAN.plan({"SNAPSHOT_SCOPE": "changed"}, lambda _: ["docs/guide.md"])["count"], 0)

    def test_journeys_are_single_opt_in_launch_vectors_not_a_size_cross_product(self):
        names = " ".join(PLAN.FIXTURES)
        plan = PLAN.plan({"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": names, "SNAPSHOT_SIZES": "900x660"})
        rows = self.enumerate(plan)
        self.assertEqual(len(rows), 2 * len(PLAN.FIXTURES))
        self.assertFalse(list(PLAN.fixture_rows("all")))
        self.assertFalse(list(PLAN.fixture_rows(PLAN.plan({})["extras"])))
        self.assertFalse(list(PLAN.fixture_rows("none")))
        for mode in ("light", "dark"):
            for key, item in PLAN.FIXTURES.items():
                self.assertIn(f"{key}-{mode} {item.windows} " + " ".join(item.args) +
                              " --aom-preview-journey --aom-preview-activate", rows)
            for width in (800, 920, 1100):
                self.assertTrue(any(row.startswith(f"settings-shortcuts-{width}-{mode} 2 "
                               f"--aom-preview-settings --aom-preview-settings-width {width} ") for row in rows))
            for page in ("workspace", "last"):
                self.assertTrue(any(row.startswith(f"sidebar-{page}-contrast-{mode} 1 ")
                                    and "--aom-preview-sidebar-shown --aom-preview-accessibility increase-contrast" in row
                                    for row in rows))
        # The Korean search phrase must be a single argument, not two tokens.
        self.assertIn("빠른 입력", next(PLAN.fixture_rows("settings-search-quick")))
        for name in ("capture-selection", "clipboard-selection", "files-missing", "tiling-profile"):
            item = PLAN.FIXTURES[name]
            self.assertIn("--aom-preview-sample-data", item.args)
            self.assertIn("--aom-preview-" + name, item.args)
        with self.assertRaises(ValueError):
            list(PLAN.fixture_rows("audio-outputs;echo"))

    def test_settings_receipt_cannot_be_satisfied_by_workspace_or_a_clipped_wrong_theme(self):
        key = "settings-search-quick"
        section = "settings.hit.quickEntryShortcut"
        good = dict(selected=True, appearance="dark", visible=[450, 42], size=[450, 42])
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            name = out / f"{key}-dark-w1.json"
            def write(width=920, settings=True, **overrides):
                sections = {section: dict(good, **overrides)}
                if settings:
                    sections["settings.window"] = {"search": True}
                name.write_text(json.dumps(dict(title="Search Results", frame=[width, 608], sections=sections,
                                                backingScaleFactor=2, png=[2 * width, 1216])))
            write()
            with self.assertRaises(ValueError):
                PLAN.check_fixture(out, key, "dark")  # no corresponding image
            name.with_suffix(".png").write_bytes(b"paired image")
            PLAN.check_fixture(out, key, "dark")
            for change in (dict(width=800), dict(settings=False), dict(appearance="light"), dict(selected=False),
                           dict(selected=1), dict(visible=[0, 0]), dict(visible=[400, 42])):
                write(**change)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, key, "dark")

    def test_sample_state_must_belong_to_the_rendered_main_page(self):
        key = "tiling-profile"
        expected = PLAN.FIXTURES[key].expected
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            name = out / f"{key}-light-w0.json"
            name.with_suffix(".png").write_bytes(b"paired image")
            def write(title="Window Tiling", **overrides):
                name.write_text(json.dumps(dict(title=title, frame=[1320, 860], backingScaleFactor=1,
                                                png=[1320, 860], layout={"Window Tiling": dict(expected, **overrides)})))
            write()
            PLAN.check_fixture(out, key, "light")
            for change in (dict(title="Workspace"), dict(displayCount=1), dict(sideBySide=False), dict(status="On")):
                write(**change)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, key, "light")

    def test_mixer_and_workspace_receipts_require_the_active_surface(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            def sample(key, title, frame, **fields):
                path = out / f"{key}-light-w0.json"
                path.with_suffix(".png").write_bytes(b"paired image")
                path.write_text(json.dumps(dict(title=title, frame=frame, png=frame, backingScaleFactor=1, **fields)))

            audio = "audio-channels"
            def channels(count, width=121):
                state = dict(PLAN.FIXTURES["audio-mixing-on"].expected, channelStrips=count)
                strip = dict(isLast=True, total=5, appearance="light", size=[121, 255], visible=[width, 255])
                sample(audio, "Audio", [980, 652], layout={"Audio Mixing": state}, sections={"audio.lastChannel": strip})
            channels(5)
            PLAN.check_fixture(out, audio, "light")
            for count, width in [(0, 121), (5, 108)]:
                channels(count, width)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, audio, "light")

            key = "workspace-tools"
            def tools(height=44, filtered=False, count=12, utilities=18, scope="All Tools"):
                grid = dict(count=count, utilities=utilities, scope=scope, filtered=filtered,
                            appearance="light", size=[700, 44], visible=[700, height])
                sample(key, "All Tools", [980, 652], sections={"workspace.tools": grid})
            tools()
            PLAN.check_fixture(out, key, "light")
            for changed in (dict(height=30), dict(filtered=True), dict(count=13), dict(utilities=17), dict(scope="Utilities")):
                tools(**changed)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, key, "light")

            key = "tiling-draft"
            destination = dict(appearance="light", visible=[500, 26], size=[500, 26],
                               draft=True, savedCount=0, selectedSource=True, sameScreen=True, fullArea=True)
            sample(key, "Window Tiling", [980, 652], sections={"tiling.destination": destination})
            PLAN.check_fixture(out, key, "light")
            for changed in (dict(draft=False), dict(savedCount=3), dict(fullArea=False), dict(visible=[500, 12])):
                sample(key, "Window Tiling", [980, 652], sections={"tiling.destination": destination | changed})
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, key, "light")

            key = "tiling-zones"
            board = dict(appearance="light", visible=[400, 250], size=[400, 250], shown=3, borders=2)
            sample(key, "", [920, 700], sections={"tiling.zones": board})
            PLAN.check_fixture(out, key, "light")
            for changed in (dict(shown=1), dict(borders=0), dict(visible=[400, 90])):
                sample(key, "", [920, 700], sections={"tiling.zones": board | changed})
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, key, "light")

            key = "workspace-customize"
            def sheet(title="Today", height=22, recent=False):
                marker = dict(size=[180, 22], visible=[180, height], appearance="light", cards=9, recent=recent)
                sample(key, "", [480, 420], sections={"workspace.customize": marker},
                       sheetParent={"title": title, "frame": [1320, 860]})
            sheet()
            PLAN.check_fixture(out, key, "light")
            for change in (dict(title="Activity"), dict(height=3), dict(recent=True)):
                sheet(**change)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(out, key, "light")

    def test_filter_recovery_preview_scope_and_read_only_sample_must_be_fully_visible(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            full = dict(appearance="light", size=[220, 38], visible=[220, 38])
            for key, wrong in (("automation-no-match", dict(selected=True)), ("folderrules-mixed", dict(ready=11)),
                               ("text-sample-read-only", dict(readOnly=False))):
                item = PLAN.FIXTURES[key]
                path = out / f"{key}-light-w0.json"
                path.with_suffix(".png").write_bytes(b"paired image")
                def check(change, last=full):
                    sections = {item.section: full | item.expected | change, "textActions.clickHints": last}
                    path.write_text(json.dumps(dict(title=item.title, frame=[980, 652], png=[980, 652],
                                                    backingScaleFactor=1, sections=sections)))
                    PLAN.check_fixture(out, key, "light")
                check({})
                for change in (wrong, dict(visible=[220, 12])):
                    with self.assertRaises(ValueError):
                        check(change)
                if key == "text-sample-read-only":
                    with self.assertRaises(ValueError):
                        check({}, full | dict(visible=[220, 26]))

    def test_text_action_samples_show_feedback_for_the_requested_local_example(self):
        with tempfile.TemporaryDirectory() as folder:
            for key, sample, state, item, enabled in (("text-sample-korean", "korean", "on", "translate", True),
                                                      ("text-sample-json", "json", "off", "formatJSON", False)):
                path = Path(folder) / f"{key}-light-w0.json"
                path.with_suffix(".png").write_bytes(b"paired image")
                facts = dict(appearance="light", size=[412, 60], visible=[412, 60],
                             state=state, sample=sample, item=item, enabled=enabled, localOnly=True)
                for change in ({}, dict(visible=[412, 30]), dict(localOnly=False), dict(enabled=not enabled),
                               dict(sample="address"), dict(state="off" if state == "on" else "on"), dict(item="copy")):
                    path.write_text(json.dumps(dict(title="Text Actions", frame=[980, 652], png=[980, 652],
                                                    backingScaleFactor=1, sections={"textActions.sample": facts | change})))
                    with self.subTest(key=key, change=change):
                        if change:
                            with self.assertRaises(ValueError):
                                PLAN.check_fixture(Path(folder), key, "light")
                        else:
                            PLAN.check_fixture(Path(folder), key, "light")

    def test_quick_copy_exposes_only_the_expected_non_destructive_target(self):
        key = "launcher-quick-copy"
        rows = self.enumerate(PLAN.plan({"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": key}))
        for mode in ("light", "dark"):
            self.assertIn(f"{key}-{mode} 2 --aom-preview-launcher --aom-preview-launcher-global "
                          "--aom-preview-palette-query 2+2 --aom-preview-journey --aom-preview-activate", rows)
            with tempfile.TemporaryDirectory() as folder:
                # Regression: only the main window had landed in the dark run.
                root = Path(folder)
                workspace = root / f"{key}-{mode}-w0.json"
                workspace.write_text(json.dumps(dict(title="Workspace", frame=[1024, 674])))
                workspace.with_suffix(".png").write_bytes(b"workspace")
                with self.assertRaisesRegex(ValueError, "found 0"):
                    PLAN.check_fixture(root, key, mode)
                path = root / f"{key}-{mode}-w1.json"
                path.with_suffix(".png").write_bytes(b"paired image")
                def write(title="All of MacOS Launcher", width=760, editor=True, **changes):
                    facts = dict(visible=[120, 24], size=[120, 24], appearance=mode, kind="copy", key="⌘↩")
                    facts.update(changes)
                    path.write_text(json.dumps(dict(title=title, frame=[width, 500], png=[width, 500],
                                    backingScaleFactor=1, launcherKeyboard=dict(key=True, visible=True, editor=editor),
                                    sections={"launcher.quick": facts})))
                write()
                PLAN.check_fixture(root, key, mode)
                for change in (dict(visible=[120, 12]), dict(kind="remove"), dict(key="↩"), dict(title="Workspace"),
                               dict(width=580), dict(editor=False)):
                    write(**change)
                    with self.assertRaises(ValueError):
                        PLAN.check_fixture(root, key, mode)

    def test_launcher_favorites_lead_only_empty_search(self):
        extras = "launcher-favorites launcher-favorites-typed"
        rows = self.enumerate(PLAN.plan({"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": extras}))
        for key in extras.split():
            for mode in ("light", "dark"):
                self.assertTrue(any(row.startswith(f"{key}-{mode} 2 ") for row in rows))
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            marker = dict(visible=[140, 22], size=[140, 22], appearance="light")
            keyboard = dict(key=True, visible=True, editor=True)
            for searching in (False, True):
                key = "launcher-favorites-typed" if searching else "launcher-favorites"
                path = root / f"{key}-light-w1.json"
                path.with_suffix(".png").write_bytes(b"paired image")
                favorite = "launcher.favorites.heading"
                suggestions = "launcher.suggestions.heading"
                sections = {"launcher.favorites.row": marker | dict(id="window.screen.layouts", index=0,
                            searching=searching, favorited=not searching)}
                headings = {favorite: marker | dict(title="Favorites", index=0),
                            suggestions: marker | dict(title="Suggestions", index=1)}
                if not searching:
                    sections |= headings
                def write(facts):
                    path.write_text(json.dumps(dict(title="All of MacOS Launcher", frame=[760, 500], png=[760, 500],
                                    backingScaleFactor=1, launcherKeyboard=keyboard, sections=facts)))
                write(sections)
                PLAN.check_fixture(root, key, "light")
                bad = [sections | headings] if searching else [
                    {k: v for k, v in sections.items() if k != suggestions},
                    sections | {suggestions: headings[suggestions] | dict(index=0)},
                    sections | {favorite: headings[favorite] | dict(visible=[140, 10])},
                ]
                for facts in bad:
                    write(facts)
                    with self.assertRaises(ValueError):
                        PLAN.check_fixture(root, key, "light")

    def test_library_drilldowns_require_visible_and_correct_controls(self):
        for key, title, section, expected, wrong in [
                ("clipboard-pinboard-search", "Clipboard", "clipboard.pinboard.scope",
                 dict(narrowed=True, matches=1), dict(narrowed=False)),
                ("capture-studio-list", "Capture", "capture.studio.return",
                 dict(destination="List", selected=True, frames=12), dict(destination="Gallery"))]:
            with self.subTest(key=key), tempfile.TemporaryDirectory() as folder:
                path = Path(folder) / f"{key}-light-w0.json"
                path.with_suffix(".png").write_bytes(b"paired image")
                def write(**changes):
                    facts = dict(visible=[90, 26], size=[90, 26], appearance="light", **expected)
                    facts.update(changes)
                    path.write_text(json.dumps(dict(title=title, frame=[980, 652], png=[980, 652],
                                    backingScaleFactor=1, sections={section: facts})))
                write()
                PLAN.check_fixture(path.parent, key, "light")
                for change in (dict(visible=[90, 10]), wrong):
                    write(**change)
                    with self.assertRaises(ValueError):
                        PLAN.check_fixture(path.parent, key, "light")

    def test_clipboard_filters_need_visible_controls_and_matching_selection(self):
        with tempfile.TemporaryDirectory() as folder:
            key = "clipboard-facets"
            path = Path(folder) / f"{key}-dark-w0.json"
            path.with_suffix(".png").write_bytes(b"paired image")
            def write(**changes):
                facts = dict(visible=[710, 32], size=[710, 32], appearance="dark", typeActive=True,
                             appActive=True, dateActive=False, selected=True, matches=5)
                facts.update(changes)
                path.write_text(json.dumps(dict(title="Clipboard", frame=[980, 652], png=[980, 652],
                                backingScaleFactor=1, sections={"clipboard.facets": facts})))
            write()
            PLAN.check_fixture(path.parent, key, "dark")
            for change in (dict(visible=[710, 8]), dict(visible=[701, 32]), dict(selected=False),
                           dict(matches=6), dict(appActive=False)):
                write(**change)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(path.parent, key, "dark")

    def test_settings_search_scope_must_narrow_a_mixed_query(self):
        with tempfile.TemporaryDirectory() as folder:
            key = "settings-search-scope-800"
            path = Path(folder) / f"{key}-dark-w0.json"
            path.with_suffix(".png").write_bytes(b"paired image")
            def write(**changes):
                facts = dict(appearance="dark", visible=[140, 32], size=[140, 32], scope="general",
                             narrowed=True, hasAlternatives=True, inPane=True)
                facts.update(changes)
                path.write_text(json.dumps(dict(frame=[800, 620], png=[800, 620], backingScaleFactor=1,
                                    sections={"settings.window": {}, "settings.scope": facts})))
            write()
            PLAN.check_fixture(path.parent, key, "dark")
            for change in (dict(visible=[140, 14]), dict(narrowed=False), dict(inPane=False),
                           dict(hasAlternatives=False), dict(scope="shortcuts")):
                write(**change)
                with self.assertRaises(ValueError):
                    PLAN.check_fixture(path.parent, key, "dark")

    def test_design_plan_keeps_matrix_at_minimum_and_shares_existing_fixtures(self):
        base = "A" * 40
        review = PLAN.plan({"SNAPSHOT_ACCESSIBILITY": "combined", "SNAPSHOT_COMPARE": base})
        self.assertEqual(review["compare"], base.lower())
        self.assertEqual(review["scope"], "design")
        self.assertEqual(review["sizes"], "980x652")
        self.assertEqual(review["tabs"].split(), list(PLAN.TABS))
        self.assertEqual(review["cases"].split(), list(PLAN.ACCESSIBILITY))
        self.assertEqual(review["count"], 2 * (13 * 5 * 2 + len(PLAN.DESIGN_EXTRAS)))
        contrast = PLAN.plan({"SNAPSHOT_ACCESSIBILITY": "contrast"})
        self.assertEqual(contrast["cases"].split(), ["standard", "reduce-transparency", "increase-contrast"])
        # Script enumeration counts the standard variant; baseline/other AX
        # runs use the same tab vector without launching the extras again.
        standard = dict(review, count=2 * (13 + len(PLAN.DESIGN_EXTRAS)))
        rows = self.enumerate(standard)
        for mode in ("light", "dark"):
            self.assertTrue(any(row.startswith(f"sidebar-last-{mode} 1 --aom-preview-tab 7")
                                and "--aom-preview-sidebar-shown" in row for row in rows))
            self.assertTrue(any(row.startswith(f"clipboard-ages-{mode} ") for row in rows))
            self.assertTrue(any(row.startswith(f"audio-effects-applied-{mode} ")
                                and "--aom-preview-mix-on" in row for row in rows))
            for state, flag in (("filter", "--aom-preview-action-query set"),
                                ("hotkey", "--aom-preview-action-editor hotkey"),
                                ("alias", "--aom-preview-action-editor alias")):
                self.assertTrue(any(row.startswith(f"launcher-actions-{state}-{mode} 2 ")
                                    and flag in row for row in rows))
        for invalid in [{"SNAPSHOT_ACCESSIBILITY": "unknown"},
                        {"SNAPSHOT_COMPARE": "--help"},
                        {"SNAPSHOT_ACCESSIBILITY": "individual", "SNAPSHOT_TABS": "8"},
                        {"SNAPSHOT_COMPARE": base, "SNAPSHOT_SIZES": "1200x900"},
                        {"SNAPSHOT_COMPARE": base, "SNAPSHOT_SCOPE": "smoke"}]:
            with self.assertRaises(ValueError):
                PLAN.plan(invalid)

    def test_a_redesign_step_shows_only_what_it_changed(self):
        base = "a" * 40
        step = PLAN.plan({"SNAPSHOT_COMPARE": base, "SNAPSHOT_ACCESSIBILITY": "contrast",
                          "SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": "menubarpanel menu-live"})
        self.assertEqual((step["scope"], step["step"], step["tabs"]), ("design", "yes", "none"))
        # Two windows, before and after, light and dark, under three settings.
        self.assertEqual(step["count"], 2 * 2 * 2 * 3)
        page = PLAN.plan({"SNAPSHOT_COMPARE": base, "SNAPSHOT_TABS": "1", "SNAPSHOT_SIZES": "980x652 1320x860"})
        self.assertEqual((page["extras"], page["count"]), ("none", 2 * 2 * 2))
        self.assertNotIn("step", PLAN.plan({"SNAPSHOT_COMPARE": base}))
        for invalid in [{"SNAPSHOT_COMPARE": base, "SNAPSHOT_TABS": "none"},
                        {"SNAPSHOT_COMPARE": base, "SNAPSHOT_TABS": "1", "SNAPSHOT_SIZES": "1200x900"},
                        {"SNAPSHOT_COMPARE": base, "SNAPSHOT_TABS": "1", "SNAPSHOT_EXTRAS": "nothing-like-it"}]:
            with self.assertRaises(ValueError):
                PLAN.plan(invalid)

    def test_ax_receipt_distinguishes_system_flags_from_app_fixture(self):
        off = dict(zip(PLAN.AX_KEYS, (False, False, False)))
        motion = dict(off, reduceMotion=True)
        report = dict(requested="reduce-motion", source="app-fixture", system=off)
        selection = dict(appearance="dark", **motion)
        sample = dict(accessibility=report, sections={"accessibility": selection})
        self.assertEqual(PLAN.check_accessibility(sample, "reduce-motion", "dark"), ("app-fixture", off, motion))
        report["source"] = "system"
        with self.assertRaises(ValueError):
            PLAN.check_accessibility(sample, "reduce-motion", "dark")   # cannot infer from requested flag
        report["system"] = motion
        self.assertEqual(PLAN.check_accessibility(sample, "reduce-motion", "dark"), ("system", motion, motion))
        with self.assertRaises(ValueError):
            PLAN.check_accessibility(sample, "reduce-motion", "light")
        contrast = dict(off, increaseContrast=True, reduceTransparency=True)
        report.update(requested="increase-contrast", system=contrast)
        selection.update(contrast)  # native contrast may imply reduced transparency
        PLAN.check_accessibility(sample, "increase-contrast", "dark")

    def test_standard_fixture_requires_a_real_os_mismatch(self):
        off = dict(zip(PLAN.AX_KEYS, (False, False, False)))
        ambient = dict(off, reduceMotion=True, reduceTransparency=True)
        report = dict(requested="standard", source="app-fixture", system=ambient)
        state = dict(appearance="light", **off)
        sample = dict(accessibility=report, sections={"accessibility": state})
        self.assertEqual(PLAN.check_accessibility(sample, "standard", "light"), ("app-fixture", ambient, off))
        report["system"] = off
        with self.assertRaises(ValueError):
            PLAN.check_accessibility(sample, "standard", "light")
        report.update(source="system", system=ambient)
        with self.assertRaises(ValueError):
            PLAN.check_accessibility(sample, "standard", "light")
        report["system"] = off
        self.assertEqual(PLAN.check_accessibility(sample, "standard", "light"), ("system", off, off))

    def test_native_comparison_does_not_pair_baseline_with_simulated_standard(self):
        off = dict(zip(PLAN.AX_KEYS, (False, False, False)))
        ambient = dict(off, reduceMotion=True, reduceTransparency=True)
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            def capture(case, mode, tab, source=None, system=ambient):
                dest = out / case
                dest.mkdir(exist_ok=True)
                path = dest / f"tab{int(tab):02d}-980x652-{mode}-w0.json"
                info = dict(title="Tool " + tab, frame=[980, 652], requested=[980, 652], reached=True,
                            contentLayoutRect=[980, 600], png=[980, 652], backingScaleFactor=1)
                if source:
                    info["accessibility"] = dict(requested=case, source=source, system=system)
                    info["sections"] = {"accessibility": dict(appearance=mode, **(off if case == "standard" else system))}
                path.write_text(json.dumps(info))
                path.with_suffix(".png").write_bytes(b"paired image")
            for mode in ("light", "dark"):
                for tab in PLAN.TABS:
                    capture("standard", mode, tab, "app-fixture")
                    capture(PLAN.RUNNER_NATIVE, mode, tab, "system")
                    capture("baseline", mode, tab)
            self.assertEqual(PLAN.comparison_case(out / "standard"), PLAN.RUNNER_NATIVE)
            PLAN.compare_design(out, "a" * 40, "b" * 40)
            receipt = json.loads((out / "comparison.json").read_text())
            self.assertEqual(receipt["candidateOS"], ambient)
            self.assertEqual(receipt["baselineOSReceipts"], 0)
            self.assertEqual(len(receipt["pairs"]), 26)
            self.assertTrue(all(row["candidate"].startswith(PLAN.RUNNER_NATIVE + "/") for row in receipt["pairs"]))
            capture(PLAN.RUNNER_NATIVE, "dark", "1", "app-fixture")
            with self.assertRaises(ValueError):
                PLAN.compare_design(out, "a" * 40, "b" * 40)
            capture(PLAN.RUNNER_NATIVE, "dark", "1", "system", off)
            with self.assertRaises(ValueError):
                PLAN.compare_design(out, "a" * 40, "b" * 40)

    def test_draft_marker_rejects_clipping_and_inherited_viewport_size(self):
        self.assertTrue(PLAN.full_marker(dict(size=[68, 20], visible=[68, 20])))
        self.assertFalse(PLAN.full_marker(dict(size=[68, 20], visible=[68, 12])))
        self.assertFalse(PLAN.full_marker(dict(size=[68, 20], visible=[214, 334])))
        self.assertFalse(PLAN.full_marker(dict(size=[68, 20], visible=[68])))
        self.assertFalse(PLAN.full_marker(dict(size=[68, 20], visible=[68, float("nan")])))

    def test_minimum_sidebar_receipt_requires_real_unobstructed_route(self):
        row = dict(appearance="light", last=True, hittable=True, selected=True, nativeSelected=True,
                   rowHeight=28, visibleHeight=28, bottom=61)
        info = dict(frame=[980, 652], requested=[980, 652], contentLayoutRect=[980, 600],
                    png=[1960, 1304], backingScaleFactor=2, reached=True,
                    sections={"sidebar.layout": dict(narrow=True, shown=True, appearance="light"),
                              "sidebar.last": dict(row),
                              "sidebar.footer": dict(appearance="light", top=45)})
        PLAN.check_sidebar(info, selected=True, mode="light", shown=True)
        for change in (dict(bottom=50), dict(visibleHeight=22), dict(hittable=False), dict(nativeSelected=False)):
            info["sections"]["sidebar.last"] = dict(row, **change)
            with self.assertRaises(ValueError):
                PLAN.check_sidebar(info, selected=True, mode="light", shown=True)
        info["sections"]["sidebar.layout"]["shown"] = False
        with self.assertRaises(ValueError):
            PLAN.check_sidebar(info, selected=True, mode="light", shown=False)
        del info["sections"]["sidebar.last"], info["sections"]["sidebar.footer"]
        PLAN.check_sidebar(info, selected=True, mode="light", shown=False)
        info["contentLayoutRect"][1] = 652
        with self.assertRaises(ValueError):
            PLAN.check_sidebar(info, selected=True, mode="light", shown=False)
    def test_scrollable_sidebar_keeps_fixed_destinations_and_selected_final_row(self):
        nav = dict(appearance="light", destinations=["Today", "All Tools"], pageCount=12,
                   homeSelected=True, visible=[220, 126], size=[220, 126])
        footer = dict(appearance="light", top=45, visible=[220, 58], size=[220, 58])
        info = dict(frame=[980, 652], requested=[980, 652], contentLayoutRect=[980, 600],
                    png=[1960, 1304], backingScaleFactor=2, reached=True,
                    sections={"sidebar.layout": dict(narrow=True, shown=True, appearance="light"),
                              "sidebar.navigation": dict(nav), "sidebar.footer": dict(footer)})
        # A non-selected, later row is permitted to be offscreen. The fixed
        # endpoints are not. The row must be reachable when selected.
        PLAN.check_sidebar(info, selected=False, mode="light", shown=True)
        for change in (dict(visible=[220, 100]), dict(pageCount=11), dict(homeSelected=False),
                       dict(destinations=["Today"])):
            info["sections"]["sidebar.navigation"] = dict(nav, **change)
            with self.assertRaises(ValueError):
                PLAN.check_sidebar(info, selected=False, mode="light", shown=True)
        info["sections"]["sidebar.navigation"] = dict(nav, homeSelected=False)
        with self.assertRaises(ValueError):
            PLAN.check_sidebar(info, selected=True, mode="light", shown=True)
        row = dict(appearance="light", last=True, hittable=True, selected=True, nativeSelected=True,
                   rowHeight=28, visibleHeight=28, bottom=61)
        info["sections"]["sidebar.last"] = row
        PLAN.check_sidebar(info, selected=True, mode="light", shown=True)
        info["sections"]["sidebar.last"] = dict(row, nativeSelected=False)
        with self.assertRaises(ValueError):
            PLAN.check_sidebar(info, selected=True, mode="light", shown=True)

    def test_feedback_fixture_is_opt_in_and_uses_the_exact_minimum_in_both_appearances(self):
        plan = PLAN.plan({"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": "feedback-hud"})
        self.assertEqual(self.enumerate(plan),
                         [f"feedback-hud-{mode} 2 --aom-preview-hud --aom-preview-tab 3 "
                          f"--aom-preview-size 980x652 --aom-preview-activate" for mode in ("light", "dark")])
        self.assertFalse(any("feedback-hud" in row for row in self.enumerate(PLAN.plan({}))))

    def test_textedit_focus_is_a_dedicated_hosted_probe(self):
        plan = PLAN.plan({"SNAPSHOT_SCOPE": "smoke", "SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": "feedback-hud-textedit"})
        self.assertEqual(self.enumerate(plan),
                         ["feedback-hud-textedit-light 1 --aom-preview-hud-textedit --aom-preview-tab 3 "
                          "--aom-preview-size 980x652 --aom-preview-activate"])
        self.assertFalse(any("textedit" in row for row in self.enumerate(PLAN.plan({}))))

    def test_feedback_receipt_rejects_wrong_frame_focus_flags_or_a_different_panel_per_tick(self):
        with tempfile.TemporaryDirectory() as directory:
            out = Path(directory)
            main_file = out / "feedback-hud-dark-w0.json"
            hud_file = out / "feedback-hud-dark-w1.json"
            for file in (main_file, hud_file):
                file.with_suffix(".png").write_bytes(b"paired image")
            focus = dict.fromkeys(PLAN.HUD_FOCUS_TRUE, True)
            focus.update(otherWindowsBecameKey=0, mainResignations=0)
            main = dict(title="Window Tiling", frame=[980, 652], requested=[980, 652], contentLayoutRect=[980, 600],
                        reached=True, backingScaleFactor=1, png=[980, 652], hudFocus=focus)
            panel = dict.fromkeys(PLAN.HUD_PANEL_TRUE, True)
            panel.update(identifier="aom.transient.hud", appearance="dark", visibleCount=1, ownedCount=1, windowNumber=13)
            replay = dict(simulated=True, volumeTicks=10, windowIDs=[13] * 10, frameStable=True,
                          snapAttempts=20, snapPresentations=0)
            hud = dict(title="AOM Feedback", frame=[230, 42], backingScaleFactor=2, png=[460, 84],
                       hudPanel=panel, layout={"HUD Feedback": replay})
            def write():
                main_file.write_text(json.dumps(main))
                hud_file.write_text(json.dumps(hud))
            write()
            PLAN.check_hud(out, "dark")
            for source, field, bad in ((main, "frame", [980, 674]), (focus, "mainStillKey", False),
                                       (focus, "mainResignations", 1), (focus, "otherWindowsBecameKey", 1),
                                       (panel, "visibleCount", 2), (panel, "nonactivating", False),
                                       (panel, "ignoresMouse", False), (panel, "sharingNone", False),
                                       (panel, "appearance", "light"), (replay, "snapPresentations", 1),
                                       (replay, "windowIDs", [13] * 9 + [18])):
                old = source[field]
                source[field] = bad
                write()
                with self.assertRaises(ValueError):
                    PLAN.check_hud(out, "dark")
                source[field] = old
            write()
            hud_file.with_suffix(".png").unlink()
            with self.assertRaises(ValueError):
                PLAN.check_hud(out, "dark")

    def test_reject_unsafe_or_ambiguous_workflow_inputs(self):
        for env in [{"SNAPSHOT_EXTRAS": "launcher\ncount=0"}, {"SNAPSHOT_TABS": "1; exit"},
                    {"SNAPSHOT_SIZES": "980x652 ../../unsafe"}, {"SNAPSHOT_TABS": "0"},
                    {"SNAPSHOT_SCOPE": "changed", "SNAPSHOT_BASE": "--stat"},
                    {"SNAPSHOT_SCOPE": "changed", "SNAPSHOT_EXTRAS": "none"},
                    {"SNAPSHOT_TABS": "none", "SNAPSHOT_EXTRAS": "none"}]:
            with self.assertRaises(ValueError):
                PLAN.plan(env)


if __name__ == "__main__":
    unittest.main()
