# AOM 7.34 — Line colours: a redesign, not another rules pass

Request (2026-12-01): "there is almost no change from the previous release". An outside review of the MacBook found
the cause in the work itself: 7.30–7.33 tightened rules (tokens, bold, captions, icons) on an unchanged layout,
and the rules themselves (neutral marks, never bold, one card template) kept every page grey and alike. This pass
replaces the visual world and gives the main pages different structures. The rulebook is now `DESIGN.md`.

```text
무엇을: 규칙 다듬기 대신 화면 구조를 바꿨다 — 도구별 노선 색, Workspace·Capture·Clipboard·Audio·Automation 본문 교체.
왜: 7.30–7.33은 같은 회색 카드 배치에 규칙만 더해 화면이 거의 그대로였다(외부 리뷰).
결과: 16개 화면 중 구현 4(Workspace, Capture, Clipboard, Audio) / 부분 1(Automation) / 미착수 11.
남은 것: Menu Bar 지도, Activity 타임라인, Focus, Automation 분기 편집기, 실기기 창 확인(§8).
증거: CI 테스트·스냅샷 82장(run 46652386019), 7.33.0 대비 전후 쌍 10장, 클립보드 사고 기록(§9).
```

## 1. Why 7.30–7.33 changed so little (checked)

- **The rules were the problem.** `docs/design-7.32.md` §1 already listed it: every page was a grey canvas, white
  cards, and icon + title + subtitle + switch rows; colour had been taken out almost everywhere (7.30), and
  `DesignSystemRulesTests` then enforced "never bold". Later passes polished that look instead of replacing it.
- **Archetypes were a width.** `AOMPageArchetype` (board, studio, instrument, flow, form) only set each page's
  maximum width; every page still used the same header and card template.
- **Success was measured in rules,** not in screenshots: tests passing and strings checked, while the screen stayed
  the same.
- **Release lag.** The review saw 7.32.2 running while 7.33.0 was in the source; it had been checked before 7.33.0
  was installed (21:00 KST). Installed and running were both 7.33.0 (`0ca0c41`) when this pass started.

## 2. Tools (installed 2026-12-01, each audited first)

| Tool | How | Scope | Note |
|---|---|---|---|
| UI UX Pro Max 2.15.0 | Claude plugin | user | skills only; local CSV search scripts, no network |
| Impeccable 4.12.1 | `SKILL.md` + 46 reference files copied to `~/.claude/skills/impeccable` | user | **its hooks were not installed**: they run `scripts/impeccable` (a launcher that downloads and runs an engine) on every edit and at session end |
| SwiftUI Expert 5.3.0 (AvdLee) | Claude plugin | user | skills only |
| Apple Skills (rshankras) | Claude plugin | this project only (local) | 165 skills; kept out of every other session's context (wiki ADR-047) |
| SwiftUI Design Skill (wholiver) | `SKILL.md` in `~/.claude/skills` | user | one file |
| Figma MCP | already present (synced design plugin) | — | not needed for this pass |
| Pen.dev, Sosumi | not installed | — | Pen.dev needs its app and an account; Apple's docs were not the bottleneck |

Impeccable's process ran without its launcher (concept roll, decision page and comp generation need it), so the
directions were sketched as HTML and judged against its Operate-mode rules: the world lends type, palette, density
and one signature move, never navigation or controls; "a grey screen with one accent colour is the category
default without the category's polish, not restraint".

## 3. Directions (`docs/design-7.34/mockups.html`)

| Direction | World | Verdict |
|---|---|---|
| **A · Line colours** | transit wayfinding: each tool a line colour, sections as stations | **chosen** |
| B · Graphite and signal | Braun / Teenage Engineering: graphite sidebar, display plate, signal colours | its display plate kept for instrument pages; its painted sidebar fights macOS's sidebar material (OpenAI `liquid-glass`, hig42) |
| C · Swiss grid | white ground, black rules, colour blocks, oversized type | its bold display title kept; as a whole it reads as a poster on a working screen |

## 4. What changed

| Where | Before (7.33) | After (7.34) |
|---|---|---|
| Sidebar | accent-tinted outline glyphs | solid squircle marks in each tool's line colour (System Settings) |
| Every standard page | grey canvas, 22 pt rounded semibold status line | the line's 4 pt rule and tinted band on top, the line mark beside a **26 pt bold** title, titled sections as stations on a rail in the margin |
| Workspace | status line, then cards | the hub: every line's colour in its rule and rail, a full-width launcher field first (Raycast, Linear), then recent activity (⅔) beside quick actions (⅓) before the tools; the rail keeps Today and This Mac |
| Clipboard | list + detail (Mail) | a board of cards by default whose headers wear the source app's colour (Paste); list + detail in the View menu |
| Audio | header, then the devices card | a dark master line that sets the output device, mute and volume in place, with apps playing (green light) and a Devices fold (Magic Boost, equalizer, balance, HomePod effects, input); right under it a channel strip per app with fader, level and Mute (SoundSource); Rows when fewer than three strips fit |
| Capture | a gallery of cards | the selected capture on a dark mat: Fit or 100 % (a click zooms to that point, drag pans), its name, size, Copy and Edit; a filmstrip of the others (←/→, Return edits, drag a frame into the Finder); the Library one click away (CleanShot) |
| Automation | rows with a "trigger → action · when" string | rows that read as flows: an input chip, an arrow, an action chip, then where and when |

Retired rules and the reasons are in `DESIGN.md` (never bold; neutral sidebar; the mark only on Workspace).

## 5. Evidence

Before: CI snapshots of 7.33.0 (run 46634764177). After: run 46652386019 (`a0efd72`, 82 PNGs). Side-by-side pairs
at 980×600, light and dark, for Workspace, Automation, Capture, Clipboard and Audio went with the release report.
The CI display is 1024×768, so the "1320×860" set is clamped to 1024×674; wide layouts (Workspace's ⅔ + ⅓ row from
760 pt of content) are checked in the real window.

## 6. Not done

The screen-by-screen status and what each needs next is §8 (one place, not two).

## 7. Review follow-up (2026-12-01, evening)

An outside review of the first 7.34 build (Clipboard judged the strongest page) asked for:

| Finding | Done |
|---|---|
| Capture: Studio's arrow keys read `entries[0]` when a search shows no capture | `handleKey` ignores keys when nothing is listed (test) |
| Capture: the filmstrip had no Finder drag export (the Library's cards do) | frames use `CaptureItemActions.dragProvider`; single and double click without the double-tap delay |
| Capture: Fit ↔ actual pixels 100 %, click a point to zoom there, drag to pan | `CaptureStageCanvas` + pure `CaptureStageGeometry` (fit never upscales; pan stays inside the capture; tests) and a Fit/100% control beside Copy and Edit |
| Audio: the plate repeated the devices card and pushed the channels to 2 visible | the plate is the output control (device, mute, volume); Devices folds the rest; the channels follow at once; fader 140 pt so the strips' Mute shows at 980×600 |
| Workspace: the first screen was still suggestions and tools | recent activity and quick actions come before the tools |

Acceptance asked for Audio: "open the window and, without scrolling, lower Safari and mute Zoom". Checked on the CI
snapshot set at the window's smallest size (see §5); the real-window check on the MacBook follows the install.

## 8. The sixteen screens (spec §7 hand-over format)

`docs/AOM-7.33-Redesign-Spec-KO.md` counts the redesign done only when all sixteen pass. Status after 7.34.0:

| # | Screen | Body replaced → blocks moved | First action → result | Narrow, keyboard, exceptions | Verdict |
|---|---|---|---|---|---|
| 01 | Workspace | status + tool cards → launcher field, attention, running, recent activity ⅔ + quick actions ⅓, then tools; rail Today / This Mac | type in the launcher field; reopen a recent item | stacked under 760 pt; launcher ⌘-shortcut | implemented; real-window check pending |
| 02 | Automation | rows with a "trigger → action" string → flow chips (input → action, then where and when) | edit a rule from its row | — | partial: the spec's branch editor is not built |
| 03 | Window Tiling | — | — | — | not started (line colour only) |
| 04 | Capture | gallery grid → selected capture on a mat + filmstrip; the grid is the Library | ←/→ then Return edits; drag a frame out; click to 100 % | stage + filmstrip at 980×600; missing file notice with Show Folder; empty search ignores keys | implemented |
| 05 | Clipboard | list + detail → board of cards with the source app's colour; list in the View menu | pick a card, paste | shelf shows "Pinboards locked" while the Keychain waits | implemented |
| 06 | Audio | header + devices card → master control line, Devices fold, channel strips | drag an app's fader; Mute | Rows under three strips' width; output mute and volume on the line | implemented; real-window check pending |
| 07 | System Tools | — | — | — | not started (7.32 gauges kept) |
| 08 | Activity | — | — | — | not started |
| 09 | Folder Rules | — | — | — | not started |
| 10 | Text Actions | — | — | — | not started |
| 11 | Files | — | — | — | not started |
| 12 | Focus | — | — | — | not started |
| 13 | Menu Bar | — | — | — | not started (next structural change) |
| 14 | Settings | — | — | — | not started |
| 15 | Launcher | — | — | — | not started |
| 16 | Menu Bar Panel | — | — | — | not started |

## 9. Incident: clipboard pinboards unloaded after updates

Self-signed builds have no Team ID, so the Keychain treats each build as a new app and asks again before AOM can
read the clipboard history's key. Installed while the Mac was in dark wake, the prompt could not be shown
(`-25337`), AOM's minute of retries ran out, and the history with its pinboards stayed unloaded for the whole run
(nothing on disk changed; copies made in unapproved runs were held in memory only). 7.34.0 asks again on wake,
screen unlock, session switch and when the clipboard opens, and the shelf says "Pinboards locked". Full record: the
wiki's `02-Operations/Incident-Ledger.md`, 2026-12-01.
