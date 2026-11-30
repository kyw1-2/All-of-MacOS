# AOM 7.30 — design spec v2 (hierarchy, colour, copy)

Input: an outside static review of the 7.29.1 tree ("why AOM looks generated"), pasted 2026-11-30. Every number
was measured again on 720262e before changing anything.

## 1. The review's claims, measured

| Claim | Measured | Verdict |
|---|---|---|
| `AOMFont.pageTitle` used once, so the title ramp is dead | 1 reference — but `AOMPageHeader.headerText` drew every page's sentence in `heroTitle` (18 pt), so pages did have an 18 pt line | **Partly wrong**: the ramp was used through one component; the real gap was 18 pt vs 22 pt, and no focal element in tool windows |
| `caption` 421 / `body` 147 | 421 / 147 | Right |
| The four 7.29 windows use no `AOMSectionCard` / `AOMFont` / `AOMSpace` | 0 / 0 / 0 in Archives, Convert Media, Compare Files, 2FA Codes, each with `.padding(16)` and system fonts | Right |
| Brand gradient #544EE3 → #D93F96 | `AOMBrand.start/end`, on Workspace's mark, the window's radial light and launcher AI/send rows | Right |
| 59 UI sentences over 90 characters | 121 string literals over 90 characters in Views (all kinds); 27 caption sentences over 60 | Right in kind |
| Hygiene test checks 5 files with 4 regexes | `DesignTokenHygieneTests`: 5 files, 4 rules | Right |
| Taglines on navigation ("Sessions without distraction") | `AOMMainTab.tagline` is defined but no view shows it | Already gone |

## 2. Done in 7.30

- **Tool windows** (`AOMToolScaffold`, `AOMToolListCard`, `AOMSourceWell`, `AOMToolStatusLine`): one layout for
  Archives, Convert Media, Compare Files and 2FA Codes — a bar with the sources and one primary action, one focal
  line at Title 22 pt (the archive's name with its size; "4 sounds → M4A"; "−3 +2" lines; the top account's code at
  28 pt monospaced), the work in a section card with an empty state, a status line. Help moved into ⓘ.
- **Hierarchy**: the page header's sentence is `AOMFont.focus` (Title, 22 pt) instead of 18 pt — one large element
  per page.
- **Colour**: the brand gradient is the app icon's only (Workspace's mark is graphite; no brand light on the window;
  launcher AI/send rows use the system accent). Marks are neutral (`AOMAppIcon(colored: false)`) everywhere except
  the page header's hero mark and status (notices, live recording, HUD tones). The sidebar shows neutral glyphs.
  Empty states are a neutral glyph.
- **Copy**: the 26 caption sentences over 60 characters became `AOMFootnote` — a short line with the full text
  behind ⓘ.
- **Enforcement** (`DesignSpecV2Tests`): tool windows must use the scaffold, no literal padding/spacing, no system
  fonts or raw colours, no inset lists, no secondary text over 60 characters; no caption sentence over 60
  characters in any view; brand colours only in `AOMIdentity.swift`; coloured marks only in the header/status files;
  the page header keeps the 22 pt focal font.
- **Snapshots**: `scripts/ui-snapshot-matrix.sh` renders the four tool windows with sample files
  (`--aom-preview-file-tool archives:|convert:|compare:|twofactor:sample`; 2FA uses in-memory sample accounts, never
  the keychain).

## 3. Not done (named, not dropped)

- **Halving `caption` (421)**: not done as a count. The count measures tokens, not noise; 26 long caption sentences
  were removed from view instead. A per-page review of what each 11 pt line says is the next step.
- **Density tiers 26/34/48 per page type** and **"no two tiers on one screen"**: needs a per-page pass with
  snapshots; not started.
- **Motion (one spring, interruptible, no content fades)**: not audited.
- **"No card inside a List"** as a test: a regex can't see nesting reliably; left to the snapshot review.
- **Screenshot review (8 points)**: the CI snapshots of this branch are the first input.

## 4. Code review of 919cf1c/ffad65d (before release)

An outside code-only review (no build) found no rule violations and five points; each checked against the code and
the CI snapshots.

| # | Point | Checked | Fix |
|---|---|---|---|
| 1 | `AOMSourceWell` has the default bezel | **Confirmed** in the snapshots: in dark mode the two wells were grey push buttons | `.plain`, surface fill, hairline, hover, a ⌃⌄ glyph, one accessibility label |
| 2 | Compare's `LazyVStack` may not scroll to a change thousands of rows down; `Array(enumerated())` copies every row per update | Copy confirmed; the far scroll unverified | a `List` by index (rows made on demand, `scrollTo` reaches any row) |
| 3 | An empty status line still draws its divider | Confirmed (2FA, a new Convert window) | `showsStatus`: drawn only while there is something to say |
| 4 | `AOMFont.heroTitle` and `isBrand` are dead | Confirmed (0 and test-only) | both removed, and the brand pair `AOMBrand.start/end/gradient` with them; Settings' AI row takes the accent |
| 5 | The footnote's 60-character line isn't enforced; the brand rule exempted `AOMIdentity.swift` | Confirmed | `DesignSpecV2Tests` checks every `AOMFootnote` line and no longer exempts any file |

## 5. Reference pass (65 sources, read with Exa, 2026-11-30)

### What changed, and which sources it rests on

| Change | Sources (numbers below) |
|---|---|
| Sidebar glyphs in the **system accent** instead of grey (white on the selected row; tertiary when the tool is off) | HIG Sidebars ("by default, sidebar icons use your app's accent color… make sure your sidebar icons display the color people choose") [4][7]; Finder/Mail convention [3][8] |
| **No accent or brand light** on the window chrome; the material alone | Linear 2024 took the blue out of its chrome "for a more neutral and timeless appearance" [9][12][16]; Linear 2026 "warmer gray… less saturated" [10]; colour reserved for meaning [36][38][40] |
| Workspace: **zero counts draw nothing** ("0 captures today", "0 items"); the status line already says it | "Information should earn its place on the overview" [60]; "show fewer metrics by default" [18][20]; "labels are a last resort" [33][35][38]; one answer first [57][59] |
| Workspace: "Nothing running" keeps its line; the **permanent explanation became the tooltip** | HIG Offering help: help directly related to the task, easy to avoid [41]; helper text only when it adds information [44][46]; "don't add copy just because you have the space" [42] |
| `AOMFootnote` no longer repeats its whole detail as a tooltip (up to 523 characters) | HIG: tooltips "60 to 75 characters", begin with a verb [41]; one sentence [44]; header 60 / body 130 [46]; under 40 words [43] |
| Source wells lose the hover fill (the chevron still brightens) | Native Mac controls don't highlight on hover [32]; toolbar controls show their border on hover only [8] |
| **Empty states offer the next step**: 2FA "No match" → Clear Search, "No accounts" → Scan QR Code; Compare → Choose Two Files… | Filtered empty states name the filter and offer to clear it; always include an action [44][48]; headline explains, body gives the path [42] |
| **Launcher opens without a transition** (was a 0.22 s fade and 6 pt slide on every open) | HIG Motion: "avoid adding motion to UI interactions that occur frequently" [64]; "the more often people see something, the less it should move… a command menu opened all day gets no animation" [49][54]; Raycast opens instantly [30][32] |
| Arrow-key scrolling in Automation no longer animates; Automation's input picker, the Menu Bar setup guide's pages and its looping demo go through `AOMMotion` (Reduce Motion respected; the loop stops under it) | Keyboard-triggered and repeated actions get no motion [54]; reduced motion keeps cross-fades, drops movement [49][51]; loops over 5 s need a stop [53]; 100–300 ms budgets [50] |

### Considered, not changed

- **Density modes (26/34/48)**: the sources tie modes to a demonstrated need of data-heavy surfaces and count their QA cost [21]; settings and onboarding stay comfortable [21][24]; AOM's lists already use 26/30/38/42 rows. No user-facing density setting added.
- **A smaller type ramp**: hierarchy through weight and colour before size [33][35][38][39]; make differences obvious or zero [36][39]. AOM's 22/13/11 steps already do this; 12 pt Callout stays (System Settings' own secondary size) [62].
- **49 tooltips over 75 characters** (most in Window Tiling's gesture rows, up to 415): they need a copy pass per row (short verb-first tooltip, detail in ⓘ) [41]. Open.

### Sources

Apple: [1] HIG Lists and tables · [2] HIG Toolbars · [3] WWDC21 "SwiftUI on the Mac: Build the fundamentals" · [4] HIG Sidebars · [5] HIG Layout (.md) · [7] HIG Sidebars (.md) · [8] WWDC20 "Adopt the new look of macOS" · [41] HIG Offering help (.md) · [61] HIG Color (.md) · [62] HIG Typography (.md) · [63] HIG Lists and tables (.md) · [64] HIG Motion (.md) · [65] HIG Writing (.md)
Product teams: [9] Linear, How we redesigned the Linear UI (part II) · [10] Linear, A calmer interface for a product in motion (2026) · [11] Linear changelog 2024-03-20 · [12] Karri Saarinen, redesign part II · [13] Karri Saarinen, A design reset · [14] frontenddesignbasics, Linear case · [15] linearprincipals, ui-ux-craft · [16] Medium, "Your colour palette is not a design system" · [28] Raycast, A fresh look and feel · [29] BuiltUX, Raycast command bar teardown · [30] Raycast, The New Raycast · [32] Raycast, Technical deep dive · [26] Blake Crosley, Raycast UI · [25] Medium, An ode to Things 3 · [27] SummonOS, premium menu bar apps (Stats, Ice, iStat Menus, CleanShot, Things) · [31] Daniel Schmier, Small details that make apps feel finished · [6] Saglitz, macOS app design guide
Hierarchy and colour: [33] Saglitz, Refactoring UI summary · [34] Refactoring UI sample (PDF) · [35] AllthingsPM, Refactoring UI · [36] Thekkel, Visual design foundations · [37] TYPENORM, Visual hierarchy · [38] ui-skills, refactoring-ui · [39] HandsOnLab, Visual language and composition · [40] NN/g, Visual hierarchy in UX
Density and data: [17] Setproduct, Data table UI 2026 · [18] UX Pickle, Data-heavy UIs · [19] BuiltUX, Enterprise data tables · [20] ExodeUI, Information density · [21] Scale Composer, Density modes · [22] Kadal UI, Density · [23] Lattice Grid, Density · [24] Substrate UI, Density system
Writing and help: [42] Morningstar, UI writing · [43] Elastic UI, Help content · [44] Apollo, UX writing style guide · [45] Momentum, Content guidelines · [46] Intuit, Tooltips · [47] UX Content, writing checklist · [48] Sistema, UI copy patterns
Motion: [49] Open Designer, Motion that feels right (after Emil Kowalski) · [50] NN/g, Animation duration · [51] Chrome, Motion guidance · [52] Colorado DCS, Motion tokens · [53] GitHub Primer, Motion and animation · [54] Saglitz, Animation craft
Overviews and dashboards: [55] Art of Styleframe, Smart home UI · [56] Developex, Smart home dashboards · [57] Michael Dishmon, Dashboards operators read · [58] itcroc, Ambra · [59] Erfi, Glanceable dashboards · [60] Rutg3r, Room-based dashboard

## 6. Tooltips, memory, efficiency and modularization (2026-11-30)

**Tooltips**: the 49 `.help` strings over 75 characters (HIG Offering help: 60–75) are one short, verb-first line
each. Where the long text carried real information it moved behind ⓘ: seven Window Tiling rows (`AOMSettingRow`
`help:`), Folder Rules' name placeholders and the snippet placeholders. `DesignSpecV2Tests` now fails on any tooltip
over 75 characters.

**Measured first** (installed 7.29.2 after 10 h 53 min, clipboard history loaded):
- `leaks`: 714,028 allocations, 116.9 MB; **1 leak of 32 bytes**. No retain-cycle leaks to fix.
- `footprint`: 182 MB now, 269 MB peak; Malloc Small 128 MB dirty. A second heap 3 minutes later differed by 77 KB.
- `heap`: the largest class was `__DataStorage._bytes`, 27.4 MB in 1,611 buffers (17 KB average, above the 16 KB
  lazy threshold): decrypted clipboard blobs held by `ClipboardBlobVault`'s 24 MB cache, which the secret scan fills
  in one pass over the history and nothing emptied.

**Scanned** (patterns over all 800 files): block observers (15 unretained; all on singletons, registered once),
event monitors (every add has a removal and `[weak self]`), repeating timers (all call singletons), task loops
(page tasks through `aomVisibleTask`), dictionary caches (22; most bounded by real sets or already LRU).

| Fix | Why |
|---|---|
| `ClipboardBlobVault.resolve(_:caching:)`; the secret scan reads through. The cache empties after 90 s idle and on memory pressure (`DispatchSourceMemoryPressure`) | the 27 MB above |
| `aomEvery(_:while:perform:)` (one `.task(id:)`) replaces five `Timer.publish(…).autoconnect()`s built in `body` or per view value | a new run-loop timer per redraw; the menu bar panel woke every 5 s while open although its comment said "only while something counts down"; the setup guide's demo looped under Reduce Motion |
| `AOMIconCache` (`NSCache`, 400 icons, 200 thumbnails) behind `FilesIcons` and `FilesThumbnails` | two dictionaries that dropped everything at once when full and never under memory pressure |
| `AOMFileToolsLauncher.pick(_:contentTypes:multiple:files:folders:)`; Archives, Convert Media and Compare Files use it | seven hand-built `NSOpenPanel`s |
| `AutomationListHeader.appIcon` removed | no caller |

Tests: `AOM730MemoryTests` (read-through leaves the cache empty, paste still fills it; icons shared).
