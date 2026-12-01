# AOM 7.32 — Character: less generated, less stiff

Request (2026-11-30): reflect every app design spec on Oracle and the specs of well-known commercial apps (Exa) so
AOM loses its "AI look" and the monotonous, stiff feel.

Sources:
- **Oracle**: about 60 AOM design/UI documents and 22 report files inventoried, about 40 read in full or by section
  (`/home/ubuntu/aom-7.21.0/docs/*`, `/data/work/aom-7.29.2/docs/*`, `/data/work/rea/aom-ux-20261117/report/*`,
  `/home/ubuntu/aom-killer-20261126/report/*`, bundle design notes under `/data/re/`). The extracts stay off this
  public repository (they quote third-party material).
- **Exa**: 157 URLs (6 fetched in full, the rest read as search extracts): AI-generated UI critiques, Linear,
  Raycast, Things 3, Rogue Amoeba (SoundSource 6, Audio Hijack 4), iStat Menus 7, CleanShot X, Bartender, Loop,
  Moom, Timing, Fantastical, Craft, Panic, settings-page teardowns, dashboard guides. Only the findings and the
  URLs that support a change are cited here.

## 1. Diagnosis (13 pages on one contact sheet, 7.30)

- Every page is the same skeleton: grey canvas, white cards, rows of icon + title + subtitle + switch.
- Headlines repeat one sentence shape ("Window Tiling is off", "App audio is off", "Text Actions is off", "Files is
  off").
- Almost no colour but the switches' blue; 7.30's neutral pass made the monotony more visible.
- Only Capture (thumbnails), Window Tiling (display), Activity (chart) and Focus (timer) show their subject.
- The AI-look tells the research lists, as they appear in AOM: middle-dot meta strings (370 literals, "15 items · 2
  pinboards · 10 pinned"), an icon on every row, one card style everywhere, a hairline between every row, no type
  opinion, no subject-specific visual.
- The 7.22 ledger planned page archetypes (Board, Studio, Instrument, Flow, Form); `AOMPageArchetype` only set a width.

The two source sets pull in different directions. Oracle's own specs ask for restraint (system chrome, colour only to
mark a tool, ≤ 8 coloured marks per view, no tinted cards, hierarchy by weight), and taken to the limit that produced
the grey sameness. The same specs name a signature per page that was never drawn (System Tools as an instrument,
Clipboard as a board). Exa's sources say the cure for the generated look is the subject itself: real data, a type
opinion, fewer template signs. 7.32 keeps the chrome quiet and puts the character in the content.

## 2. What changed

| Change | Sources |
|---|---|
| **A type opinion**: the page's focal line, Workspace's title and every figure (metrics, gauge values, focal numbers) are set in SF Pro Rounded (the system's own second design, as in Reminders' list titles and Fitness); body text stays SF Pro; weight, never bold. | Exa: "mean-of-corpus typography" as the first AI tell (mania.design, superdesign.dev, laithjunaidy.com); Craft's four system font designs; Notion Calendar's display-scale contrast. Oracle: one 22 pt focal title per page, hierarchy by weight (`design-4.0-slim.md`, `design-7.30.md`) |
| **Workspace tiles show their week**: Automation (runs), Capture (captures) and Clipboard (copies) draw the last 7 days as a line in the tool's hue with an end dot, from real history; a quiet week is a faint flat line. Figures in rounded numerals | Exa: a sparkline beside each KPI, endpoint dot, wide and short (intelligentgraphicandcode.com); Timing's day timeline; Fantastical's heat map. Oracle: hue marks which tool, at most a handful of coloured marks per view (`design-overhaul-plan-20261116.md` 4-D) |
| **System Tools reads as an instrument**: Processor, Memory and Startup Disk as rings with rounded values, and the processor's last minute as a line, before the figures strip. Memory takes macOS's pressure colour, not its fill. The page's archetype is Instrument | Oracle: killer report §5.4 (three gauges, a 60 s sparkline, then the list), killer §5.3 archetypes. Exa: iStat Menus 7 history graphs, Audio Hijack's on-face meters, bright colour only for live |
| **Phrases instead of middle-dot meta** on page headers and summaries: "15 items, 2 pinboards, and 10 pinned"; tile status lines read "3 on, last ran 2 min ago" (`AOMMeta.phrase`, `ListFormatter`) | Exa: Anthropic's frontend-design skill names middle-dot meta strings and template chrome as tells; Oracle writing rules (`design-3.4.0.md` b.13) |
| **Structure felt, not seen**: row dividers at half the system separator, full strength with Increase Contrast | Linear 2026 ("structure should be felt not seen", fewer and softer separators); Oracle `design-overhaul-20261024.md` |
| **Archetypes follow the reports**: Clipboard is a Board (Oracle `1.1.2-paste-cleanshot-uiux.md`), System Tools an Instrument (killer §5.4) | Oracle |

Kept from 7.30: the neutral chrome, the system-accent sidebar, the tool-window scaffold, colour only with meaning.

## 3. Not done in 7.32 (next passes, in order)

1. ~~Audio as a SoundSource-style ControlBoard with on-face level meters~~ — done in 7.32.1 (§5). The per-app levels
   already existed (the taps publish a peak through an atomic; the page meters at 10 Hz while visible), and so did
   timed mute (30 s / 1 min / 2 min, in each row's menu).
2. ~~Automation's three panes~~ — already in the code since 7.17 (D12: list | When→Then | step inspector with width
   thresholds and hysteresis); the third pane opens on an explicit step selection, which the snapshots never made.
   7.32.1 adds `--aom-preview-step-inspector` and an `automation-inspector-*` snapshot.
3. Fewer decorative row icons on settings pages (NN/g, Linear 2026): needs a per-page call, since some icons carry
   meaning (Text Actions' list shows the bar's own icons).
4. Live previews of choices in Settings (Appearance as small previews; Docktor, settings teardowns).
5. The remaining middle-dot strings in rows and the launcher (row details, where they are the platform's meta form).
6. Motion event table enforcement (`withAnimation` count) and density tiers (open since 7.30).

## 4. Build time and code size (2026-11-30)

Measured on GitHub's runners before changing anything:

| What | Minutes |
|---|---|
| Tests with a warm cache (build + 862 tests) | 4.6–7.7 of a 5.5–8 min job |
| `tests.yml -f package=true` (adds the release build and DMG) | +21.4 |
| Release workflow: tests ∥ signed release build | 5.4 ∥ 17.4 (16.8 of it `swift build -c release`) |
| UI snapshots (80 windows, one runner) | ~25 |
| Waiting for a runner while snapshots and tests overlap | up to 25 |

Changes:
- **Process**: checks run without `package=true`; the release build happens once, in the release workflow (about
  21 min saved per check).
- **Snapshots**: one runner per appearance (`ui-snapshots.yml` matrix; artifacts `aom-ui-snapshots-light/-dark`).
- **`code-health.yml`** (on `[health]`): a clean debug build that lists every function or expression taking ≥ 150 ms
  to type-check, and a Periphery scan of our own indexed build.
- **Type-check hotspots** (the whole-module release build type-checks in one process, so they add up there): 46
  `cond ? [.isSelected, .isButton] : .isButton` traits → `AccessibilityTraits.aomSelected/aomIf`; weather unit
  conversion 4.9 s, the menu bar editor's icon 4.4 s, EQ headroom 1.0 s, the gesture preview 1.4 s (now data:
  `GesturePreviewKind.of`, 110 gestures → 55 entries, −91 lines). Measured again: the type-check time over the
  threshold fell from 52.6 s to 32.0 s (−39 %), and 35.8 s on a second run of the same code (−32 %). Runner speed
  varies: a third run of the same code measured 11.6 s, so compare runs side by side, not across days.
- **Dead code**: all 2,565 private functions are called in their own files (earlier passes removed the rest).
  Periphery 3.8 on our indexed debug build (tests excluded) reports 510 items: 160 assign-only properties (kept: some
  exist to hold an object, such as the single-instance lease), 32 unused parameters (kept), and 318 unused
  declarations. 125 unused functions are named in tests (helpers kept for their tests, left for a separate pass); 10
  unused initializers were kept (their labels appear in tests or the hardware helper). A first removal of 29
  functions and 10 static values failed to compile on CI: 27 of them have live call sites Periphery's index missed
  (`validatedExtension`, `scopeLabel`, `ClipboardIntelligence`'s `barrier`, `runBiquad`, …). They were restored, and
  only declarations whose names no longer appear anywhere in the app or the tests were kept removed: 12 (unused
  tokens, `isBinaryImageType` left over from 7.31's classifier key, `appendHorizontal`, `colorNames`,
  `isMicrophoneInUse`, `emptyRowGlyph`). Periphery's list is a lead, not a verdict, with this toolchain.

Size: the app is 212.6k lines, of which 24.5k comments and 16.2k blank lines (about 172k lines of code).

## 5. 7.32.1 — on-face audio meters

- **Each app's live level runs inside its own volume track** (`AppAudioOnFaceMeter`): a 2 pt bar along the filled part
  of the track, as long as the level; green while live, red from −0.7 dBFS (0.92); hidden while the app is muted. It
  replaces the separate segmented meter under the app's name on the Audio page (the menu bar mixer keeps it). Only
  the meter view follows the 10 Hz updates. Sources: Audio Hijack 4's on-face meters and "bright colour only for
  live" (Rogue Amoeba, *The Design of Audio Hijack 4*), SoundSource 6 (*Design stories*), Oracle `design-6.0-calm.md`
  (peak meters in the fixed-column mixer).
- The ledger's "next passes" list had drifted again: Automation's three panes and Audio's timed mute were already
  built. Checked in code before building anything.

## 6. 7.32.2 — why the release build went from 17 to 28 minutes

The signed release's `swift build -c release` took 902 s for 7.29.2 and 1,499 s for 7.32.1 on the same runner image
(xcode-27-arm64 20261123.0387.2, three cores). Measured on CI, with the compiler's statistics
(`.github/workflows/release-timing.yml`, `[reltiming]`):

| Run | What | Compiler wall time | SIL optimisation |
|---|---|---|---|
| 46556446219 | 7.29.2's base and four later commits, side by side | 1,476–1,760 s | 758–788 s in every build |
| 46561555428 | HEAD, base | **660 s** | 327 s |
| 46561555428 | HEAD, the same build again | 1,823 s | 786 s |

- **Not a code regression**: 7.29.2's own code compiles as slowly as 7.32.1's on today's runners, and the same
  commit took 660 s on one runner and 1,823 s on another in the same run. GitHub's hosted runners vary by about 2.5×;
  the 902 s release ran on a fast one. `release.yml` now prints the runner's CPU model and memory.
- **Where the time goes**: SIL optimisation is half of every build. `-sil-print-pass-time` (pass runs of 2 ms or more:
  24,581 runs, 373 s) shows no hot spot to fix: the 300 costliest functions add up to 81 s, and whole-module passes
  (dead-function elimination 69 s, loadable-address lowering 35 s, ownership lowering 18 s, stack protection 16 s)
  grow with the module's size. The largest single entry, 7.7 s on the four-element `fingertips` table, is a
  module-wide analysis billed to the first function that asked for it.
- **Flags**: SwiftPM already passes `-num-threads 3` for code generation. `-gline-tables-only` does not apply (its
  build system adds its own `-g` after `-Xswiftc` flags; binary and dSYM unchanged), and dsymutil takes 5–12 s anyway.
- **Changed**: `build-and-sign.sh` builds the helper tools (ScriptRunner XPC, hardware helper, WebP codec, the three
  annotation extensions) in the background during the app's compile — about 100 s that ran after it.
- **The remaining lever** is structural: one 172k-line module is optimised on one core. Splitting it into a few
  modules would let SwiftPM optimise them in parallel; that is a project of its own (every cross-module use needs
  `public`/`package` access), not a release fix.

## 7. 7.32.2 — design-system audit, applied

A read-only audit of the token families, raw values and duplicate components (17 families, about 300 members;
grep counts, then each finding checked in code before changing it). Three of its "dead" tokens were alive
(`AOMMotion.crossfade` is what `resolve` returns under Reduce Motion; `AOMSpace.xs`/`.l` had one use each), so every
removal below was checked by name in the app and the tests.

One name per role (no visual change):
- **Alias layers gone**: `AOMTheme` (17 members, 47 uses) and `AOMType` (4, 6) folded into `AOMColor` and `AOMFont`;
  the four values only `AOMTheme` had (`divider`, the indigo/purple/orange category hues, `onAccent`) moved into
  `AOMColor`.
- **Font synonyms**: `bodyEmphasis` → `headline` (both body medium, 34 uses), `heroSentence` → `pageStatus` (both
  body semibold status sentences), `token` → `callout`.
- **Craft copies**: the launcher's `AOMCraftColor.canvas`/`.surface` were copies of `AOMColor.canvas`/`.surface`
  (the card now also takes the Increase Contrast surface), `AOMCraftRadius.card` of `AOMRadius.card`; the craft
  colours are made with the one dynamic-colour helper, `Color.aomDynamic`.
- **Row control widths**: `AOMEditorSize.valueLabel/rowSlider/rowField` were copies of
  `AOMRowControlMetrics.valueWidth/sliderWidth/fieldWidth`.
- **Components**: `KeycapBadge` (a wrapper of `AOMKeycap`) and the Files dialog's private copy of the row button
  (`FilesRowButtonStyle`) removed; `AOMRowButtonStyle` no longer shows a hover fill on a disabled row.
- **Dead tokens**: `AOMSpace.dropZone/xs/s/m/l`, `AOMSize.modeButton`, `AOMRadius.tile`, `AOMIcon.statusBadge`,
  `AOMMotion.success/drag` with their curves, and the unused `AOMMotionToken` cases.

Type rules AOMFont states, now held (visible, small):
- **Never bold**: SwiftUI's `.headline` is 13 pt *bold* on macOS; 17 titles used it. Sheet and window titles →
  `AOMFont.title`, section and panel titles → `.section` (semibold), names beside an icon → `.headline` (medium).
  The menu bar setup guide's three 22 pt bold titles → `AOMFont.focus`.
- **Nothing in a sentence below 11 pt**: 42 secondary sentences at SwiftUI's `.caption`/`.caption2` (10 pt) in
  Settings, System Tools, diagnostics, the scratchpad and the menu bar shelf → `AOMFont.caption` (11 pt), with
  `AOMColor.textSecondary`, and the orange warnings in text → `AOMColor.warningText` (4.5:1).
- `DesignSystemRulesTests` checks both rules over every view source, and that the removed aliases stay removed.
- The 10 pt sentences had also escaped the 60-character caption rule (design spec v2), which only reads
  `AOMFont.caption`: 14 of them ran 70–232 characters. Each is now one short line; nine keep their full text
  behind ⓘ (`AOMFootnote`), five were simply shortened.

Left for a later pass (visible changes that need a snapshot review): Settings' `HubRowShell` rows onto
`AOMSettingRow` (dividers and spacing differ); the launcher's `AOMCraftKeycap` onto `AOMKeycap` (its ink is tuned
for glass); one hover-fill modifier for both surfaces; 210 raw `.font(.system(size:))` in the launcher and menu bar
craft views (they need 3–4 more `AOMFont` sizes first); 128 raw `.secondary` foregrounds (on glass the hierarchical
style is vibrant, a fixed colour is not, so not a blind replace).
