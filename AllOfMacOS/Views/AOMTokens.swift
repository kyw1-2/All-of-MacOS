import AOMCore
import AppKit
import SwiftUI

// AOM design tokens: 13 pt body text, distinct headings, 34 / 44 pt rows,
// and a readable centred column of at most 960 pt. Discovery cards use the
// same surfaces and accent as settings, editors and navigation.
//
// This is the one file allowed raw numbers and colours. Views use the roles
// below (`AOMSpace.pageMargin`, `AOMFont.section`, `AOMColor.surface`,
// `AOMRadius.card`, `AOMMotion.quick` …), never literals, so every page shares
// one scale. Components built on these tokens live in AOMComponents.swift.
// One name per role (7.32.2): the 3.x alias layers (AOMTheme, AOMType) and
// the duplicate craft canvas, surface and card radius now point here.
//
// Rules in one place:
// - Glass is chrome, content is solid: Liquid Glass only on the toolbar, the
//   system sidebar, the ⌘K palette, HUDs and floating panels (`aomChrome`),
//   behind `if #available(macOS 26, *)` with a material fallback. In the
//   main window, panes of rows are frosted `surface` with no edge over the
//   window's glass backdrop; anything drawn over other content (a label on a
//   chart) uses the opaque `overlaySurface`.
// - Colour has three jobs: the accent marks interaction, semantic colours mark
//   status (always with a glyph and text), and since 5.0 module hues mark
//   identity — the tool's squircle mark (AOMIdentity.swift) in the sidebar,
//   page header, action bar, cards, palette, row icons — plus charts and
//   rings. Controls never take a module hue.
// - Motion confirms, it never decorates; Reduce Motion turns movement into a
//   short crossfade.

// MARK: - Spacing (4 pt grid, 8 pt rhythm)

enum AOMSpace {
    /// Badge offsets and hairline nudges only.
    static let x0_5: CGFloat = 2
    /// Icon ↔ label in chips and keycaps.
    static let x1: CGFloat = 4
    /// Label ↔ control; symbol ↔ label; tile gap; compact stack gap.
    static let x2: CGFloat = 8
    /// Card padding, the top of a page, gap between bezeled controls.
    static let x3: CGFloat = 12
    /// Hero horizontal padding.
    static let x4: CGFloat = 16
    /// Page margin.
    static let x5: CGFloat = 20
    /// Gap between bezel-less icon buttons; one regular control high.
    static let x6: CGFloat = 24
    /// Top of an empty state or first-run block.
    static let x8: CGFloat = 32
    static let x10: CGFloat = 40
    static let x12: CGFloat = 48

    static let x7: CGFloat = 28
    static let pageMargin = x6
    static let pageTop = x4
    static let sectionGap = x5
    static let titleGap = x2
    static let cardPadding = x4
    static let tileGap = x2
    /// Leading and trailing inset of a row's content; section titles and
    /// footers use it too, so they share the rows' leading line.
    static let rowInset = x4
    /// Symbol ↔ label and label ↔ control inside a row.
    static let rowGap: CGFloat = 10
    /// Above and below a row's text, inside its minimum height.
    static let rowPadding: CGFloat = 3
    /// Divider inset for rows with a leading identity mark, so the hairline
    /// starts under the title (System Settings).
    static let rowSymbolInset = rowInset + AOMIcon.identityRow + rowGap

}

// MARK: - Layout sizes

enum AOMSize {
    /// Global sidebar, wide enough for task groups and the search label.
    static let sidebarMin: CGFloat = 220
    static let sidebarIdeal: CGFloat = 236
    static let sidebarMax: CGFloat = 300
    /// Workbench 2 (D08): View › Compact Sidebar, off by default. Labels and
    /// the search field still fit at 13 pt; it gives the page 20–28 pt back.
    static let sidebarCompactMin: CGFloat = 200
    static let sidebarCompactIdeal: CGFloat = 208
    /// A settings row: one line, and one line with a description under it.
    /// 7.23 (DeepSeek 7.21 report §5.3): 34/44 → 30/38, System Settings' density.
    /// 8.4 (design-8.4 R1): 36/44, for regular controls and 12 pt details.
    static let rowStandard: CGFloat = 36
    static let rowDetail: CGFloat = 44
    /// One- and two-line list rows (AOMListRow).
    /// 9.4 (U18; Carbon): rows are 28, 36 or 44 high and nothing between.
    static let rowSingle: CGFloat = 28
    static let rowDouble: CGFloat = 44
    /// A two-line row inside a `List`, including the list's own insets
    /// Used as the list's minimum row height so rows
    /// inserted at the top (a new copy, a new automation) are never measured short.
    static let listRowDouble: CGFloat = 44
    /// A row of a list as View › List Rows has it. What is pressed in one stays
    /// at least 24 high (`AOMIcon.hitArea`).
    static func listRow(hasDetail: Bool, compact: Bool) -> CGFloat {
        compact ? (hasDetail ? rowStandard : rowSingle) : (hasDetail ? rowDouble : rowStandard)
    }
    /// The Automation list column; the editor takes the rest.
    static let listColumnRange: ClosedRange<Double> = 300...480
    static let listColumnIdeal: Double = 380
    /// Below this the editor can't show an action row without truncating.
    static let editorMinimum: CGFloat = 440
    /// Readable line length for editors and forms.
    static let readableWidth: CGFloat = 720
    /// The content column of the Settings window and its sheets: the
    /// readable width less the page margins on both sides, so a pane and a
    /// sheet at their minimum width (`readableWidth`) show the same column.
    static let settingsColumn: CGFloat = readableWidth - AOMSpace.pageMargin * 2
    /// Readable text (paragraphs, help popovers stay well under this).
    static let readableText: CGFloat = 640
    /// The page column: content fills the detail column up to this and is
    /// centred beyond it. List + detail pages keep their full-width split.
    /// 7.22 (DeepSeek 7.21 report §5.3.5): 1,180 (was 960) — data pages use
    /// a wide window instead of leaving a third of it empty.
    static let contentMaxWidth: CGFloat = 1_180
    /// Workspace module tiles: three columns from 3 × 240 + 2 × 8 pt.
    static let tileMin: CGFloat = 240
    static let tileMax: CGFloat = 420
    /// Two cards beside the action rail at 980 pt, up to three on larger Macs.
    static let toolCardMin: CGFloat = 200
    /// A text or link preview in the clipboard detail pane.
    static let textPreviewMinHeight: CGFloat = 116
    /// The ⌘K palette.
    static let paletteWidth: CGFloat = 600
    /// Inline help popover width.
    static let helpPopoverWidth: CGFloat = 280
    /// The one main-window minimum (content size).
    static let windowMinWidth: CGFloat = 980
    static let windowMinHeight: CGFloat = 600
    /// The diagnostics drawer sits beside the page only when the detail column
    /// is wide enough for the Automation page's two panes (list minimum +
    /// editor minimum) plus the widest drawer; narrower, it floats over the
    /// page's trailing edge so the editor never drops below `editorMinimum`.
    static let drawerWidth: ClosedRange<CGFloat> = 280...340
    static let drawerSideBySideMinimum: CGFloat =
        CGFloat(listColumnRange.lowerBound) + editorMinimum + drawerWidth.upperBound + 1

    /// The ⌘K palette's empty-state column.
    static let quickActionMin: CGFloat = 132
    /// A section title row: as tall as a regular button, so the cards of two
    /// sections side by side start level whether or not a title has one.
    static let sectionTitleHeight: CGFloat = 30
    /// List + detail pages (Folder Rules, Text Actions, Files): the list
    /// column, the detail minimum and the optional trailing inspector.
    static let moduleListRange: ClosedRange<Double> = 240...360
    static let moduleListIdeal: Double = 280
    /// 9.4: the clipboard's list shows its items as what they are, so it is
    /// wider than a list of names.
    static let clipListRange: ClosedRange<Double> = 260...640
    static let clipListIdeal: Double = 440
    static let clipRowMin: CGFloat = 48
    /// A way to capture in the page's bar.
    static let captureTool: CGFloat = 40
    static let clipSwatch = CGSize(width: 96, height: 40)
    static let clipPicture = CGSize(width: 220, height: 92)
    static let detailMinimum: CGFloat = 420
    static let inspectorWidth: ClosedRange<CGFloat> = 260...360
    static let inspectorIdeal: CGFloat = 300
    /// A token (pill) in a token field, and the field's minimum height.
    static let tokenHeight: CGFloat = 20
    static let tokenFieldMinHeight: CGFloat = 28
    /// A live log row: one line of Body with its time stamp.
    static let logRow: CGFloat = 24
    /// The action bar under every page (5.0).
    static let actionBarHeight: CGFloat = 34
    /// Floating confirmations (toasts) never grow wider than this.
    static let toastMaxWidth: CGFloat = 520

    // 9.0 (redesign spec): the new surfaces' sizes, named once.
    /// The sidebar's rows and the ⌥⌘S icon rail.
    static let sidebarRow: CGFloat = 32
    /// In the smallest window, where all thirteen pages have to fit.
    static let sidebarRowShort: CGFloat = 26
    static let sidebarRail: CGFloat = 56
    /// Menu bar panel: 360 wide, tiles 76 (1×1) and twice that with the gap
    /// between (2×1, 2×2), each row high enough for a name on two lines over
    /// its state (9.0-q).
    static let menuPanelWidth: CGFloat = 360
    static let tileUnit: CGFloat = 76
    static let tileRow: CGFloat = 88
    /// Today's two lists stand side by side from this width.
    static let todayTwoColumns: CGFloat = 760
    /// Its Focus clock and Recent, once turned on, from this one, and so does
    /// This Mac in one row.
    static let todayPair: CGFloat = 560
    static let todayFocus: CGFloat = 380
    /// 9.4: a reading as ticks of the day's ruler — one tick, from one to the
    /// next, the row, and how high a share stands in it.
    static let tick: CGFloat = 2
    static let tickStep: CGFloat = 4
    static let tickRow: CGFloat = 24
    static let tickShare: CGFloat = 12
    /// A length of time on a ruler of its own: from one minute to the next.
    static let timeTick: CGFloat = 9
    static let timeRuler: CGFloat = 76
    /// A quick action on Today: a name over its keys.
    static let actionRow: CGFloat = 64
    /// 9.10: a module of the main window, its symbol's disc and its least width.
    static let module: CGFloat = 64
    static let moduleDisc: CGFloat = 40
    static let moduleMin: CGFloat = 248
    /// What a page works on, and a folded part's line: a step under a module.
    static let workTab = CGSize(width: 112, height: 44)
    static let foldRow: CGFloat = 48
    /// 9.12: what a page is opened for, over two lines of modules beside it.
    static let leadWidth: CGFloat = 232
    static let leadDisc: CGFloat = 52
    /// A way to capture, and a place to put a window.
    static let captureTile: CGFloat = 156
    static let placeButton = CGSize(width: 64, height: 48)
    static let placeShape = CGSize(width: 44, height: 30)
    /// What a module's name keeps beside a pop-up or slider.
    static let moduleWords: CGFloat = 132
    /// The switch of a whole page, at the end of its header.
    static let moduleHeader: CGFloat = 220
    static let ruleSwitch: CGFloat = 160
    /// The Mac's output beside it: a name, a slider and its figure.
    static let audioOutput: CGFloat = 340
    /// A kept window layout as a small desk (9.4).
    static let deskCover = CGSize(width: 148, height: 104)
    /// The day: a lane of blocks, the least width of an hour's column, and
    /// the line at now.
    static let dayLane: CGFloat = 24
    static let dayColumn: CGFloat = 30
    static let dayNow: CGFloat = 3
    /// 9.4: the day as a ruler — the time on its line, the lane of apps, a
    /// capture's picture on it, and the things made by then under it.
    static let dayPill: CGFloat = 22
    static let dayPillWidth: CGFloat = 58
    static let dayAppLane: CGFloat = 18
    static let dayThumb = CGSize(width: 28, height: 18)
    static let madeTile = CGSize(width: 148, height: 96)
    static let ringSmall: CGFloat = 52
    static let ringCard: CGFloat = 108
    /// An agent's ring in the menu bar panel, its app's icon inside.
    static let usageRing: CGFloat = 36
    /// That icon, also in Today's table, and the width of the figures in both.
    static let usageAppIcon: CGFloat = 20
    static let usageFigures: CGFloat = 58
    /// A side of Compare: room for a file's whole name where the window has it.
    static let sourceWell: CGFloat = 420
    /// An agent's ring in the menu bar itself (9.5.1).
    static let menuRing: CGFloat = 18
    static let menuRingLine: CGFloat = 2
    static let menuRingIcon: CGFloat = 13
    static let menuRingGap: CGFloat = 4
    static let ringToday: CGFloat = 132
    static let ringHealth: CGFloat = 124
    static let focusRing: CGFloat = 232
    /// The least width of its plan: a ruler over a sentence and Start (9.4).
    static let focusPlan: CGFloat = 480
    /// The Focus clock's week: as wide as seven bars want, and their height.
    static let focusWeek = CGSize(width: 212, height: 96)
    static let focusWeekBar: CGFloat = 18
    static let recentThumb = CGSize(width: 148, height: 92)
    /// 9.3 (U1): the list of tasks under its toolbar button, a task's bar in
    /// its tool's window, and the ring in the button.
    static let jobList: CGFloat = 400
    static let jobListHeight: CGFloat = 460
    static let jobBar: CGFloat = 140
    /// The most that several tasks take under their window's content.
    static let jobRows: CGFloat = 180
    static let jobRingLine: CGFloat = 2.5
    /// The board: a line, its time column (the panel's is narrower) and the
    /// coloured rule that names a line's kind.
    static let boardRow: CGFloat = 40
    static let boardRowCompact: CGFloat = 32
    static let boardTime: CGFloat = 66
    static let boardTimeCompact: CGFloat = 52
    static let boardRule: CGFloat = 2
    /// The panel's mini ribbon.
    static let ribbonMini: CGFloat = 28
    /// The context dot on AOM's menu bar mark (4 pt) and its inset.
    static let menuContextDot: CGFloat = 4
    static let menuContextDotInset: CGFloat = 3
    /// The context's disc in the sidebar's footer.
    static let contextDisc: CGFloat = 20
    /// Today's quick actions: the least width of one.
    static let todayChip: CGFloat = 168
    /// A place in All Tools: two lines of what it is for, and all twelve in
    /// the smallest window.
    static let directoryRow: CGFloat = 70
    /// The narrowest System Tools health card that also shows the four meters.
    /// 9.4: the bar of a coding agent's limit, with its words over it.
    static let agentLimitBar: CGFloat = 260
    /// A Recap column, however few days share the width.
    static let recapColumnMax: CGFloat = 64
    /// 9.0-g: the theme sliders and the two window thumbnails on the
    /// Appearance page (the window and sidebar sizes are below).
    static let themeSlider: CGFloat = 180
    static let themeThumbnail: CGFloat = 96
    static let themeThumbnailSidebar: CGFloat = 56
    /// 9.0-f: the launcher's scope chips and the row they sit in.
    static let launcherChip: CGFloat = 28
    static let launcherChipRow: CGFloat = 40
    /// 9.0-h: the poster's seven day bars, the heatmap's hour cell and row
    /// label, and the width a saved poster image is drawn at.
    static let recapBars = CGSize(width: 380, height: 116)
    /// In a low window.
    static let recapBarsLow: CGFloat = 60
    /// A page lower than this shows less of what only introduces it.
    static let lowPage: CGFloat = 680
    static let recapHeatCell: CGFloat = 22
    static let recapHeatLabel: CGFloat = 76
    static let recapExportWidth: CGFloat = 760
    /// Clipboard strip cards.
    static let clipCard: CGFloat = 180
    static let clipCardRange: ClosedRange<CGFloat> = 140...240
    /// 9.0: the Mirror's picture, the Color Studio and a QR code.
    static let mirror = CGSize(width: 400, height: 300)
    static let colorWell: CGFloat = 132
    static let colorSwatch: CGFloat = 32
    static let qrCode: CGFloat = 240
    /// Settings: System Settings' proportions.
    static let settingsWindow = CGSize(width: 780, height: 560)
    static let settingsWindowMin = CGSize(width: 680, height: 480)
    static let settingsSidebar: CGFloat = 200
    /// The island's status dot, value bar and action capsule.
    static let islandDot: CGFloat = 8
    static let islandBar = CGSize(width: 40, height: 4)
    static let islandCapsule: CGFloat = 28
    /// 9.4: the line of progress along its edge, and the small rows beside the
    /// large figure.
    static let islandEdge: CGFloat = 2.5
    static let islandRows: CGFloat = 208
}

// MARK: - Type ramp (macOS text styles)

/// The macOS built-in text styles (HIG Typography): Body 13, Callout 12,
/// Subheadline 11, Title 3 15, Title 2 17, Title 22. Styles, not fixed sizes,
/// so optical sizing, tracking and the system text-size settings apply.
/// Content is 13 pt and metadata 12 pt (8.4: 11 → 12); hierarchy comes from
/// weight, size and brightness. 7.34 (DESIGN.md): a page's title is bold at Large
/// Title size (`pageDisplay`), as Music and the App Store set theirs; rows and
/// sentences stay regular, medium or semibold. Nothing in a sentence is below
/// 12 pt and nothing at all below 11 pt (DESIGN.md, Design rules; 8.4).
///
/// 9.0-o (N003, P426): words are SF Pro, titles too. SF Rounded is for
/// figures: a ring's value, a meter, a clock, a count.
enum AOMFont {
    /// Large Title (26) bold: a page that opens with a sentence of its own.
    static let pageDisplay = Font.largeTitle.weight(.bold)
    /// The greeting on Today and the title on a hero card: the one line per
    /// page above Large Title (`AOMDisplaySize.greeting`).
    static let greeting = Font.system(size: AOMDisplaySize.greeting, weight: .bold)
    /// Every figure is SF Rounded with steady digits (HIG Typography: rounded
    /// "echoes soft UI"; Fitness, Batteries, Things and Fantastical set
    /// theirs so). A board row's time.
    static let boardValue = Font.system(.title2, design: .rounded).weight(.semibold).monospacedDigit()
    /// The island's compact figures (42:10, 37).
    /// 9.4 (U18): words read at a glance, on the island and in a HUD, are one
    /// step larger in Korean: a syllable needs 0.17° where a letter needs 0.13°.
    static func glance(_ text: String, _ usual: Font, korean: Font) -> Font {
        text.unicodeScalars.contains(where: ClickHintsSearch.isHangul) ? korean : usual
    }
    static let islandCompact = Font.system(.title3, design: .rounded).weight(.semibold).monospacedDigit()
    /// The open island's one figure, or its one word (9.4).
    static let islandFigure = Font.system(size: AOMDisplaySize.island, weight: .semibold, design: .rounded).monospacedDigit()
    static let islandWord = Font.system(.largeTitle, design: .rounded).weight(.bold)
    /// Recap's big numbers, a ring's value, and Today's temperature and time.
    static let recapNumber = Font.system(size: AOMDisplaySize.number, weight: .bold, design: .rounded).monospacedDigit()
    /// The Focus ring's clock.
    static let ringClock = Font.system(size: AOMDisplaySize.clock, weight: .semibold, design: .rounded).monospacedDigit()
    /// Title (22) semibold: large glyphs only (empty-state and thumbnail placeholders).
    static let hero = Font.title.weight(.semibold)
    /// 9.4: an automation or a rule as one sentence.
    static let sentence = Font.system(size: AOMDisplaySize.sentence, weight: .medium)
    /// A tool page's name beside its symbol: Large Title (26) bold.
    static let toolTitle = Font.largeTitle.weight(.bold)
    /// Work area, one step above a section.
    static let cardTitle = Font.title2.weight(.semibold)
    /// Title 3 (15) medium: onboarding steps, editor and sheet titles.
    static let title = Font.title3.weight(.medium)
    /// Title 2 (17) bold: page and discovery headings.
    static let pageTitle = Font.title2.weight(.bold)
    /// Title 2 (17) regular: the text of Workspace's command field (7.48).
    static let command = Font.title2
    /// Body (13) semibold: a status sentence (a module page's, a compact card's).
    static let pageStatus = Font.body.weight(.semibold)
    /// 7.46: section titles ("Needs attention", "Rules") sit above their group
    /// in the label colour, a size up (Title 3, semibold); the count stays secondary.
    static let section = Font.title3.weight(.semibold)
    /// Body (13) medium: card and tile titles, emphasised row titles and values.
    static let headline = Font.body.weight(.medium)
    /// Body (13): rows, sentences, buttons.
    static let body = Font.body
    /// Callout (12): one-line descriptions, tile status lines, token (pill) labels.
    static let callout = Font.callout
    /// Callout (12): metadata (time, counts), section footers, row details.
    /// 8.4 (design-8.4 R2): was Subheadline (11); text people read is
    /// 12 pt or more, and hierarchy comes from colour and weight.
    static let caption = Font.callout
    /// Keep keys and status at the same floor as secondary text.
    static let badge = Font.callout.weight(.medium)
    /// Key codes, paths, logs, JSON.
    static let mono = Font.callout.monospaced()
    /// Body (13) medium: live values in rows; any changing number also gets
    /// `.monospacedDigit()`.
    // SF Rounded again (7.32), semibold so it holds beside bold titles.
    static let metric = Font.system(.body, design: .rounded).weight(.semibold).monospacedDigit()
    /// Title 2 (17) semibold: tile counts and summary figures (Today, Recap).
    static let metricLarge = Font.system(.title2, design: .rounded).weight(.semibold).monospacedDigit()

    /// Title (22) semibold, monospaced digits: the one live figure of a page
    /// (files tidied today). Never a sentence.
    static let display = Font.system(.title, design: .rounded).weight(.semibold).monospacedDigit()
    /// Time stamps in live logs and history rows.
    static let timestamp = Font.callout.monospacedDigit()
    /// 7.23: Quick Entry's one field (Title 3, 15).
    static let entry = Font.title3
    /// 7.23 (DeepSeek design reference §4): calculator answers, right-aligned figures.
    static let monoNumber = Font.system(.title3, design: .monospaced).weight(.medium)
    /// 7.30 (design spec v2, hierarchy): the one large element of a page or
    /// tool window — its object, number or state — at Title (22 pt).
    static let focus = Font.title.weight(.bold)
    /// The focal number in digits that must not jump (a count, a size).
    static let focusNumber = Font.system(.title, design: .rounded).weight(.bold).monospacedDigit()
    /// A one-time code, read aloud digit by digit: Large Title, monospaced.
    static let focusCode = Font.system(.largeTitle, design: .monospaced).weight(.semibold)
}

// MARK: - Corner radii (continuous corners everywhere)

/// 7.36 (UX-10): one line of metadata — at most three parts, so at most two
/// middle dots ("PDF · 2 MB · Yesterday"). A list or a sentence reads with
/// commas and words instead (`AOMMeta.phrase`, 7.32).
extension AOMMeta {
    static let separator = " · "
    static let maxParts = 3

    /// Pure: the non-empty `parts`, the first `limit` of them, dotted.
    static func line(_ parts: [String], limit: Int = maxParts) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .prefix(max(1, limit)).joined(separator: separator)
    }
}

extension Array where Element == String {
    /// This metadata as one dotted line of at most three parts (`AOMMeta`).
    func aomMetaLine(limit: Int = AOMMeta.maxParts) -> String { AOMMeta.line(self, limit: limit) }
}

/// 7.36 (UX-11): the few sizes above Large Title (26 pt), which have no text
/// style, named once; every other size in the views is a text style.
enum AOMDisplaySize {
    /// A detail's symbol, a large empty-state glyph.
    static let glyph: CGFloat = 34
    /// The weather card's temperature.
    static let number: CGFloat = 42
    /// 9.0: Today's greeting and a hero card's title.
    static let greeting: CGFloat = 32
    /// The weather's symbol over an hour.
    static let hourGlyph: CGFloat = 17
    /// 9.0: the time left inside the Focus ring.
    static let clock: CGFloat = 52
    /// The open island's figure (9.4).
    static let island: CGFloat = 48
    /// 9.4: an automation or a rule as one sentence.
    static let sentence: CGFloat = 24
    /// A meeting alert over the whole screen.
    static let alertGlyph: CGFloat = 44
    static let alertTitle: CGFloat = 34
}

/// 9.0-o (N012, N015, N016, N026): four corners, each concentric with the
/// next, where there were ten between 6 and 32 that no eye told apart. A
/// panel holds cards, a card holds wells, a well holds controls, 6 to 8 pt
/// apart. `scripts/test_quiet_native.py` keeps it at four and keeps numbers
/// out of the views. A chip, a search field and the one filled button are
/// capsules; everything else takes one of these.
/// 9.4 (U18; Radix): the four fills of what can be pressed. A state has a name
/// on every surface, so no screen picks an opacity for it.
enum AOMFill {
    enum Step: Int, CaseIterable { case rest, raised, pressed, chosen }

    /// On a page or on glass: the text's own colour.
    static func page(_ step: Step) -> Color { Color.primary.opacity([0.06, 0.10, 0.14, 0.16][step.rawValue]) }
    /// On a dark bar, the island and pictures.
    static func dark(_ step: Step) -> Color { Color.white.opacity([0.08, 0.12, 0.16, 0.22][step.rawValue]) }
    /// Where the thing itself is what is chosen or can be done next.
    static func accent(_ step: Step) -> Color { AOMColor.accent.opacity([0.10, 0.14, 0.24, 0.18][step.rawValue]) }
}

/// The same for what is dimmed as a whole.
enum AOMDim {
    /// Can't be used now.
    static let off = 0.42
    /// Behind the one that is chosen.
    static let behind = 0.55
    static let pressed = 0.8
    static let hover = 0.92
    /// A colour of its own as the soft ground of a row.
    static let wash = 0.14
}

enum AOMRadius {
    /// Buttons, keycaps, thumbnails, a small well's own content.
    static let control: CGFloat = 8
    /// What sits inside a card: a well, a preview, a selected row's plate.
    static let well: CGFloat = 12
    /// A group of rows, an object (a clip, a capture, a tile), a drop zone.
    static let card: CGFloat = 18
    /// What floats or leads: the menu bar panel, the launcher, the island, a HUD, a page's hero.
    static let panel: CGFloat = 26

    static let steps = [control, well, card, panel]

    /// The largest of the four that stays concentric inside `outer` at `inset`.
    static func concentric(_ outer: CGFloat, inset: CGFloat) -> CGFloat {
        steps.last { $0 <= outer - inset } ?? control
    }
}

/// 7.62 (halving report V2): a text style and its colour in one modifier,
/// where 537 places set `.font` and `.foregroundStyle` on consecutive lines.
extension View {
    func aomText<S: ShapeStyle>(_ font: Font?, _ style: S) -> some View { self.font(font).foregroundStyle(style) }
}

extension Text {
    /// Stays a `Text`, so it can still be joined to another with `+`.
    func aomText<S: ShapeStyle>(_ font: Font?, _ style: S) -> Text { self.font(font).foregroundStyle(style) }
}

/// 9.0-n (N001, N419): quiet words where the system may paint the row behind
/// them, in a table or a system list: `textGuide`, and on the accent the light
/// ink the system uses there. `quiet: false` is the plain ink of the same rows.
struct AOMRowInk: ShapeStyle {
    var quiet = true

    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        guard quiet else { return AnyShapeStyle(.primary) }
        return environment.backgroundProminence == .increased ? AnyShapeStyle(.secondary) : AnyShapeStyle(AOMColor.textGuide)
    }
}

extension ShapeStyle where Self == AOMRowInk {
    static var aomGuide: AOMRowInk { AOMRowInk() }
    static func aomInk(quiet: Bool) -> AOMRowInk { AOMRowInk(quiet: quiet) }
}

// MARK: - Colour roles

enum AOMColor {
    // Interaction
    /// The app's accent choice (set as the root tint): the theme's third number.
    static let accent = Color.accentColor

    // Text
    /// 9.0: the theme's ink (#1D1D1F / #F5F5F6 at the default theme).
    static let text = AOMThemePalette.color(.text)
    /// 9.0-n: for symbols (3.9:1 on a white card) and, one step fainter, for
    /// chevrons, drag handles and rules (about 2:1). Never for words: those
    /// take `text` or `textGuide` (scripts/test_text_ink.py checks it).
    static let textSecondary = Color(nsColor: .secondaryLabelColor)
    static let textTertiary = Color(nsColor: .tertiaryLabelColor)
    /// Every quiet word: captions, times, counts, units, hints.
    /// 9.0: from the theme (#636367 / #A2A2A8), at least 4.5:1 on every ground.
    static let textGuide = AOMThemePalette.color(.textGuide)

    // Surfaces (opaque; glass is reserved for chrome)
    /// 9.0: the grouped page, #F4F4F7 in Light, #1C1C1E in Dark, from the theme.
    static let canvas = AOMThemePalette.color(.canvas)
    /// 9.0: what the sidebar is where the system draws no glass (Reduce
    /// Transparency before macOS 26): one step darker than the canvas.
    static let sidebarWash = AOMThemePalette.color(.sidebarWash)
    /// 9.0: the island is black in every appearance, as the notch is.
    static let island = Color.black
    /// 9.0: what sits on the island: white, and its quiet second line.
    static let islandInk = Color.white
    static let islandInkSecondary = Color.white.opacity(0.62)
    static let chromeWell = Color(nsColor: .quaternarySystemFill)
    static let chromeHover = Color.primary.opacity(0.06)
    static let chromeSelection = Color.primary.opacity(0.10)
    static let chromeRim = Color(nsColor: .separatorColor)
    /// Groups of rows and content blocks: opaque white in light mode, one
    /// clear step above the canvas, never tinted (9.0: white / #2D2D31).
    static let surface = AOMThemePalette.color(.object)
    /// Opaque: labels and small panels that sit over other drawn content
    /// (a chart's grid lines, a layout diagram). The frosted `surface` lets
    /// those lines run through the text, nearly unchanged in dark mode.
    /// 9.0: the theme's overlay step (white / #39393D).
    static let overlaySurface = AOMThemePalette.color(.overlay)
    /// A pane under the pointer: the fill shifts one small step.
    static let surfaceHover = Color.aomDynamic(light: NSColor(srgbRed: 0.980, green: 0.980, blue: 0.984, alpha: 1),
                                               dark: NSColor(srgbRed: 0.196, green: 0.196, blue: 0.196, alpha: 1))
    /// Wells, thumbnails, empty slots.
    static let sunken = Color(nsColor: .tertiarySystemFill)
    /// Hover cards, dragged tiles, the chrome fallback under Reduce Transparency.
    static let raised = Color(nsColor: .controlBackgroundColor)
    /// A group of rows: a white card on the grey page in Light, a lighter one
    /// on the dark page in Dark (9.0: #FFFFFF / #29292C), drawn opaque so text
    /// on it measures the same. Wells and chips inside one use `sunken`.
    static let group = AOMThemePalette.color(.group)
    /// 7.46: a group under the pointer or pressed (a row of a group that
    /// is a button): one step darker in Light, lighter in Dark (9.0: in
    /// lightness only, from the theme).
    static let groupHover = AOMThemePalette.color(.group, step: 1)
    static let groupPressed = AOMThemePalette.color(.group, step: 2)
    /// 7.46: the soft fill of a selected chip or segment (a label colour at a
    /// low alpha, so it reads in both appearances without a stroke).
    static func labelFill(_ scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.16 : 0.08)
    }
    /// 7.46: an object card — a clip, a capture, a tile, a device — one step
    /// above the canvas, with a hairline and a soft shadow (`aomObjectCard`).
    static let object = AOMThemePalette.color(.object)
    /// The page's shadow under a white card: a contact line and a soft one
    /// below it. None in Dark, where a card is lighter than the page instead.
    static let cardShadow = Color.black
    /// Segmented tracks and pressed wells.
    static let track = Color(nsColor: .quaternarySystemFill)
    /// 9.0: the soft fill of a field, a pop-up and a segmented track, on a
    /// white card and on the page alike.
    static func controlFill(_ scheme: ColorScheme) -> Color { Color.primary.opacity(scheme == .dark ? 0.12 : 0.065) }
    /// 9.10: a card on the page, see-through; solid where the person asked for it.
    static func pane(_ scheme: ColorScheme, active: Bool) -> Color {
        Color.white.opacity(scheme == .dark ? (active ? 0.11 : 0.07) : (active ? 0.82 : 0.58))
    }
    /// 9.12: a module is of the same white glass as the panes beside it, and
    /// brighter while it is on; its disc says that it is. Grey slabs darker
    /// than the page stood beside white cards, and the page looked dirty.
    static func module(_ scheme: ColorScheme, lit: Bool, active: Bool, solid: Bool) -> Color {
        if solid { return active ? groupHover : group }
        if scheme == .dark { return Color.white.opacity(lit ? (active ? 0.20 : 0.16) : (active ? 0.12 : 0.07)) }
        return Color.white.opacity(lit ? (active ? 0.99 : 0.94) : (active ? 0.86 : 0.62))
    }
    /// 0.5 pt edges; 1 pt with Increase Contrast or Show Borders.
    static let hairline = Color(nsColor: .separatorColor)
    /// Edges under Increase Contrast.
    static let strongLine = Color(nsColor: .secondaryLabelColor)
    /// A tick on a ruler that isn't reached (9.4). A mark, never words.
    static let openTick = Color(nsColor: .tertiaryLabelColor)

    // Status (always with a glyph and text)
    static let success = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let info = accent
    static let paused = Color(nsColor: .systemGray)
    static let recording = Color(nsColor: .systemRed)

    /// Text variants that reach 4.5:1 on white in light mode (#1E7B34, #B25000,
    /// #C4161C); the system colours already pass in dark mode. 7.36 (UX-12):
    /// Increase Contrast darkens them further (#145C26, #8A3E00, #A00F14), so
    /// they keep 4.5:1 on the stronger tone washes that mode draws; in dark
    /// mode the system colours bring their own high-contrast variants.
    static let successText = Color.aomDynamic(light: AOMStatusInk.success.light, dark: .systemGreen,
                                              highContrastLight: AOMStatusInk.success.highContrast)
    static let warningText = Color.aomDynamic(light: AOMStatusInk.warning.light, dark: .systemOrange,
                                              highContrastLight: AOMStatusInk.warning.highContrast)
    static let dangerText = Color.aomDynamic(light: AOMStatusInk.danger.light, dark: .systemRed,
                                             highContrastLight: AOMStatusInk.danger.highContrast)
    /// 7.36 (UX-12): blue text (rain chances) at 4.5:1 — #0058D0 on white,
    /// #00449F with Increase Contrast; the system blue in dark mode.
    static let blueText = Color.aomDynamic(light: AOMStatusInk.blue.light, dark: .systemBlue,
                                           highContrastLight: AOMStatusInk.blue.highContrast)

    // Interaction layer
    /// Keyboard focus ring for custom focusable views (the system colour).
    static let focusRing = Color(nsColor: .keyboardFocusIndicatorColor)
    /// Selected rows in custom lists: the system selection. A static colour
    /// can't see the window; rows in a window that can lose focus use
    /// `selectionFill(active:)` with `controlActiveState` (7.42, U-07).
    static let selection = Color(nsColor: .selectedContentBackgroundColor)
    /// 7.42 (U-07): the selection as macOS draws it — the accent while the
    /// window is key, grey (`unemphasizedSelectedContentBackgroundColor`)
    /// while another window or app is in front, as in Finder and Mail.
    static func selectionFill(active: Bool) -> Color {
        active ? selection : Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    }
    /// Text on a selected row: white on the accent, the label colour on grey.
    static func selectionInk(active: Bool) -> Color { active ? .white : text }
    /// Row hover and press fills (the same values `AOMRowButtonStyle` draws).
    static let rowHover = Color(nsColor: .tertiarySystemFill).opacity(0.7)
    /// A drop target under a drag: an accent wash under an accent ring.
    static let dropWash = accent.opacity(0.12)
    /// 9.4: a word of a sentence that can be clicked, and one under the pointer.
    static let wordWash = Color.primary.opacity(0.07)
    static let wordWashPointed = Color.primary.opacity(0.13)
    /// 9.4: under a figure that needs the person, always with a glyph.
    static let careWash = warning.opacity(0.16)
    /// Text wells: token fields, path rows.
    static let field = Color(nsColor: .textBackgroundColor)
}

/// The semantic tone of a status, notice or pill.
enum AOMTone: Equatable {
    case success, warning, danger, info, neutral, recording

    /// Fills, dots and glyphs.
    var color: Color {
        switch self {
        case .success: return AOMColor.success
        case .warning: return AOMColor.warning
        case .danger: return AOMColor.danger
        case .info: return AOMColor.info
        case .neutral: return AOMColor.paused
        case .recording: return AOMColor.recording
        }
    }

    /// Text in the tone that keeps 4.5:1.
    var textColor: Color {
        switch self {
        case .success: return AOMColor.successText
        case .warning: return AOMColor.warningText
        case .danger, .recording: return AOMColor.dangerText
        case .info: return AOMColor.blueText
        case .neutral: return AOMColor.textGuide
        }
    }

    /// The tone's default glyph.
    var symbol: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .danger: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        case .neutral: return "pause.circle.fill"
        case .recording: return "record.circle"
        }
    }

    /// Background wash for notices and pills (10–12%, stronger with Increase Contrast).
    func wash(increasedContrast: Bool) -> Color { color.opacity(increasedContrast ? 0.22 : 0.12) }
}

/// Symbols for ideas that appear in many places. 9.0-o (N012, N022, N024):
/// none of them is a sparkle, which says "new" or "AI" and nothing else.
enum AOMSymbol {
    /// Ask AI: a question in words.
    static let ask = "text.bubble"
}

// MARK: - Modules (identity hues and symbols)

/// A tool's colour in two strengths: `bottom` fills its icon tile, `top` is
/// the light one under a selected row. A tile says *which tool* where a person
/// looks for one — the sidebar, Settings, the launcher — as System Settings
/// and the coloured sidebar of macOS 27 do. Buttons, switches and selection
/// keep the accent. 9.0-o (N012, N024): flat; the two were a gradient on every
/// tile. A white symbol keeps 3:1 on each and no two tools look alike
/// (AOM90ThemeTests).
struct AOMTint: Equatable, Hashable {
    let top: UInt32
    let bottom: UInt32

    init(_ top: UInt32, _ bottom: UInt32) {
        self.top = top
        self.bottom = bottom
    }

    static func color(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }

    var topColor: Color { Self.color(top) }
    var bottomColor: Color { Self.color(bottom) }
    /// The tile's fill.
    var tile: Color { bottomColor }

    /// The week's poster (Recap), 4.5:1 under its white type.
    static let poster: UInt32 = 0xB02F5E

    /// A day's things, one colour a kind wherever one is drawn: a line of the
    /// board, a block of The Day, the panel's ribbon, what waits for you (9.2;
    /// an automation was amber on one, grey on the next). 4.5:1 under a
    /// block's white name and 3:1 on a dark card; the name is always beside it.
    enum Day: CaseIterable {
        case classwork, event, focus, recording, automation, deadline, agent, file

        init(_ kind: AOMRibbonBlock.Kind) {
            switch kind {
            case .classwork: self = .classwork
            case .event: self = .event
            case .focus: self = .focus
            case .recording: self = .recording
            case .automation: self = .automation
            }
        }

        init(_ kind: AOMBoardItem.Kind) {
            switch kind {
            case .classwork: self = .classwork
            case .event: self = .event
            case .focus: self = .focus
            case .dday: self = .deadline
            case .agent: self = .agent
            case .automation: self = .automation
            case .file: self = .file
            }
        }

        var rgb: UInt32 {
            switch self {
            case .classwork: 0x2A6FDE
            case .event: 0xC8501A
            case .focus: 0x6A5FEC
            case .recording: 0xD5372F
            case .automation: 0x6C7381
            case .deadline: 0xD43169
            case .agent: 0x1E8449
            case .file: 0x117F8F
            }
        }

        var color: Color { AOMTint.color(rgb) }
        /// For an icon tile.
        var tint: AOMTint { AOMTint(rgb, rgb) }
    }

    /// The desktop in Window Tiling's display map: a plain slate, no wallpaper of anyone's.
    static let desktop: UInt32 = 0x7A93B4

    static let sunrise = AOMTint(0xFFB54D, 0xD77E12)
    static let rose = AOMTint(0xFF7E9F, 0xDE3670)
    static let purple = AOMTint(0xC583FF, 0x9A47DD)
    static let orange = AOMTint(0xFF9F63, 0xE5572F)
    static let teal = AOMTint(0x46D6C7, 0x0A8F8F)
    static let blue = AOMTint(0x62AEFF, 0x1F74F0)
    static let graphite = AOMTint(0xA8ABB4, 0x777A80)
    static let sky = AOMTint(0x57CDF2, 0x1C97C9)
    static let amber = AOMTint(0xF2C94C, 0xA38500)
    static let green = AOMTint(0x55D893, 0x2E9E45)
    static let indigo = AOMTint(0x9490FF, 0x5F55E0)
    static let fuchsia = AOMTint(0xFF8BD0, 0xC94AAE)
    static let steel = AOMTint(0x93AACA, 0x47699E)
    static let ink = AOMTint(0x5A5D66, 0x24262C)
    /// A meter whose reading is fine (9.4, U16): no hue, so the first one that
    /// has one is seen at once.
    static let gray = AOMTint(0xA9ACB3, 0x7C8088)
    static let red = AOMTint(0xFF8278, 0xD42B2F)
    /// The coding agents, each in the colour it is known by (9.5.1).
    static let claude = AOMTint(0xE89A7E, 0xCD6C4D)
    static let codex = AOMTint(0x4CC3A5, 0x0F9876)
    static let antigravity = AOMTint(0x7FB0FF, 0x4285F4)
}

/// The tools and productivity modules. Their hues key charts and progress
/// rings (Today, Recap, Focus); their tints fill icon tiles.
enum AOMModule: String, CaseIterable, Identifiable {
    case automation, tiling, capture, clipboard, audio, systemTools
    // 3.4 productivity modules
    case folderRules, textActions, files, focus

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String) {
        switch self {
        case .automation: return ("Automation", "bolt.fill")
        case .tiling: return ("Window Tiling", "rectangle.split.2x2.fill")
        case .capture: return ("Capture", "camera.viewfinder")
        case .clipboard: return ("Clipboard", "doc.on.clipboard.fill")
        case .audio: return ("Audio", "waveform")
        case .systemTools: return ("System Tools", "wrench.and.screwdriver.fill")
        case .folderRules: return ("Folder Rules", "folder.badge.gearshape")
        case .textActions: return ("Text Actions", "character.cursor.ibeam")
        case .files: return ("Files", "folder.fill")
        case .focus: return ("Focus", "timer")
        }
    }

    var symbol: String { aomTitleMetadata.symbol }

    /// 7.57: one family. Every hue has the same lightness and chroma (OKLCH) in its appearance, so no mark shouts
    /// over its neighbours; each keeps 3.5:1 on the sidebar (gold 3.2:1), 5:1 in Dark and 5.6:1 / 8.2:1 with
    /// Increase Contrast. Neighbours in the sidebar sit at least 40° apart, and none is a status colour: Clipboard was
    /// the warning orange, Folder Rules the success green, Audio next to the danger red (docs/design-7.57.md).
    var hue: Color { Self.hues[self] ?? AOMBrand.graphite }

    /// Each made once (9.2, re-review 15-15): made on each read it was five
    /// colours, and never equal to the one a row was drawn with before.
    private static let hues = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.ink) })

    private var ink: Color {
        switch self {
        // 9.0 (second pass): the same twelve tuned inks, dealt out again so
        // each matches its tool's icon tile (`AOMTint`) and what people know:
        // Focus is indigo and Files blue-cyan as in macOS.
        case .automation: return .aomInk(0xA68703, 0xCCA504, 0x7D6505, 0xDDC26C)    // gold
        case .tiling: return .aomInk(0x0484EA, 0x63ADFE, 0x0269BD, 0x98C8FE)        // blue
        case .capture: return .aomInk(0xB85CCD, 0xD88EE9, 0x9745AA, 0xE8B1F5)       // orchid
        case .clipboard: return .aomInk(0xD85D12, 0xDE8D75, 0xAF4804, 0xF3B6A4)     // coral (quieter in Dark, clear of the warning orange)
        case .audio: return .aomInk(0xD052A8, 0xEF87CA, 0xAC3B89, 0xFAACDC)         // fuchsia
        case .systemTools: return .aomInk(0x6983B2, 0x94AAD2, 0x516891, 0xB4C5E3)   // slate
        case .folderRules: return .aomInk(0x06955D, 0x36BF7F, 0x05774A, 0x7FD5A5)   // emerald
        case .textActions: return .aomInk(0x02928A, 0x0CBDB3, 0x09746E, 0x5CD6CD)   // teal
        case .files: return .aomInk(0x038EAA, 0x02B9DC, 0x067288, 0x62D2F0)         // cyan
        case .focus: return .aomInk(0x7D71F0, 0xA29FFF, 0x6457C9, 0xBEBEFE)         // periwinkle
        }
    }

    /// The icon tile's colour.
    var tint: AOMTint {
        switch self {
        case .automation: .amber
        case .tiling: .blue
        case .capture: .purple
        case .clipboard: .orange
        case .audio: .fuchsia
        case .systemTools: .steel
        case .folderRules: .green
        case .textActions: .teal
        case .files: .sky
        case .focus: .indigo
        }
    }

    var tab: AOMMainTab {
        switch self {
        case .automation: return .gestures
        case .tiling: return .snapping
        case .capture: return .capture
        case .clipboard: return .clipboard
        case .audio: return .audio
        case .systemTools: return .tools
        case .folderRules: return .folderRules
        case .textActions: return .textActions
        case .files: return .files
        case .focus: return .focus
        }
    }

    init?(tab: AOMMainTab) {
        guard let module = Self.allCases.first(where: { $0.tab == tab }) else { return nil }
        self = module
    }
}

// MARK: - Elevation (tone first, shadow second)

enum AOMElevation {
    case raised, overlay
}

private struct AOMElevationShadow: ViewModifier {
    let level: AOMElevation
    var enabled = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.aomContrast) private var contrast

    func body(content: Content) -> some View {
        // Increase Contrast: borders replace shadows.
        let factor: Double = !enabled || contrast == .increased ? 0 : (scheme == .dark ? (level == .raised ? 2 : 1.5) : 1)
        switch level {
        case .raised:
            content
                .shadow(color: .black.opacity(0.10 * factor), radius: 3, y: 2)
                .shadow(color: .black.opacity(0.08 * factor), radius: 12, y: 8)
        case .overlay:
            content
                .shadow(color: .black.opacity(0.12 * factor), radius: 2, y: 1)
                .shadow(color: .black.opacity(0.18 * factor), radius: 16, y: 12)
        }
    }
}

extension View {
    /// Level 2 (hover cards, dragged tiles) or 3 (overlay chrome before macOS 26;
    /// system glass already draws its own shadow, so never add this to glass).
    func aomElevation(_ level: AOMElevation, enabled: Bool = true) -> some View {
        modifier(AOMElevationShadow(level: level, enabled: enabled))
    }
}

// MARK: - Motion

enum AOMMotion {
    static let quickCurve = Animation.snappy(duration: 0.2)
    /// 7.46: hover and press fills (rows, buttons, chips): 0.12 s ease-out, no bounce.
    static let hoverCurve = Animation.easeOut(duration: 0.12)
    /// 8.4: buttons and tiles dip to 97 % while pressed and spring back.
    static let pressScale: CGFloat = 0.97
    static let pressSpring = Animation.spring(response: 0.22, dampingFraction: 0.62)
    /// 8.9 (R-04): glass buttons use the system press bounce on macOS 27
    /// and later; AOM's own styles keep the 97 % dip there and on 26.
    static func usesSystemGlassPress(onMajorVersion major: Int) -> Bool { major >= 27 }
    static let standardCurve = Animation.smooth(duration: 0.3)
    static let inlineFold = Animation.smooth(duration: 0.18)
    static let stackPush = Animation.snappy(duration: 0.18, extraBounce: 0)
    static func rowChange(_ animation: Animation, reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation }
    /// 9.0: panels open in 0.2 s (was 0.35).
    static let panelCurve = Animation.smooth(duration: 0.2)
    /// 9.0: the island grows from the notch and shrinks back.
    static let islandMorph = Animation.spring(response: 0.38, dampingFraction: 0.82)
    /// 9.0: an activity that needs you pulses its rim once: 60 → 100 → 60 %.
    static let islandPulseSeconds: Double = 0.9
    /// 9.0: a value change (volume, a snap, a copy) stays this long.
    static let islandTransientSeconds: Double = 1.6
    /// 9.0: a finished activity lingers, then the island shrinks away.
    static let islandEndSeconds: Double = 0.6
    /// What every token becomes under Reduce Motion (pair with `.transition(.opacity)`).
    static let crossfade = Animation.easeInOut(duration: 0.15)
    /// How long a confirmation stays: plain, and with an Undo button (3.4).
    static let toastSeconds: Double = 2.5
    static let undoToastSeconds: Double = 6

    /// The system setting, for code without a view environment. Views prefer
    /// `@Environment(\.aomReduceMotion)` with `resolve(_:reduceMotion:)`
    /// or `aomAnimation(_:value:)`.
    static var systemReduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func resolve(_ animation: Animation = quickCurve, reduceMotion: Bool = systemReduceMotion) -> Animation {
        reduceMotion ? crossfade : animation
    }

    /// Hover, press, switch, badge and state flips.
    static var quick: Animation { resolve(quickCurve, reduceMotion: systemReduceMotion) }
    /// Expand or collapse, inline help, tile reflow.
    static var standard: Animation { resolve(standardCurve, reduceMotion: systemReduceMotion) }
    /// Palette, drawer, inspector in and out.
    static var panel: Animation { resolve(panelCurve, reduceMotion: systemReduceMotion) }
}

/// Motion token names for `aomAnimation(_:value:)`.
enum AOMMotionToken {
    case quick, standard, hover

    var curve: Animation {
        switch self {
        case .quick: return AOMMotion.quickCurve
        case .standard: return AOMMotion.standardCurve
        case .hover: return AOMMotion.hoverCurve
        }
    }
}

private struct AOMAnimationModifier<V: Equatable>: ViewModifier {
    let token: AOMMotionToken
    let value: V
    @Environment(\.aomReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(AOMMotion.rowChange(token.curve, reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// A motion token that reads Reduce Motion from the environment.
    func aomAnimation<V: Equatable>(_ token: AOMMotionToken, value: V) -> some View {
        modifier(AOMAnimationModifier(token: token, value: value))
    }
}

extension AnyTransition {
    /// 7.40: a panel that slides in from `edge`, or only fades under Reduce
    /// Motion. Three panels slid whatever the setting.
    static func aomSlide(_ edge: Edge, fading: Bool = true) -> AnyTransition {
        if AOMMotion.systemReduceMotion { return .opacity }
        return fading ? .move(edge: edge).combined(with: .opacity) : .move(edge: edge)
    }
}

// MARK: - Icons

enum AOMIcon {
    /// Row symbol frame; the glyph is drawn at Callout, in secondary colour.
    static let row: CGFloat = 16
    /// Workspace tile and quick-action squircle, glyph 13 pt medium.
    static let tileBadge: CGFloat = 24
    static let tileGlyph: CGFloat = 13
    /// Page-header squircle.
    static let headerBadge: CGFloat = 28
    /// Empty-state glyph.
    static let empty: CGFloat = 28
    /// Hit area for icon buttons: one regular control high (8.4: 24 → 28,
    /// HIG's default macOS control size).
    static let hitArea: CGFloat = 28
    /// Status dot inside pills and badges.
    static let dot: CGFloat = 6

    /// Rows in a module's item list that carry a small squircle.
    static let listBadge: CGFloat = 20
    /// The glyph frame of a floating HUD (mic mute, focus start).
    static let hudGlyph: CGFloat = 40

    /// Setting rows, sidebar rows and palette rows (System Settings row icon).
    static let identityRow: CGFloat = 20
    /// Icon tiles: a sidebar or settings row's, a list or launcher row's, a
    /// tool's in the directory, and a Settings pane's.
    static let sidebarTile: CGFloat = 22
    static let launcherTile: CGFloat = 28
    static let actionTile: CGFloat = 38
    static let paneTile: CGFloat = 60
    /// 7.14: a Workspace module row's mark.
    static let tileMark: CGFloat = 24
}

// MARK: - Dynamic colours

extension Color {
    /// A colour with light, dark and optional Increase Contrast variants.
    /// (`Package.swift` excludes the asset catalog, so dynamic colours live in code.)
    /// 7.57: a dynamic colour from 24-bit sRGB values: light, dark, and both Increase Contrast forms.
    static func aomInk(_ light: UInt32, _ dark: UInt32, _ contrastLight: UInt32, _ contrastDark: UInt32) -> Color {
        func ns(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        return aomDynamic(light: ns(light), dark: ns(dark), highContrastLight: ns(contrastLight), highContrastDark: ns(contrastDark))
    }

    static func aomDynamic(light: NSColor, dark: NSColor,
                           highContrastLight: NSColor? = nil, highContrastDark: NSColor? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            AOMColorVariant.pick(appearance.bestMatch(from: AOMColorVariant.names), light: light, dark: dark,
                                 highContrastLight: highContrastLight, highContrastDark: highContrastDark)
        })
    }
}

/// 7.36 (UX-12): which variant an appearance gets, apart from the colour so
/// a test can ask for Increase Contrast (an `NSAppearance` can't be made in
/// that mode outside it).
enum AOMColorVariant {
    static let names: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]

    static func pick(_ match: NSAppearance.Name?, light: NSColor, dark: NSColor,
                     highContrastLight: NSColor?, highContrastDark: NSColor?) -> NSColor {
        switch match {
        case .darkAqua?: return dark
        case .accessibilityHighContrastDarkAqua?: return highContrastDark ?? dark
        case .accessibilityHighContrastAqua?: return highContrastLight ?? light
        default: return light
        }
    }
}

/// 7.36 (UX-12): the status text colours in light mode, plain and with
/// Increase Contrast (#1E7B34/#145C26, #B25000/#8A3E00, #C4161C/#A00F14,
/// #0058D0/#00449F). The plain ones keep 4.5:1 on white and on a 12 % tone
/// wash; the darker ones on the 22 % wash Increase Contrast draws. Dark mode
/// uses the system colours, which bring their own high-contrast variants.
enum AOMStatusInk {
    static let success = (light: NSColor(srgbRed: 0.118, green: 0.482, blue: 0.204, alpha: 1),
                          highContrast: NSColor(srgbRed: 0.078, green: 0.361, blue: 0.149, alpha: 1))
    static let warning = (light: NSColor(srgbRed: 0.698, green: 0.314, blue: 0, alpha: 1),
                          highContrast: NSColor(srgbRed: 0.541, green: 0.243, blue: 0, alpha: 1))
    static let danger = (light: NSColor(srgbRed: 0.769, green: 0.086, blue: 0.110, alpha: 1),
                         highContrast: NSColor(srgbRed: 0.627, green: 0.059, blue: 0.078, alpha: 1))
    static let blue = (light: NSColor(srgbRed: 0, green: 0.345, blue: 0.816, alpha: 1),
                       highContrast: NSColor(srgbRed: 0, green: 0.267, blue: 0.624, alpha: 1))
}

/// 9.0-n (N004): a colour in its four forms, as numbers a test can read:
/// Light, Dark, and each with Increase Contrast.
struct AOMInk {
    let light, dark, contrastLight, contrastDark: UInt32
    let color: Color

    init(_ light: UInt32, _ dark: UInt32, _ contrastLight: UInt32, _ contrastDark: UInt32) {
        (self.light, self.dark, self.contrastLight, self.contrastDark) = (light, dark, contrastLight, contrastDark)
        color = .aomInk(light, dark, contrastLight, contrastDark)
    }
}

/// The inks of code in a preview, 4.5:1 on every ground (N419). A comment
/// takes `textGuide`.
enum AOMCodeInk {
    static let keyword = AOMInk(0xB3124A, 0xFF7A93, 0x8E0A38, 0xFFB9C7)
    static let string = AOMInk(0x9A4200, 0xFFA94D, 0x6F2F00, 0xFFC98A)
    static let number = AOMInk(0x7D3AA0, 0xD9A0FF, 0x5A2478, 0xE9C4FF)
}

/// The weather's colours where a symbol is drawn in one of them, 3:1 on a card
/// (N010) and 4.5:1 with Increase Contrast.
enum AOMWeatherInk {
    static let sun = AOMInk(0xC96A00, 0xFF9F0A, 0x9A4F00, 0xFFB340)
    static let moon = AOMInk(0x5856D6, 0x8E8CF2, 0x3F3DB3, 0xB4B2FF)
    static let sunAndCloud = AOMInk(0xB06C14, 0xFFB84D, 0x855009, 0xFFCB7A)
    static let cloud = AOMInk(0x77777D, 0xA5A5AC, 0x55555B, 0xC4C4CB)
    static let rain = AOMInk(0x0A74E6, 0x4DA3FF, 0x0058B8, 0x85C0FF)
    static let snow = AOMInk(0x0B86AD, 0x5AC8F5, 0x00627F, 0x9ADFFF)
    static let storm = AOMInk(0xA24BD0, 0xC98AF0, 0x7A2BA6, 0xDDB3FA)
}

/// The tile of each AI provider (not a logo). A white symbol keeps 3:1 on it,
/// 4.5:1 with Increase Contrast.
enum AOMProviderInk {
    static let apple = AOMInk(0x9E5CF2, 0x9E5CF2, 0x7A3BCB, 0x7A3BCB)
    static let anthropic = AOMInk(0xCB6A49, 0xCB6A49, 0xA04A2C, 0xA04A2C)
    static let localProxy = AOMInk(0x178F8F, 0x178F8F, 0x0E6E6E, 0x0E6E6E)
    static let openAI = AOMInk(0x4D525C, 0x666C78, 0x3A3E46, 0x5C616C)
    static let deepSeek = AOMInk(0x4D6BFF, 0x4D6BFF, 0x2F4BDB, 0x2F4BDB)
    static let ollama = AOMInk(0x6B707A, 0x747A85, 0x4F545D, 0x646973)
    static let harness = AOMInk(0x2E5CEB, 0x3D69F0, 0x1F45BD, 0x2A52CF)
}

/// Whether the main window lets the desktop through (6.5). Read where colors
/// resolve, so it follows Reduce Transparency and Increase Contrast live.
///
/// 7.8 (Codex WIN-01): with a blue and an orange window behind it, 7.7's
/// page margin changed by 8/255 and a card by 2/255 in light mode — the
/// window read as opaque. 7.8 moved to the sidebar blur under a 32 % tint;
/// on macOS 26/27 that blur is light enough that the text of the windows
/// behind showed through the Menu Bar page as ghost words (the user, 7.8).
/// 7.9: every level keeps the heavy `underWindowBackground` blur, which
/// passes the desktop's colour but never its detail, and only the tints
/// differ. Legibility wins over the spec's ≥ 20/255 target.
enum AOMTranslucency {
    static let defaultsKey = "AOMWindowTranslucency"
    static let levelKey = "AOMWindowTranslucencyLevel"
    /// The main window lets the desktop through unless turned off.
    static let defaultOn = true

    enum Level: String, CaseIterable, Identifiable {
        case subtle, balanced, clear
        var title: String {
            switch self {
            case .subtle: return "Subtle"
            case .balanced: return "Balanced"
            case .clear: return "Clear"
            }
        }
        /// The page tint over the blur (light, dark). 9.10: thin enough to see
        /// the desktop's colour through it. Cards and modules are see-through
        /// too, a step lighter than whatever they stand on. Dark keeps more of
        /// the page: over a bright desktop its grey words fall under 4.5:1 first.
        var page: (light: CGFloat, dark: CGFloat) {
            switch self {
            case .subtle: return (0.78, 0.90)
            case .balanced: return (0.56, 0.82)
            case .clear: return (0.38, 0.74)
            }
        }
        /// The blur under everything — heavy at every level (7.9).
        var material: NSVisualEffectView.Material { .underWindowBackground }
    }

    static var level: Level {
        Level(rawValue: UserDefaults.standard.string(forKey: levelKey) ?? "") ?? .balanced
    }

    /// Pure: the page tint's alpha for these settings.
    static func pageAlpha(enabled: Bool, reduceTransparency: Bool, increaseContrast: Bool, dark: Bool,
                          level: Level = .balanced) -> CGFloat {
        guard enabled, !reduceTransparency, !increaseContrast else { return 1 }
        return dark ? level.page.dark : level.page.light
    }
}

// MARK: - Page archetypes (7.23, DeepSeek 7.21 report §5.2)

/// What kind of page a tool is, which sets how wide its column runs and
/// whether its header carries the tool's mark. Board pages summarise
/// (Workspace, System Tools, Activity); Studio pages edit one big thing;
/// Instrument pages are live controls; Flow pages are lists of rules;
/// Form pages are settings.
enum AOMPageArchetype: String, CaseIterable {
    case board, studio, instrument, flow, form

    var maxWidth: CGFloat {
        switch self {
        case .board: AOMSize.contentMaxWidth
        case .studio: 1_400
        case .instrument: 1_040
        case .flow: AOMSize.contentMaxWidth
        case .form: 960
        }
    }
}

extension AOMMainTab {
    var archetype: AOMPageArchetype {
        switch self {
        // 7.32: System Tools reads as an instrument (gauges first), Clipboard
        // as a board of cards (Oracle 1.1.2-paste-cleanshot-uiux, killer §5.3).
        case .home, .insights, .clipboard: .board
        case .capture, .menuBar: .studio
        case .audio, .tools: .instrument
        case .gestures, .folderRules, .textActions: .flow
        case .snapping, .files, .focus: .form
        }
    }
}
