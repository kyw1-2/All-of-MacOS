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
