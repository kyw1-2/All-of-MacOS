# AOM 7.34 — Line colours: a redesign, not another rules pass

Request (2026-12-01): "there is almost no change from the previous release". An outside review of the MacBook found
the cause in the work itself: 7.30–7.33 tightened rules (tokens, bold, captions, icons) on an unchanged layout,
and the rules themselves (neutral marks, never bold, one card template) kept every page grey and alike. This pass
replaces the visual world and gives the main pages different structures. The rulebook is now `DESIGN.md`.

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
| Workspace | status line, then cards | the hub: every line's colour in its rule and rail, and a full-width launcher field first (Raycast, Linear) |
| Clipboard | list + detail (Mail) | a board of cards by default whose headers wear the source app's colour (Paste); list + detail in the View menu |
| Audio | header, then the devices card | a dark display plate first: output device, output volume, apps playing (green light), app audio on/off |
| Automation | rows with a "trigger → action · when" string | rows that read as flows: an input chip, an arrow, an action chip, then where and when |

Retired rules and the reasons are in `DESIGN.md` (never bold; neutral sidebar; the mark only on Workspace).

## 5. Evidence

Before: CI snapshots of 7.33.0 (run 46634764177). After: CI snapshots of this branch. Side-by-side pairs for
Workspace, Clipboard, Audio, Automation, Capture, System Tools and Text Actions are attached to the release report.

## 6. Not done (next passes)

- Studio pages (Capture, Menu Bar) keep their 7.33 structures under the new world; Menu Bar's large menu bar
  replica (Bartender, Ice) is the next structural change.
- Activity as a timeline (Timing), Focus around the running session (Session), Window Tiling as a placement
  simulator (Moom).
- The launcher and the menu bar panel keep their own craft surfaces.
