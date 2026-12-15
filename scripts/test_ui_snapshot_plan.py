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

    def test_full_is_still_the_default(self):
        plan = PLAN.plan({})
        self.assertEqual(plan["count"], 76)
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
                          "--aom-preview-menu-live --aom-preview-activate", rows)
            for state, flag in [("selection", "menu-selection"), ("customize", "menubar-tab aomMenu")]:
                self.assertIn(f"menu-{state}-{mode} 1 --aom-preview-tab 13 --aom-preview-size 980x652 "
                              f"--aom-preview-menubar-sample --aom-preview-{flag} --aom-preview-activate", rows)

    def test_layout_receipt_rejects_a_clipped_or_missing_first_icon(self):
        ids = [str(n) for n in range(18)]
        frames = {key: [10 + (i % 6) * 85, 5 + (i // 6) * 30, 70, 25] for i, key in enumerate(ids)}
        info = {"menuBarSample": dict(shown=ids[:9], hidden=ids[9:15], alwaysHidden=ids[15:]),
                "layout": {"Menu Bar": {"laneSize": [550, 95], "names": True, "selected": ids[0]},
                           "Menu Bar Lanes": frames}, "contentLayoutRect": [980, 600]}
        MENU.check_lanes(info, selection=True)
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
            "AllOfMacOS/Views/MainShell.swift", "AllOfMacOS/Views/Launcher/QuickCommandPalette.swift"])
        self.assertEqual((mixed["scope"], len(self.enumerate(mixed))), ("full-fallback", 82))

    def test_change_union_and_inspectors(self):
        plan = PLAN.plan({"SNAPSHOT_SCOPE": "changed"}, lambda _: [
            "AllOfMacOS/Views/Files/FileCompareView.swift", "AllOfMacOS/Views/AutomationRows.swift",
            "AllOfMacOS/Views/MenuBar/MenuBarLayoutEditor.swift", "docs/readme.md"])
        self.assertEqual(plan["tabs"], "2 11 13")
        self.assertEqual(plan["extras"], "menubarpanel automation-inspector files-inspector tool-compare")
        self.assertEqual(len(self.enumerate(plan)), 20)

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
        self.assertEqual(len(self.enumerate(legacy)), 28)
        tabs_only = PLAN.plan({"SNAPSHOT_EXTRAS": "none", "SNAPSHOT_TABS": "4 4"})
        self.assertEqual(len(self.enumerate(tabs_only)), 4)

    def test_shared_changes_and_unavailable_baselines_preserve_full_checks(self):
        for paths in [None, ["AllOfMacOS/Views/AOMTokens.swift"], ["Package.swift"], ["unknown/path"],
                      ["AllOfMacOS/Views/Files/FilesPage.swift", "AllOfMacOS/Views/MainWindow.swift"]]:
            plan = PLAN.plan({"SNAPSHOT_SCOPE": "changed"}, lambda _: paths)
            self.assertEqual((plan["scope"], plan["count"]), ("full-fallback", 76))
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
