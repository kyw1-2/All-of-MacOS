# AOM design — Line colours (since 7.34)

The durable visual decisions for All of MacOS. Read this before changing any UI; agents load it through
`AGENTS.md`. Ledgers with the reasoning behind each pass live in `docs/design-7.*.md`; this file is the
current rulebook. Where an older ledger disagrees, this file wins.

## The world

**Thesis.** AOM is a dozen Mac utilities in one place. Like a transit network, every tool owns a line colour, and
the colour is how you find your way: it starts on the tool's mark in the sidebar and runs into its page — the
page's top band, its title mark, and its sections as stations on the line. Workspace is the hub where every line
meets.

**Scene.** Mac power users at a desk, in daylight and in the evening, opening the main window to check or set up
something and leaving again. The app follows the system appearance; both are first-class.

**What the world lends** (Impeccable, Operate mode): type, palette, density and one signature move. Navigation,
toolbars and controls stay the system's: the sidebar keeps its material, controls are native, glass is only for
floating chrome. A grey screen with one accent colour is not restraint; it is the category default.

## Palette

| Role | Token | Use |
|---|---|---|
| Line colours | `AOMModule.<tool>.hue`, `AOMMainTab.identity.color` | the tool's sidebar mark, page band and rule, title mark, stations and rail, the tool's own data series |
| Hub | `AOMLine.colors(for: .home)` (every line) | Workspace's rule and rail |
| Ground | `AOMColor.canvas`, cards `AOMColor.surface` | pages and grouped content |
| Accent | `AOMColor.accent` (the person's) | primary actions, selection, switches |
| Status | `AOMColor.success/warning/danger`, text in `successText/warningText/dangerText` | state, always with a glyph or words; small text uses the `*Text` variants (4.5:1) |
| Display plate | `AOMDisplayPlate` ground (dark in both appearances) | an instrument page's master line (Audio's output control) |

Controls never take a line colour; the shell (marks, band, rail, stations) and data do.

## Type

- System fonts. SF Pro for text, SF Pro Rounded for figures (`AOMFont.metric`, `metricLarge`, `focusNumber`,
  `gaugeValue`).
- A page's title: `AOMFont.pageDisplay` (Large Title, 26 pt, bold), once per page, beside its line mark.
- Rows and sentences: Body 13 regular or medium; section titles semibold; metadata 11–12.
- Text styles, not fixed sizes: a `.system(size:)` that equals a macOS text style is written as that style.
- Nothing in a sentence is below 11 pt (`AOMFont.caption`).
- Headings are title style, as System Settings sets its groups: section titles, Settings groups and the launcher's
  headers ("Recent Searches", "Show the Bar When"); articles, conjunctions and short prepositions stay lower case
  inside a title. Row labels, descriptions and sentences stay sentence case.

## The signature move: the line

- `AOMLineBand`: a 4 pt rule in the line's colour across the top of the page and a tint of it fading into the
  canvas behind the title (the hub's rule is every line side by side).
- `AOMStation` and `AOMLineRail`: a titled `AOMSection` at the content column's leading edge is a station (a ring
  in the line colour), and a rail in the margin joins the stations from the first one down. Sections laid side by
  side draw no station in the gutter.
- Standard pages get all of it from `AOMPage`; pages with their own scroll view call `aomLineColumn(_:)` on the
  content column and `aomLineBand(_:)` behind the full-width frame (Workspace does).

## Page structures (archetypes)

Pages share the world, not a template. `AOMMainTab.archetype` names each page's structure.

| Archetype | Pages | Structure |
|---|---|---|
| Hub | Workspace | the launcher field first (Raycast, Linear), then what needs you and what runs, then recent work beside the quick actions (repeated runs are one line with a count and their times), then the tools |
| Board | Clipboard, Activity | content first: Clipboard is a board of cards whose headers wear the source app's colour (Paste); the list + detail view stays in the View menu. Activity opens on its chart and the event log under it; picking an hour (or ←/→ on the chart) narrows the log, Esc returns; totals fold away |
| Studio | Capture, Menu Bar | Capture: the selected capture on a dark mat (Fit or 100 %; a click zooms to that point; = or ⌘0 actual size, − or ⌘9 Fit, arrows look around, Esc fits) with a filmstrip under it, the Library one click away (CleanShot); after a delete the keyboard stays on the neighbour or the empty state's action. Menu Bar: the menu bar's map — its real order across the full width, each section bracketed and counted — over the three lanes, the selected icon's moves beside them, the other panes behind a Settings menu (Bartender, Ice) |
| Instrument | Audio, Focus, System Tools | the live state first: Audio's master line (output device, mute and volume set in place; Devices folds the equalizer, balance, effects and input) over a channel strip per app (SoundSource); Focus's session in front — the time left large, the phase in words and a symbol, the controls in one place — over today's band, which leaves unrecorded time empty (Timing); System Tools' live meter (processor, memory, disk) over the status strip |
| Flow | Automation, Folder Rules, Text Actions | list + editor; an automation row reads as its flow: the input, an arrow, the action (Shortcuts, BetterTouchTool), and a step moves between Then and Else or out of the If from its menu; a folder rule reads as a sentence with its results before the editor (Hazel); Text Actions opens on the preview stage |
| Form | Window Tiling, Files, Settings | grouped rows, as System Settings, after the page's object: Window Tiling's display map with its zone sets — on the empty display itself while there are none (advanced settings folded); Files' shelf and favourites (Relink… for a missing one); Settings' appearance samples in General, result groups named by their path ("General › Appearance") and Back to Results (Esc) |

Two windows outside the main one follow the same rules. The launcher (⌥Space) opens small on recent rows —
searches, the event about to start, clips, captures, files — and opens up as you type to the results with the
selected row's summary beside them; the footer says the verb and its target, the keys at the right; Return while
composing Korean only commits the text. The menu bar panel is the running session, the output and the pinned
actions, then one column of modules with their state.

## Rules the tests hold

`AllOfMacOSTests/DesignSystemRulesTests.swift`, `DesignSpecV2Tests.swift`, `DesignTokenHygieneTests.swift`:

- every page has a line and shows its mark; the sidebar draws solid coloured marks; `AOMPage` draws the band,
  rail and stations; Audio opens on its master line, then its channels; Workspace on the launcher field, with
  recent work before the tools; Capture's stage fits without upscaling and pans within the capture;
- no 10 pt secondary sentences; fixed sizes that equal a text style use the style;
- no emoji as icons; menus mark the current choice with the system checkmark (`Toggle`), not "✓" in the title;
- page headers read as phrases (no "A · B" strings, no "Word — fragment" labels);
- a dotted metadata line has three parts at most (`AOMMeta`, `aomMetaLine()`); lists and sentences use commas;
- no numeric `.system(size:)`: every size is a text style, and the few above Large Title live in `AOMDisplaySize`;
- captions ≤ 60 characters (longer help goes behind ⓘ, `AOMFootnote`); one token name per role;
- module hue only in the allow-listed files (shell, headers, status);
- section titles, Settings groups and launcher headers are title style; the event log folds runs under their days;
  an empty display outlines the zones a first set adds; Text Actions keeps its title above the stage; no "..." in
  an interface string; a section's detail moves under its title rather than being cut; the network figure names
  the interface's kind; Edit Snap Zones… and Show Drop Shelf are offered once (`AOM736SkillTests`); Caches is
  scanned and reviewed, never deleted in one step (`AOM736ScreensTests`).
- since 7.37 (`AOM737Tests`): Appearance is one Settings item (samples in a wide pane, a picker for the same key
  in a narrow one); the menu bar map takes the keyboard and the selected icon's panel hands it back; a Compare row
  carries − or + and reads its line numbers, kind and both sides; every overlay panel releases its showing when it
  closes; Workspace groups activity by what it opens; code 7.37 removed stays removed.

## Retired rules (and why)

- **"Never bold"** (7.30–7.33): it flattened every page into one weight. A page title is bold at Large Title size,
  as Music and the App Store set theirs, and macOS sets sheet titles bold.
- **Neutral sidebar glyphs** (7.30): the sidebar was the one place the tools' colours could guide the eye. System
  Settings draws its panes as coloured marks; AOM's line colours start there.
- **The mark only on Workspace** (7.23): every page shows its line's mark beside its title, as a station sign shows
  its line.

## Accessibility floor

Contrast 4.5:1 for text (`*Text` status colours on small text; `blueText` for blue numbers), Increase Contrast
variants for custom surfaces — the `*Text` colours darken further so they hold 4.5:1 on that mode's stronger tone
washes — Reduce Motion through `AOMMotion.resolve` and `aomAnimation`, VoiceOver labels on icon buttons,
decorative marks hidden. Under Increase Contrast the band tint weakens and the rail doubles in strength.
Colour is never the only cue: Compare Files marks a changed row − on the left and + on the right, and VoiceOver
reads its line numbers, its kind and both sides ("a blank line" is not "nothing"). Nothing is pointer-only: the
menu bar map takes Tab, ← →, Home and End, Space or Return and Esc, draws its cursor in the system's focus colour,
announces where it is, and gets the keyboard back after a move, a rename or Deselect.

## Rows

One settings row for every page: `AOMSettingRow` (30 pt, 38 with a description, 20 pt glyph, one indent rule,
small controls). Settings' `HubRowShell` only forwards to it; a switch row's title flips its switch through
`onLabelTap`. A description wraps to a second line before it truncates (`AOMSettingRowText.detailLines`), and so
does a section title (`AOMSectionTitleText.lines`); when a title, its detail and its button don't fit on one line,
the detail moves under the title and wraps (`AOMSectionTitleText.detailLines`).

## Content: empty, repeated, long

- **Empty** is an invitation, never a blank box or a strip of zeros: Window Tiling's map draws the display as a
  screen (menu bar, Dock) and, with no zones, offers the three starter sets on that display, outlining the one
  under the pointer; a
  section with nothing in it stays away until it has something (Focus's week and activity), so a page says "nothing
  yet" once; a control the Mac can't use isn't offered (no Wi-Fi switch without Wi-Fi hardware), never one that
  reads "None"; an empty section of the menu bar map says "Empty".
- **Repeated** entries fold: a run of the same input with the same result is one line with a count, and a log sits
  under its days ("Today", "Yesterday") with times only (Activity's event log, Workspace's recent activity).
  Lines fold by what they open — an automation's id, a capture's or a clip's — never by a title two things share.
- **Long** text that carries a reason wraps before it truncates (row descriptions, an audio strip's route error, a
  folder rule's sentence in its list: `AOMListRow(detailLines: 2)`); "…" and curly quotes, never "..." or straight
  quotes around a value in a sentence.
- **Data** wears the page's line colour (Activity's bars, Focus's week); the accent marks the chosen bar. A reading
  sits at the time it was measured, and a line breaks where nothing was measured (System Tools' processor line
  across a hidden page or sleep) instead of joining old readings to "now".
- The same choice is offered once: the starter zone sets show on the map's empty display while there are no zones, as chips after;
  Edit Snap Zones… sits beside the chosen display under the map (not in the map's toolbar, a tool card or a
  "Zones & Layouts" list as well); Show Drop Shelf is the Files header's button, not the shelf section's too.
- **Names** are the ones macOS and the page already use: the status strip names the connection by its
  interface's kind from SystemConfiguration ("Ethernet" on a Mac mini's en0, never "Wi-Fi" because it is en0),
  Capture says "Full Screen" as its button does, and a count says what it counts ("26 automation runs", not
  "26 automations ran").
- **Saved is not applied**: a value that isn't in effect says so. With App Audio off, Audio's strips draw a quiet
  fader and figure marked "Saved", and the route line names macOS's own path ("System output", "AirPlay by
  macOS"); on, it names AOM's ("Direct stream → HomePod", "Queued stream → HomePod"). Rows that wait for a switch
  dim inside their section; the title and the line saying why keep full contrast (Text Actions' Show the Bar When).
- **Panels follow the selection**: Files' inspector shows what was selected and folds while nothing is (Esc or
  Close Inspector clears it), so a first visit has the page's whole width.
- **Choices stay readable when space runs out**: a scope bar whose chips have become glyphs ends in a menu that
  names every choice (System Tools' Category); a page's toolbar holds its view choices and rare actions sit in the
  page (Activity's Reset Statistics under Totals), so the mode and period never drop into the overflow menu.
- **Actions show their targets first**: a cleanup lists what it would move, with sizes, before anything moves, and
  Cancel leaves it all (Free Up Space's Caches included; nothing deletes a cache permanently). What a scan couldn't
  read ("3 folders macOS keeps private weren't read") is said apart from "nothing found", beside the button that ran
  it.

## How a change is checked

Check a design pass against the agent design skills as well as this file: Anthropic's frontend-design (structure is
information, empty states invite, the generated-design tells), Vercel's Web Interface Guidelines (content handling,
headings, focus and motion) and UI UX Pro Max (`--stack swiftui`, `--domain ux`).

CI only (never build on the MacBook): `gh workflow run tests.yml --ref <branch>` for the suite, and
`gh workflow run ui-snapshots.yml --ref <branch>` for 84 light and dark screenshots of every page, the launcher,
the menu bar panel and the tool windows. Compare them side by side with the previous release's set before
calling a design change done. Each main-window picture has a `<name>-wN.json` beside it: the size asked for, the
window's frame and content rect in points, the scale and the PNG's pixels. A size the window didn't reach is listed
in `unverified.txt`, never passed as checked (7.36's "1320×860" pictures were 1024×674), and the 1320 pt
Automation and Folder Rules shots fail unless their list, detail and inspector are on screen (`failures.txt`).

The design review board is generated, never edited: `docs/design-board.json` holds each screen's status
(`implemented`, `verified`, `partial` with what is missing, `unstarted`); `python3 scripts/build-design-board.py
import <snapshot dir>` takes a CI snapshot set as the screens' "after" images, `build` writes
`docs/design-board.html`, and `table` prints the ledger's status table. The `AOM design board` workflow checks it.
