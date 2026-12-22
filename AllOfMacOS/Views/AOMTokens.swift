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

    // 9.0: 28 pt page margins and 32 pt between sections (was 20 / 24): the
    // redesign gives the page more air and fewer, larger things. 16 pt inside
    // cards and at the ends of rows, so nothing sits in a card's round corner.
    static let x7: CGFloat = 28
    static let pageMargin = x7
    /// From the toolbar to the top of a page's first content, on every page,
    /// so switching pages never moves the first line up or down.
    static let pageTop = x5
    static let sectionGap: CGFloat = 28
    /// Section title ↔ its card.
    static let titleGap: CGFloat = 6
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
    static let rowSingle: CGFloat = 30
    static let rowDouble: CGFloat = 42
    /// A two-line row inside a `List`, including the list's own insets
    /// (`rowDouble` + 4). Used as the list's minimum row height so rows
    /// inserted at the top (a new copy, a new automation) are never measured short.
    static let listRowDouble: CGFloat = 42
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
    /// The sidebar's rows and the ⌘S icon rail.
    static let sidebarRow: CGFloat = 32
    /// In the smallest window, where all thirteen pages have to fit.
    static let sidebarRowShort: CGFloat = 28
    static let sidebarRail: CGFloat = 56
    /// Menu bar panel: 360 wide, tiles 76 (1×1) and 160 (2×1, 2×2).
    static let menuPanelWidth: CGFloat = 360
    static let tileUnit: CGFloat = 76
    static let tileWide: CGFloat = 160
    /// Today: the sky card's next thing, its readings' rings, and the recent
    /// captures' pictures.
    static let skyNext: CGFloat = 236
    /// The day's bar: a lane of blocks, a column of weather, the least width
    /// of one, and the light behind the hour it is.
    static let skyLane: CGFloat = 24
    static let skyColumn: CGFloat = 30
    static let skyNow: CGFloat = 3
    /// Three cards side by side under the sky from here, two from the other.
    static let todayThreeColumns: CGFloat = 900
    static let todayTwoColumns: CGFloat = 560
    static let ringSmall: CGFloat = 52
    static let ringCard: CGFloat = 108
    static let ringToday: CGFloat = 132
    static let ringHealth: CGFloat = 124
    static let focusRing: CGFloat = 232
    /// The Focus clock's week: as wide as seven bars want, and their height.
    static let focusWeek = CGSize(width: 212, height: 96)
    static let focusWeekBar: CGFloat = 18
    static let recentThumb = CGSize(width: 148, height: 92)
    /// The board: a row, its time column (the panel's is narrower) and the
    /// coloured rule that names a row's kind.
    static let boardRow: CGFloat = 52
    static let boardTime: CGFloat = 66
    static let boardTimeCompact: CGFloat = 52
    static let boardRule: CGFloat = 2
    static let boardKindRule = CGSize(width: 4, height: 30)
    /// The panel's mini ribbon.
    static let ribbonMini: CGFloat = 28
    /// The context dot on AOM's menu bar mark (4 pt) and its inset.
    static let menuContextDot: CGFloat = 4
    static let menuContextDotInset: CGFloat = 3
    /// The context's disc in the sidebar's footer.
    static let contextDisc: CGFloat = 20
    /// Today's quick actions: the least width of one.
    static let todayChip: CGFloat = 150
    /// A place in All Tools: two lines of what it is for, and all twelve in
    /// the smallest window.
    static let directoryRow: CGFloat = 70
    /// The narrowest System Tools health card that also shows the four meters.
    static let healthMeters: CGFloat = 300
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
    static let recapHeatCell: CGFloat = 22
    static let recapHeatLabel: CGFloat = 76
    static let recapExportWidth: CGFloat = 760
    /// Capture cards (bottom-left stack of three) and clipboard strip cards.
    static let captureCard: CGFloat = 220
    static let captureCardLimit = 3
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
    /// Tool page header: pageTitle, a status pill and up to three actions.
    static let toolHeaderActions = 3
    /// The island's status dot, value bar and action capsule.
    static let islandDot: CGFloat = 8
    static let islandBar = CGSize(width: 40, height: 4)
    static let islandCapsule: CGFloat = 24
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
enum AOMFont {
    /// Large Title (26) bold: a page that opens with a sentence of its own.
    /// 9.0, second pass: SF Pro at its own width. Expanded (the first pass)
    /// read as heavy and strange next to macOS's type.
    static let pageDisplay = Font.system(.largeTitle, design: .rounded).weight(.bold)
    /// The greeting on Today and the title on a hero card: the one line per
    /// page above Large Title (`AOMDisplaySize.greeting`).
    static let greeting = Font.system(size: AOMDisplaySize.greeting, weight: .bold, design: .rounded)
    /// Every figure is SF Rounded with steady digits (HIG Typography: rounded
    /// "echoes soft UI"; Fitness, Batteries, Things and Fantastical set
    /// theirs so). A board row's time.
    static let boardValue = Font.system(.title2, design: .rounded).weight(.semibold).monospacedDigit()
    /// The island's compact figures (42:10, 37).
    static let islandCompact = Font.system(.body, design: .rounded).weight(.semibold).monospacedDigit()
    /// Recap's big numbers and a ring's value.
    static let recapNumber = Font.system(size: AOMDisplaySize.number, weight: .bold, design: .rounded).monospacedDigit()
    /// The Focus ring's clock.
    static let ringClock = Font.system(size: AOMDisplaySize.clock, weight: .semibold, design: .rounded).monospacedDigit()
    /// Title (22) semibold: large glyphs only (empty-state and thumbnail placeholders).
    static let hero = Font.title.weight(.semibold)
    /// 9.0: a tool page's name beside its icon tile: Title (22) bold, rounded.
    static let toolTitle = Font.system(.title, design: .rounded).weight(.bold)
    /// 9.0: a card's title: Title 2 (17) bold, rounded.
    static let cardTitle = Font.system(.title2, design: .rounded).weight(.bold)
    /// 9.0: the temperature on Today's sky.
    static let temperature = Font.system(size: AOMDisplaySize.temperature, weight: .semibold, design: .rounded)
    /// Title 3 (15) medium: onboarding steps, editor and sheet titles.
    static let title = Font.title3.weight(.medium)
    /// Title 2 (17) semibold: page and discovery headings.
    static let pageTitle = Font.system(.title2, design: .rounded).weight(.bold)
    /// Title 2 (17) regular: the text of Workspace's command field (7.48).
    static let command = Font.title2
    /// Body (13) semibold: a status sentence (a module page's, a compact card's).
    static let pageStatus = Font.body.weight(.semibold)
    /// 7.46: section titles ("Needs attention", "Rules") sit above their group
    /// in the label colour, a size up (Title 3, semibold); the count stays secondary.
    static let section = Font.system(.title3, design: .rounded).weight(.bold)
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
    /// Subheadline (11) medium: badges and keycaps, never sentences (8.4: was 10).
    static let badge = Font.subheadline.weight(.medium)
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
    static let timestamp = Font.subheadline.monospacedDigit()
    /// 7.23: Quick Entry's one field (Title 3, 15).
    static let entry = Font.title3
    /// 7.23 (DeepSeek design reference §4): calculator answers, right-aligned figures.
    static let monoNumber = Font.system(.title3, design: .monospaced).weight(.medium)
    /// 7.30 (design spec v2, hierarchy): the one large element of a page or
    /// tool window — its object, number or state — at Title (22 pt).
    static let focus = Font.system(.title, design: .rounded).weight(.bold)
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
    /// 9.0: the temperature on Today's sky, and its symbol.
    static let temperature: CGFloat = 56
    static let weatherGlyph: CGFloat = 44
    static let hourGlyph: CGFloat = 17
    /// 9.0: the time left inside the Focus ring.
    static let clock: CGFloat = 52
    /// A meeting alert over the whole screen.
    static let alertGlyph: CGFloat = 44
    static let alertTitle: CGFloat = 34
}

/// 9.0, last pass: rounder throughout ("too angular", the owner). Buttons,
/// fields, chips and segments are capsules; a card is 24 and a hero 32, as in
/// Health and Weather; what sits inside is concentric.
enum AOMRadius {
    /// Keycaps, tiny chips.
    static let keycap: CGFloat = 6
    /// Thumbnails and wells inside cards; minimum concentric radius.
    static let control: CGFloat = 10
    /// Layout diagrams and previews inside panes, a list row's selection.
    static let well: CGFloat = 14
    /// Panes (groups of rows), section groups.
    static let card: CGFloat = 24
    /// The menu bar panel, large HUDs, floating panels.
    static let panel: CGFloat = 28
    /// A menu bar panel tile, a quick action.
    static let tile: CGFloat = 22
    /// A hero card, one per page.
    static let hero: CGFloat = 32
    /// The island opened to its rows.
    static let islandExpanded: CGFloat = 30
    static let floatingPanel: CGFloat = 26
    static let launcherFrame: CGFloat = 30
    /// Dashed drop zones, a day's bar inside the sky card.
    static let dropZone: CGFloat = 20
    /// Object cards (a clip, a capture, a tile).
    static let object: CGFloat = 22

    /// HUDs, toasts and the recording bar.
    static let hud = panel
    /// Control strips floating over the screen.
    static let bar = card

    /// Inner radius that stays concentric inside `outer` at `inset`, never below `control`.
    static func concentric(_ outer: CGFloat, inset: CGFloat) -> CGFloat { max(control, outer - inset) }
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
    static let lighterEdge = Color(nsColor: .controlHighlightColor)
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
    /// Pressed panes.
    static let surfacePressed = Color.aomDynamic(light: NSColor(srgbRed: 0.945, green: 0.945, blue: 0.953, alpha: 1),
                                                 dark: NSColor(srgbRed: 0.220, green: 0.220, blue: 0.220, alpha: 1))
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
    /// 0.5 pt edges; 1 pt with Increase Contrast or Show Borders.
    static let hairline = Color(nsColor: .separatorColor)
    /// Edges under Increase Contrast.
    static let strongLine = Color(nsColor: .secondaryLabelColor)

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
        case .info: return AOMColor.accent
        case .neutral: return AOMColor.textSecondary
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

// MARK: - Modules (identity hues and symbols)

/// 9.0 (second pass): the two colours of an icon tile, lighter above. A tile
/// says *which tool* where a person looks for one — the sidebar, Settings,
/// the launcher, the menu bar panel — as System Settings and the coloured
/// sidebar of macOS 27 do. Buttons, switches and selection keep the accent.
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
    var tile: LinearGradient { LinearGradient(colors: [topColor, bottomColor], startPoint: .top, endPoint: .bottom) }
    /// A page's hero: the same two colours corner to corner.
    var hero: LinearGradient { LinearGradient(colors: [topColor, bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing) }

    /// 9.0: a page's own light, strongest behind the toolbar and gone after
    /// `washHeight`. Text over it keeps 4.5:1 (AOM90ThemeTests).
    static let washHeight: CGFloat = 380
    static func washAlpha(dark: Bool) -> Double { dark ? 0.24 : 0.28 }
    func wash(dark: Bool) -> LinearGradient {
        let color = dark ? bottomColor : topColor
        return LinearGradient(colors: [color.opacity(Self.washAlpha(dark: dark)), color.opacity(0)], startPoint: .top, endPoint: .bottom)
    }

    // Behind white type: 4.5:1 on both ends.
    static let roseHero = AOMTint(0xD13A6E, 0x7E2A66)
    static let indigoHero = AOMTint(0x5B54D6, 0x352F8F)

    /// 9.0: Today's own light follows the sky's.
    static func daylight(_ phase: AOMDaySky.Phase) -> AOMTint {
        switch phase {
        case .night: .indigo
        case .dawn: .sunrise
        case .day: .blue
        case .golden: .orange
        case .dusk: .purple
        }
    }

    /// 9.0: a block of the day on Today's sky, 4.5:1 under its white name.
    static func skyBlock(_ kind: AOMRibbonBlock.Kind) -> UInt32 {
        switch kind {
        case .classwork: 0x2A6FDE
        case .focus: 0x6A5FEC
        case .event: 0xC8501A
        case .recording: 0xD0342C
        case .automation: 0x5E6470
        }
    }

    /// The desktop in Window Tiling's display map: a plain dusk, no wallpaper of anyone's.
    static let desktop = AOMTint(0x6FA8F5, 0xA07BE6)

    static let sunrise = AOMTint(0xFFB54D, 0xFF6B52)
    static let rose = AOMTint(0xFF7E9F, 0xEA3A6E)
    static let purple = AOMTint(0xC583FF, 0x8E47E6)
    static let orange = AOMTint(0xFF9F63, 0xEE612C)
    static let teal = AOMTint(0x46D6C7, 0x0F9F92)
    static let blue = AOMTint(0x62AEFF, 0x1D70F0)
    static let graphite = AOMTint(0xA8ABB4, 0x6F737D)
    static let sky = AOMTint(0x57CDF2, 0x1596CC)
    static let amber = AOMTint(0xFFC552, 0xF0930F)
    static let green = AOMTint(0x55D893, 0x18A263)
    static let indigo = AOMTint(0x9490FF, 0x5C55E6)
    static let fuchsia = AOMTint(0xFF8BD0, 0xE0469F)
    static let steel = AOMTint(0x93AACA, 0x5A7398)
    static let ink = AOMTint(0x5A5D66, 0x24262C)
    static let red = AOMTint(0xFF8278, 0xE5382F)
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
    var hue: Color {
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

    /// 9.0: the icon tile's two colours.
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
    /// 9.0: icon tiles — a sidebar or settings row's, a launcher row's, a
    /// quick action's, and a hero's.
    static let sidebarTile: CGFloat = 22
    static let launcherTile: CGFloat = 28
    static let actionTile: CGFloat = 38
    static let headerTile: CGFloat = 52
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
        /// The page tint over the blur (light, dark). 9.0: bright enough to
        /// read as a white page in Light, and in Dark always below the cards,
        /// which a thinner tint over a bright desktop turned into wells.
        var page: (light: CGFloat, dark: CGFloat) {
            switch self {
            case .subtle: return (0.84, 0.96)
            case .balanced: return (0.70, 0.92)
            case .clear: return (0.50, 0.87)
            }
        }
        /// The blur under everything — heavy at every level (7.9).
        var material: NSVisualEffectView.Material { .underWindowBackground }
    }

    static var level: Level {
        Level(rawValue: UserDefaults.standard.string(forKey: levelKey) ?? "") ?? .balanced
    }

    static var pageAlphaLight: CGFloat { level.page.light }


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
