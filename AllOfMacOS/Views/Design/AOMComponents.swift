import AOMCore
import AppKit
import SwiftUI

// AOM components: one implementation per job (ux-refs-3.3.3 §b.5, e.1–e.7).
//
//   AOMPage            standard page scroll: the page's wash, 28 pt margins, a centred column, 32 pt between sections
//   AOMPageHeader      icon tile · name and state · one sentence · trailing controls
//   AOMSection         section title above an opaque card, optional ⓘ and footer under the card
//   AOMSettingRow      label · optional secondary line · trailing control · optional ⓘ popover
//   AOMToggleRow       AOMSettingRow with a switch
//   AOMInfoButton      the ⓘ popover (≤ 3 sentences) that replaces caption walls
//   AOMStatusPill      glyph or dot + a few words in a semantic tone
//   AOMModuleBadge     a module's icon tile
//   AOMNotice          inline warning/error banner with one verb button
//   AOMEmptyState      ContentUnavailableView wrapper (AOMDesignSystem.swift)
//   aomDestructive()   the destructive button style (role + red label, never prominent)
//
// Each one owns its edge cases (long text, empty detail, disabled state,
// Increase Contrast, Show Borders, focus and VoiceOver), so pages compose them
// instead of restyling rows and headings locally.

// MARK: - Page

/// Isolated UI previews can open a page scrolled to its end
/// (`--aom-preview-scroll-bottom`), so long pages are reviewed in screenshots.
enum AOMPreviewHooks {
    static var scrollAnchor: UnitPoint? {
        AOMUIPreview.isActive && ProcessInfo.processInfo.arguments.contains("--aom-preview-scroll-bottom") ? .bottom : nil
    }

    /// `--aom-preview-pointer`: what comes with the pointer is there without it.
    static let showsPointer = AOMUIPreview.isActive && ProcessInfo.processInfo.arguments.contains("--aom-preview-pointer")

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// `--aom-preview-scroll-to focus.idle` opens a page at the section with
    /// that id, wherever the sections above it end.
    static let section: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard AOMUIPreview.isActive, let flag = args.firstIndex(of: "--aom-preview-scroll-to"),
              args.indices.contains(flag + 1) else { return nil }
        return args[flag + 1]
    }()
#endif
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
private struct AOMPreviewSectionInView: ViewModifier {
    func body(content: Content) -> some View {
        if let section = AOMPreviewHooks.section {
            ScrollViewReader { reader in
                content.task {
                    // The page is lazy: a section below gets its real height,
                    // and with it its place, as it comes near.
                    for _ in 0..<10 {
                        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                        reader.scrollTo(section, anchor: .top)
                    }
                }
            }
        } else {
            content
        }
    }
}
#endif

/// The standard page (e.1): one vertical scroll view on the canvas, content
/// in a column at most 860 pt wide (centred beyond) with 20 pt margins and
/// 18 pt between sections. Controls in the page are small; a page's one
/// primary action asks for `.regular` itself. The page name lives in the
/// toolbar (`navigationTitle`), never repeated here.
struct AOMPage<Content: View>: View {
    /// Nil: the page archetype's width (7.23).
    var maxWidth: CGFloat?
    var spacing: CGFloat = AOMSpace.sectionGap
    @ViewBuilder var content: Content
    @Environment(\.aomPageTab) private var pageTab

    init(maxWidth: CGFloat? = nil, spacing: CGFloat = AOMSpace.sectionGap,
         @ViewBuilder content: () -> Content) {
        self.maxWidth = maxWidth
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder var body: some View { if aomOldPages { oldPage } else { newPage } }
    private var newPage: some View {
        // The page's own width, whether a bar stands beside it or not.
        GeometryReader { room in
            ScrollView {
                // Lazy: a page builds only the sections on screen, so opening it
                // no longer creates every switch, pop-up and chart below the fold.
                LazyVStack(alignment: .leading, spacing: spacing) { content }
                    // 8.4 (design-8.4 R1): pages default to regular controls;
                    // inspectors, list rows and logs keep their own small size.
                    .controlSize(.regular)
                    .frame(maxWidth: maxWidth ?? pageTab?.archetype.maxWidth ?? AOMSize.contentMaxWidth, alignment: .leading)
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .padding(.top, AOMSpace.pageTop)
                    .padding(.bottom, AOMSpace.pageMargin)
                    .aomSteadyWidth(in: room.size.width)
            }
            // Created without scrollers, so AOMScrollChromePolicy has nothing
            // to change (its change re-laid out the whole page a second later).
            .scrollIndicators(.automatic)
            .defaultScrollAnchor(AOMPreviewHooks.scrollAnchor)
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .modifier(AOMPreviewSectionInView())
#endif
            .aomScrollEdge()
        }
        .aomPageGround()
    }
    private var oldPage: some View {
        ScrollView {
            // Lazy: a page builds only the sections on screen, so opening it
            // no longer creates every switch, pop-up and chart below the fold.
            LazyVStack(alignment: .leading, spacing: spacing) { content }
                // 8.4 (design-8.4 R1): pages default to regular controls;
                // inspectors, list rows and logs keep their own small size.
                .controlSize(.regular)
                .frame(maxWidth: maxWidth ?? pageTab?.archetype.maxWidth ?? AOMSize.contentMaxWidth, alignment: .leading)
                .padding(.horizontal, AOMSpace.pageMargin)
                .padding(.top, AOMSpace.pageTop)
                .padding(.bottom, AOMSpace.pageMargin)
                .frame(maxWidth: .infinity)
        }
        // Created without scrollers, so AOMScrollChromePolicy has nothing
        // to change (its change re-laid out the whole page a second later).
        .scrollIndicators(.automatic)
        .defaultScrollAnchor(AOMPreviewHooks.scrollAnchor)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .modifier(AOMPreviewSectionInView())
#endif
        .aomScrollEdge()
        .aomPageGround()
    }
}
let aomOldPages = ProcessInfo.processInfo.environment["AOM_X"] == "old"

extension View {
    /// The content of a scroll view `width` wide, in its middle and as wide
    /// with a scroll bar as without one. 9.19: macOS's wide bar (a mouse, or
    /// "Show scroll bars: Always") takes its room from the content. A page
    /// about as high as its window got the bar, became narrower, and its lazy
    /// column guessed its height anew, too low: the bar went, the page became
    /// wider and too high again. They took turns in every layout of the
    /// window, behind other pages too, and each press waited for them. With
    /// "Always" the bar has its room from the start; otherwise it lies over
    /// the margin until `AOMScrollChromePolicy` makes it thin.
    func aomSteadyWidth(in width: CGFloat, alwaysShown: Bool = AOMScrollBars.alwaysShown) -> some View {
        Group { if aomOldPages { frame(maxWidth: .infinity) } else {
        frame(maxWidth: .infinity)
            .frame(width: max(0, width - (alwaysShown ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0)))
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        } }
    }
}

/// The content column of a Settings pane or sheet of its own (Permissions,
/// Shortcuts, AI, Backups): `AOMSize.settingsColumn` wide with the page
/// margins, in the middle of a wider window, where the pane's header and the
/// rows of the other panes stand. Apply inside its scroll view.
extension View {
    func aomSettingsSheetContent() -> some View {
        frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
            .padding(.horizontal, AOMSpace.pageMargin)
            .padding(.top, AOMSpace.x3)
            .padding(.bottom, AOMSpace.pageMargin)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Page header

/// A short status: words plus a tone (and optionally a glyph).
struct AOMStatus: Equatable {
    var text: String
    var tone: AOMTone
    var symbol: String?
    var semanticID: AOMHeaderContentID? = nil

    init(_ text: String, tone: AOMTone, symbol: String? = nil) {
        self.text = text
        self.tone = tone
        self.symbol = symbol
    }
}

/// Shared module header: one line of context, status and controls on a page
/// (9.4), a heading above them in a pane or an editor of its own. Long explanations remain readable at the
/// minimum window width. `help` adds optional supplemental information.
struct AOMPageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var status: AOMStatus?
    var help: String?
    @ViewBuilder var trailing: Trailing
    var headlineID: AOMHeaderContentID? = nil
    var subtitleID: AOMHeaderContentID? = nil
    @Environment(\.aomToolbarSubtitleID) private var toolbarSubtitleID

    /// Draw the page's identity mark (5.0). Sub-headers inside an editor or
    /// a detail pane pass false, so a page shows its mark once.
    var identity = true
    @Environment(\.aomPageTab) private var pageTab
    @Environment(\.aomTitleInset) private var titleInset

    init(_ title: String, subtitle: String? = nil,
         status: AOMStatus? = nil, help: String? = nil, identity: Bool = true,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.help = help
        self.identity = identity
        self.trailing = trailing()
    }

    var body: some View {
        // 9.4: a page's own header is one line — what it is doing, in one
        // sentence, its state and its controls. The name stands in the toolbar
        // above it and in the sidebar beside it, so it isn't written a third
        // time, and the page starts on the thing it works on.
        // When the controls don't fit beside the words they move underneath.
        if identity, pageTab != nil {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: AOMSpace.x4) {
                    toolText.frame(minWidth: 220, idealWidth: 320, maxWidth: .infinity, alignment: .leading)
                    trailingControls
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    toolText.frame(maxWidth: .infinity, alignment: .leading)
                    trailingControls
                }
            }
            .frame(minHeight: AOMIcon.hitArea)
            .accessibilityElement(children: .contain)
        } else {
            compact
        }
    }

    private var toolbarIDs: [AOMHeaderContentID] {
        guard identity, let pageTab else { return [] }
        return [.pageTitle(pageTab), toolbarSubtitleID].compactMap { $0 }
    }

    private var shownHeadline: String? {
        AOMHeaderDedup.visible(title, id: headlineID, alreadyShown: toolbarIDs)
    }

    private var shownStatus: AOMStatus? {
        guard let status, AOMHeaderDedup.visible(status.text, id: status.semanticID,
                                                 alreadyShown: toolbarIDs + [headlineID].compactMap { $0 }) != nil else { return nil }
        return status
    }

    private var shownSubtitle: String? {
        AOMHeaderDedup.visible(subtitle, id: subtitleID, alreadyShown: toolbarIDs + [headlineID, shownStatus?.semanticID].compactMap { $0 })
    }

    /// A title that is only the page's name is left to the toolbar. One that
    /// says more ("3 h 24 m tracked", "Selection Bar") starts the line.
    private var ownHeadline: String? {
        guard let headline = shownHeadline, headline != pageTab?.title else { return nil }
        return headline
    }

    /// The sentence says what the tool does or what to do next, so it is guide
    /// text (4.5:1); the longer explanation sits behind ⓘ.
    private var toolText: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            if let headline = ownHeadline {
                Text(headline).font(AOMFont.section).foregroundStyle(AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
            }
            if let status = shownStatus { AOMStatusPill(status.text, tone: status.tone, symbol: status.symbol) }
            if let subtitle = shownSubtitle, !subtitle.isEmpty {
                Text(guide: subtitle).font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    // The page's heading for VoiceOver still names the page.
                    .accessibilityLabel(ownHeadline == nil ? Text("\(title). \(subtitle)") : Text(subtitle))
                    .accessibilityAddTraits(ownHeadline == nil ? .isHeader : [])
            }
            if let help { AOMInfoButton(help, topic: title) }
        }
    }

    private func headline(font: Font) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if let headline = shownHeadline {
                Text(headline).font(font).foregroundStyle(AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if let status = shownStatus { AOMStatusPill(status.text, tone: status.tone, symbol: status.symbol) }
            if let help { AOMInfoButton(help, topic: title) }
        }
    }

    private var trailingControls: some View {
        HStack(spacing: AOMSpace.x2) { trailing }.controlSize(.regular).fixedSize()
    }

    private var compact: some View {
        HStack(alignment: .center, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                headline(font: AOMFont.pageTitle)
                if let subtitle = shownSubtitle, !subtitle.isEmpty {
                    Text(guide: subtitle).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: AOMSpace.x2) { trailing }.controlSize(.regular).fixedSize()
        }
        .frame(minHeight: AOMSize.rowDetail)
        .padding(.horizontal, titleInset)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Section

/// A section title in title case (7.46: semibold, a size up, in the label
/// colour; the count stays secondary) with an optional count or detail in Caption and a
/// trailing accessory such as `AOMCardLink("View All")`, on the card's edge or the
/// rows' (`aomTitleInset`). `help` becomes the title's tooltip.
struct AOMSectionTitle<Accessory: View>: View {
    let title: String
    var detail: String?
    var help: String?
    @ViewBuilder var accessory: Accessory
    @Environment(\.aomTitleInset) private var inset

    init(_ title: String, detail: String? = nil, help: String? = nil,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.help = help
        self.accessory = accessory()
    }

    var body: some View {
        // 7.36: the title, its detail and the accessory share one line when
        // they fit. When they don't ("What It Would Do Now" beside "Would act
        // on 1 of 1 it…" at 980 pt), the detail moves under the title and
        // wraps; nothing in the header is cut.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                titleText
                detailText(lines: 1)
                Spacer(minLength: AOMSpace.x2)
                accessory
            }
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    titleText
                    detailText(lines: AOMSectionTitleText.detailLines)
                }
                Spacer(minLength: AOMSpace.x2)
                accessory
            }
        }
        .padding(.horizontal, inset)
        .frame(minHeight: AOMSize.sectionTitleHeight)
    }

    /// A title wraps to a second line before it is cut.
    private var titleText: some View {
        Text(title)
            .aomText(inset == 0 ? AOMFont.cardTitle : AOMFont.section, AOMColor.text)
            .lineLimit(AOMSectionTitleText.lines)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            .accessibilityAddTraits(.isHeader)
            .help(help ?? "")
    }

    @ViewBuilder private func detailText(lines: Int) -> some View {
        if let detail, !detail.isEmpty {
            // 7.14: a bare count is a capsule, like the sidebar's badges.
            let isCount = detail.allSatisfy(\.isNumber)
            Text(detail)
                .aomText(isCount ? AOMFont.caption.weight(.semibold) : AOMFont.caption, AOMColor.textGuide)
                .monospacedDigit()
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: lines > 1)
                .padding(.horizontal, isCount ? AOMSpace.x1 + AOMSpace.x0_5 : 0)
                .padding(.vertical, isCount ? 1 : 0)
                .background(isCount ? AOMColor.sunken : .clear, in: Capsule())
        }
    }
}

/// One section (e.2): the title sits above an opaque card (radius 10, surface
/// fill, no outline unless Increase Contrast or Show Borders is on), 6 pt
/// apart; the footer (at most 2 lines of Caption, inset like the title) sits
/// under the card. Use `padding: 0` (the default) when the card holds rows,
/// `AOMSpace.cardPadding` for free content. A card holds one topic and at most
/// 8 rows; never nest a card inside a card.
struct AOMSection<Content: View, Accessory: View>: View {
    var title: String?
    var detail: String?
    var help: String?
    var footer: String?
    var padding: CGFloat
    /// Grow to the height offered, content at the top (cards sharing a grid
    /// row line up; a tool's results fill its window).
    var fillsHeight: Bool
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @Environment(\.aomInSectionCard) private var inCard
    @Environment(\.aomFoldedSections) private var folded
    @Environment(\.aomTitleInset) private var inset
    @State private var isOpen = false

    init(_ title: String? = nil, detail: String? = nil, help: String? = nil, footer: String? = nil,
         padding: CGFloat = 0, fillsHeight: Bool = false,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.help = help
        self.footer = footer
        self.padding = padding
        self.fillsHeight = fillsHeight
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        if let title, let names = folded[title] {
            VStack(alignment: .leading, spacing: 0) {
                AOMDisclosureRows(title, detail: names, isExpanded: $isOpen) { content }
                    .environment(\.aomFoldedSections, [:])
            }
            .padding(.vertical, AOMSpace.x1)
            .overlay(alignment: .top) { AOMRowDivider().allowsHitTesting(false) }
            .accessibilityElement(children: .contain)
        } else { section }
    }

    private var section: some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            if let title {
                AOMSectionTitle(title, detail: detail, help: help) { accessory }
            }
            VStack(alignment: .leading, spacing: 0) {
                content
                if fillsHeight { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .aomCard(padding: padding)
            if let footer, !footer.isEmpty {
                Text(footer)
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, inset)
            }
        }
        .frame(maxHeight: fillsHeight ? .infinity : nil, alignment: .top)
        .padding(.top, inCard && title != nil ? AOMSpace.x2 : 0)
        .overlay(alignment: .top) {
            if inCard && title != nil { AOMRowDivider().allowsHitTesting(false) }
        }
        .accessibilityElement(children: .contain)
    }
}

extension EnvironmentValues {
    /// How far a section's title and footer stand in from its card. On a page of
    /// the main window they start on the card's edge, where the header and every
    /// other thing on the page starts (9.10); inside a card, in Settings and in a
    /// tool's window they stand over the rows' words.
    var aomTitleInset: CGFloat { aomPageTab != nil && !aomInSectionCard ? 0 : AOMSpace.rowInset }
}

private struct AOMFoldedSectionsKey: EnvironmentKey { static let defaultValue: [String: String] = [:] }

extension EnvironmentValues {
    /// Sections of a long page that start as one line, by title, with the names
    /// of the settings inside (9.4, U12: "Advanced" said nothing of them).
    var aomFoldedSections: [String: String] {
        get { self[AOMFoldedSectionsKey.self] }
        set { self[AOMFoldedSectionsKey.self] = newValue }
    }
}

/// A changed setting's way back, drawn after its row's title (9.4). At the end
/// of the row it took room beside the control, and only rows that keep a value
/// had that room: the switches of a card didn't stand in one line.
struct AOMSettingWayBack {
    let title: String
    let isChanged: Bool
    let putBack: () -> Void

    var button: some View {
        Button(action: putBack) {
            Image(systemName: "arrow.uturn.backward")
                .aomText(AOMFont.caption, AOMColor.textGuide)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Back to the default")
        .accessibilityLabel("Put \(title) back to its default")
    }
}

/// Whether a row with the setting's title took the way back in.
struct AOMWayBackTaken: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Where a row's title starts and whether it draws the line over itself, for
/// the line its card draws between what it holds.
struct AOMRowStart {
    let top: Anchor<CGPoint>
    let inset: CGFloat
    let hasLine: Bool
}

struct AOMRowStarts: PreferenceKey {
    static let defaultValue: [AOMRowStart] = []
    static func reduce(value: inout [AOMRowStart], nextValue: () -> [AOMRowStart]) { value += nextValue() }
}

/// 9.16: the line over one item of a card. Two stood there, one a point below
/// the other, where the item's own first row had a line already.
struct AOMItemLine: ViewModifier {
    let isFirst: Bool

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(AOMRowStarts.self, alignment: .top) { rows in
            if !isFirst {
                GeometryReader { item in
                    let first = rows.first { item[$0.top].y < 2 }
                    if first?.hasLine != true { AOMRowDivider(inset: first?.inset ?? AOMSpace.rowInset) }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

private struct AOMSettingWayBackKey: EnvironmentKey { static let defaultValue: AOMSettingWayBack? = nil }
private struct AOMPlainRowsKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// 9.16: rows without a picture, as Settings has them. Where some rows of
    /// a card had one and some had none, their titles stood on two lines.
    var aomPlainRows: Bool {
        get { self[AOMPlainRowsKey.self] }
        set { self[AOMPlainRowsKey.self] = newValue }
    }

    var aomSettingWayBack: AOMSettingWayBack? {
        get { self[AOMSettingWayBackKey.self] }
        set { self[AOMSettingWayBackKey.self] = newValue }
    }
}

/// An inset hairline between rows of a card.
struct AOMRowDivider: View {
    var inset: CGFloat = AOMSpace.rowInset
    var trailingInset: CGFloat = AOMSpace.rowInset
    /// 9.10: on a page the space between rows parts them; a line under each
    /// made it look ruled. Settings and sheets, whose rows are lower, keep theirs.
    @Environment(\.aomPageTab) private var page
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        AOMDivider().opacity(page == nil || contrast == .increased ? 1 : 0)
            .padding(.leading, inset)
            .padding(.trailing, trailingInset)
            .accessibilityHidden(true)
    }
}

// MARK: - Setting row

/// One settings row (e.3): optional 16 pt symbol (Callout, secondary), a
/// title (Body, sentence case, no colon), an optional one-line description
/// (Caption), an optional ⓘ with the longer explanation, and the control at
/// the trailing edge at small size (switches mini). 30 pt tall, 40 pt with a
/// description (3 pt above and below). Dependent options pass `indent: true`
/// and are disabled, not hidden, while their parent switch is off.
///
///     AOMSection("Title-bar Snap", help: "…") {
///         AOMToggleRow("Title-bar snap", isOn: $enabled)
///         AOMSettingRow("Swipe sensitivity", help: "How far you swipe before a window moves.") {
///             Picker("Swipe sensitivity", selection: $sensitivity) { … }
///         }
///         .disabled(!enabled)
///     }
struct AOMSettingRow<Control: View>: View {
    let title: String
    var detail: String?
    var symbol: String?
    var help: String?
    var indent = false
    /// Draw the inset hairline above the row (hidden automatically for the
    /// first row of an `AOMSection`).
    var showsDivider = true
    /// 7.34 (UX-04, Settings' former `HubRowShell`): clicking the label side
    /// performs this, so a switch row flips its switch from its title.
    var onLabelTap: (() -> Void)?
    /// Nil where the end of the sentence is what matters (what fails without
    /// a permission).
    var detailLines: Int?
    @ViewBuilder var control: Control
    @Environment(\.aomSettingWayBack) private var wayBack
    @Environment(\.aomModules) private var modules
    @Environment(\.aomPlainRows) private var plain

    init(_ title: String, detail: String? = nil, symbol: String? = nil, indent: Bool = false,
         help: String? = nil, showsDivider: Bool = true, onLabelTap: (() -> Void)? = nil,
         detailLines: Int? = AOMSettingRowText.detailLines, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.help = help
        self.indent = indent
        self.showsDivider = showsDivider
        self.onLabelTap = onLabelTap
        self.detailLines = detailLines
        self.control = control()
    }

    private var hasDetail: Bool { !(detail ?? "").isEmpty }
    /// 9.16: what belongs to a row stands under that row's title. One with no
    /// symbol was indented to a little before it.
    private var picture: String? { plain ? nil : symbol }
    private var indentation: CGFloat {
        !indent ? 0 : picture == nil ? AOMSpace.rowSymbolInset - AOMSpace.rowInset : AOMSpace.x5
    }
    private var leadingInset: CGFloat {
        (picture == nil ? AOMSpace.rowInset : AOMSpace.rowSymbolInset) + indentation
    }

    var body: some View {
        Group { if modules { module } else { row } }
            .accessibilityElement(children: .contain)
            .preference(key: AOMWayBackTaken.self, value: wayBack?.title == title)
            .anchorPreference(key: AOMRowStarts.self, value: .top) { [AOMRowStart(top: $0, inset: leadingInset, hasLine: showsDivider)] }
    }

    /// 9.10: on a capsule of its own among the others of its section.
    private var module: some View {
        // 9.15: the gaps of `AOMModuleFace`, beside which it stands.
        HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
            if let symbol { AOMModuleDisc(symbol: symbol) }
            words.frame(minWidth: AOMSize.moduleWords, alignment: .leading)
                .contentShape(Rectangle()).modifier(AOMLabelTap(action: onLabelTap))
            Spacer(minLength: AOMSpace.x1)
            control
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .fixedSize()
        }
        .padding(.leading, symbol == nil ? AOMSpace.x5 : (AOMSize.module - AOMSize.moduleDisc) / 2)
        .padding(.trailing, AOMSpace.x4)
        .padding(.vertical, AOMSpace.x2)
        .aomModuleGround()
    }

    private var row: some View {
        HStack(alignment: .center, spacing: AOMSpace.rowGap) {
            label.contentShape(Rectangle()).modifier(AOMLabelTap(action: onLabelTap))
            Spacer(minLength: AOMSpace.x2)
            control
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
                // 8.4 (design-8.4 R1): regular pop-ups and steppers.
                .controlSize(.regular)
                .fixedSize()
        }
        .padding(.leading, AOMSpace.rowInset + indentation)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.rowPadding)
        .frame(minHeight: hasDetail ? AOMSize.rowDetail : AOMSize.rowStandard)
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: leadingInset) }
        }
        .contentShape(Rectangle())
    }

    private var label: some View {
        HStack(alignment: .center, spacing: AOMSpace.rowGap) {
            if let picture {
                // 5.0: a System Settings row icon in the page's hue.
                AOMRowIcon(symbol: picture)
            }
            words
        }
        .layoutPriority(1)
    }

    private var words: some View {
        Group {
            VStack(alignment: .leading, spacing: modules ? 1 : AOMSpace.x0_5) {
                HStack(alignment: .center, spacing: AOMSpace.x1) {
                    Text(guide: title)
                        .aomText(modules ? AOMFont.headline.weight(.semibold) : AOMFont.body, AOMColor.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    // 9.15: no taller than its line either; rows with one stood
                    // their words further apart than the rows beside them.
                    if let help { AOMInfoButton(help, topic: title).padding(.vertical, -AOMSpace.x1) }
                    if let wayBack, wayBack.title == title, wayBack.isChanged {
                        // No taller than the line it stands in.
                        wayBack.button.padding(.vertical, -AOMSpace.x2)
                    }
                }
                if let detail, hasDetail {
                    // 7.36 (Web Interface Guidelines, content handling): a
                    // description wraps to a second line in a narrow column
                    // instead of losing its end ("…never while the shelf is st…").
                    // 7.41 (contrast): a row's detail is its condition or how
                    // to use it ("Shake the pointer…"): 3.95:1 in light before.
                    Text(guide: detail)
                        .aomText(modules ? AOMFont.callout : AOMFont.caption, AOMColor.textGuide)
                        .lineLimit(modules ? 3 : detailLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .layoutPriority(1)
    }
}

/// 7.62 (halving report V1): a picker over a collection — the
/// `Picker { ForEach(…) { … } }` that settings rows and forms repeated.
/// Its label, as a Picker's, is what VoiceOver reads when the row hides it.
struct AOMPicker<Data: RandomAccessCollection, ID: Hashable, Selection: Hashable, Row: View>: View {
    let label: Text
    @Binding var selection: Selection
    let data: Data
    let id: KeyPath<Data.Element, ID>
    let row: (Data.Element) -> Row

    var body: some View {
        Picker(selection: $selection) { ForEach(data, id: id, content: row) } label: { label }
    }
}

extension AOMPicker {
    init(_ title: LocalizedStringKey, selection: Binding<Selection>, _ data: Data, id: KeyPath<Data.Element, ID>,
         @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.init(label: Text(title), selection: selection, data: data, id: id, row: row)
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, selection: Binding<Selection>, _ data: Data, id: KeyPath<Data.Element, ID>,
                            @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.init(label: Text(title), selection: selection, data: data, id: id, row: row)
    }
}

extension AOMPicker where Data.Element: Identifiable, ID == Data.Element.ID {
    init(_ title: LocalizedStringKey, selection: Binding<Selection>, _ data: Data,
         @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.init(label: Text(title), selection: selection, data: data, id: \.id, row: row)
    }

    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, selection: Binding<Selection>, _ data: Data,
                            @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.init(label: Text(title), selection: selection, data: data, id: \.id, row: row)
    }
}

/// How much of a row's text shows before it truncates.
enum AOMSettingRowText {
    static let detailLines = 2
}

/// How many lines a section title takes before it truncates.
enum AOMSectionTitleText {
    static let lines = 2
    /// A detail that moved under its title wraps this far before it is cut.
    static let detailLines = 2
}

/// The label side of a row as a click target, only when it does something.
private struct AOMLabelTap: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.aomTapTarget(perform: action)
        } else {
            content
        }
    }
}

/// 7.40: `.onTapGesture` alone is invisible to VoiceOver and Full Keyboard
/// Access — a row that selects or expands on a click read as static text and
/// could not be pressed with VO-Space. This gives the shape a hit area, the
/// button trait and the default action in one call.
private struct AOMTapTarget<S: Shape>: ViewModifier {
    let shape: S
    let isSelected: Bool?
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(shape)
            .onTapGesture(perform: action)
            .accessibilityAddTraits(isSelected == true ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }
}

extension View {
    /// A click target that is a button to assistive technology too. Pass
    /// `isSelected` for rows in a list a click selects.
    func aomTapTarget(isSelected: Bool? = nil, perform action: @escaping () -> Void) -> some View {
        modifier(AOMTapTarget(shape: Rectangle(), isSelected: isSelected, action: action))
    }

    /// The same, with a rounded hit area that matches the row's highlight.
    func aomTapTarget(cornerRadius: CGFloat, isSelected: Bool? = nil, perform action: @escaping () -> Void) -> some View {
        modifier(AOMTapTarget(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                              isSelected: isSelected, action: action))
    }
}

/// A settings row whose control is a switch.
struct AOMToggleRow: View {
    let title: String
    var detail: String?
    var symbol: String?
    var help: String?
    var indent = false
    @Binding var isOn: Bool
    @Environment(\.aomModules) private var modules

    init(_ title: String, detail: String? = nil, symbol: String? = nil, help: String? = nil,
         indent: Bool = false, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.help = help
        self.indent = indent
        self._isOn = isOn
    }

    var body: some View {
        if modules {
            AOMModuleToggle(title: title, detail: detail, symbol: symbol ?? "power", help: help, isOn: $isOn)
        } else {
            AOMSettingRow(title, detail: detail, symbol: symbol, indent: indent, help: help) {
                Toggle(title, isOn: $isOn)
            }
            // Anywhere on the row, not on the switch alone (9.10).
            .onTapGesture { isOn.toggle() }
        }
    }
}

/// Switches in grouped rows are small switches (R24; 8.4: mini → small, a
/// bigger target in the taller rows). Checkboxes and other explicit styles set
/// on the control itself still win.
struct AOMRowSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .controlSize(.small)
    }
}

/// An "Advanced" disclosure at the end of a page (b.7): one row that reveals
/// the rarely used rows in place.
struct AOMDisclosureRows<Content: View>: View {
    let title: String
    var detail: String?
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content
    @Environment(\.aomModules) private var modules

    init(_ title: String = "Advanced", detail: String? = nil, isExpanded: Binding<Bool>,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self._isExpanded = isExpanded
        self.content = content()
    }

    var body: some View {
        if modules {
            // Rows of their own, on a pane among the modules.
            rows.environment(\.aomModules, false)
                .background { AOMModuleFill() }
                .aomModuleWide()
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(AOMMotion.standard) { isExpanded.toggle() }
            } label: {
                HStack(spacing: AOMSpace.x2) {
                    Text(title).font(AOMFont.body).foregroundStyle(AOMColor.text)
                    if let detail {
                        Text(detail).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                    }
                    Spacer(minLength: AOMSpace.x2)
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(AOMColor.textSecondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.rowPadding)
                .frame(minHeight: AOMSize.rowStandard)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .top) { AOMRowDivider() }
            .accessibilityLabel(title)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Hides the options" : "Shows more options")
            if isExpanded {
                content
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Inline help

/// The ⓘ button: opens a popover with at most a few sentences of help, in
/// the same place on every row, section and page header (e.4, R142).
/// 3.4: the glyph takes the text style of the label beside it (`textStyle`,
/// Body by default) instead of a fixed size, so it matches a Headline section
/// title, a Body row and a Callout footer alike.
struct AOMInfoButton: View {
    let text: String
    var topic: String?
    var textStyle: Font = AOMFont.body
    @State private var shown = false
    @State private var hovering = false

    init(_ text: String, topic: String? = nil, textStyle: Font = AOMFont.body) {
        self.text = text
        self.topic = topic
        self.textStyle = textStyle
    }

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: shown ? "info.circle.fill" : "info.circle")
                .font(textStyle)
                .imageScale(.medium)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(hovering || shown ? AOMColor.accent : AOMColor.textSecondary)
                // 7.41 (UI/UX review): the glyph stays row-sized; the button
                // is an icon button's hit area (24 pt, above the HIG's 20 pt
                // minimum), so a click on its edge works. It was 16 × 16.
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .help(topic.map { "About \($0)" } ?? "More information")
        .accessibilityLabel(topic.map { "About \($0)" } ?? "More information")
        .aomPopover(isPresented: $shown, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                if let topic, !topic.isEmpty {
                    Text(topic).aomText(AOMFont.headline, AOMColor.text)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(guide: text)
                    .aomText(AOMFont.body, AOMColor.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: AOMSize.helpPopoverWidth, alignment: .leading)
            .padding(AOMSpace.rowInset)
        }
    }
}

// MARK: - Status pill

/// A small state capsule: a glyph or dot and a few words ("On", "Paused",
/// "Rec", "Needs permission"), in the tone's text colour on a 12% wash. One
/// pill implementation for headers, tiles, sidebar badges and rows.
struct AOMStatusPill: View {
    let text: String
    var tone: AOMTone = .neutral
    var symbol: String?
    private var customTint: Color?
    private var filled = false
    @Environment(\.aomContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    /// `.increased` inside a selected row of an active list: tone colours on
    /// the accent read poorly, so the pill turns white there, like Mail's counts.
    @Environment(\.backgroundProminence) private var prominence

    init(_ text: String, tone: AOMTone = .neutral, symbol: String? = nil) {
        self.text = text
        self.tone = tone
        self.symbol = symbol
    }

    var body: some View {
        let increased = contrast == .increased
        let onSelection = prominence == .increased
        let fill = onSelection ? Color.white : (customTint ?? tone.color)
        let label = onSelection ? Color.white : (customTint ?? tone.textColor)
        // A 13% wash disappears on dark sidebars and cards; dark mode gets 20%.
        let wash = increased || onSelection ? 0.22 : (scheme == .dark ? 0.2 : 0.13)
        HStack(spacing: AOMSpace.x1) {
            if let symbol {
                Image(systemName: symbol).imageScale(.small)
            } else if differentiateWithoutColor {
                Image(systemName: tone.symbol).imageScale(.small)
            } else {
                Circle().fill(filled ? Color.white : fill).frame(width: AOMIcon.dot, height: AOMIcon.dot)
            }
            Text(text).lineLimit(1)
        }
        .aomText(AOMFont.caption.weight(.medium), filled ? Color.white : label)
        .padding(.horizontal, AOMSpace.x2 - AOMSpace.x0_5)
        // 18 pt: one Caption line with 2 pt above and below its glyph.
        .frame(minHeight: AOMIcon.row + AOMSpace.x0_5)
        .background(filled ? AnyShapeStyle(fill) : AnyShapeStyle(fill.opacity(wash)), in: Capsule())
        .overlay {
            if increased { Capsule().aomInnerLine(fill.opacity(0.9)) }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

// MARK: - Module badge and tile

/// A module's icon tile, or a plain symbol's in the colour of the page it sits
/// on (graphite outside the main window).
struct AOMModuleBadge: View {
    let symbol: String
    var tint: AOMTint?
    var size: CGFloat = AOMIcon.tileBadge
    var active = true
    @Environment(\.aomPageTab) private var pageTab

    init(_ module: AOMModule, size: CGFloat = AOMIcon.tileBadge, active: Bool = true) {
        self.symbol = module.identity.symbol
        self.tint = module.tint
        self.size = size
        self.active = active
    }

    init(symbol: String, size: CGFloat = AOMIcon.tileBadge, active: Bool = true) {
        self.symbol = symbol
        self.size = size
        self.active = active
    }

    var body: some View {
        AOMIconTile(symbol, tint: tint ?? pageTab?.identity.tint ?? .graphite, size: size, active: active)
    }
}

// MARK: - Destructive button

/// Destructive actions (e.7): `role: .destructive`, the bordered style and a
/// red label, never the prominent style. They go last in their section.
struct AOMDestructiveButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: .destructive, action: configuration.trigger) { configuration.label }
            .buttonStyle(AOMSoftButtonStyle())
            .foregroundStyle(AOMColor.dangerText)
    }
}

extension View {
    /// `Button("Reset…", role: .destructive) { … }.aomDestructive()`
    func aomDestructive() -> some View { buttonStyle(AOMDestructiveButtonStyle()) }
}

// MARK: - List row

/// One list row in three slots: leading glyph, title over an optional
/// detail line, trailing value or control.
struct AOMListRow<Leading: View, Trailing: View>: View {
    let title: String
    var detail: String?
    var dimmed = false
    /// 7.36: a detail that is a sentence (a folder rule's "Name contains … →
    /// Move to Folder") wraps to a second line before it is cut.
    var detailLines = 1
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, dimmed: Bool = false, detailLines: Int = 1,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.dimmed = dimmed
        self.detailLines = detailLines
        self.leading = leading()
        self.trailing = trailing()
    }

    private var hasDetail: Bool { !(detail ?? "").isEmpty }

    var body: some View {
        // Hierarchical styles, not fixed label colors: List selection inverts
        // them to white on the accent fill, so selected rows stay readable.
        HStack(spacing: AOMSpace.x2) {
            leading
                .font(AOMFont.callout)
                .frame(width: AOMIcon.row)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(title)
                    .aomText(AOMFont.body, .aomInk(quiet: dimmed))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail, hasDetail {
                    Text(detail)
                        .aomText(AOMFont.caption, .aomGuide)
                        .lineLimit(detailLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: detailLines > 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
                .controlSize(.small)
        }
        // With the padding the row is `AOMSize.listRow` tall.
        .aomListRow(hasDetail: hasDetail, inset: AOMSpace.rowPadding * 2)
        .padding(.vertical, AOMSpace.rowPadding)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Notice

/// The severity of an `AOMNotice`. 7.38: outside the generic notice, so a
/// notice without actions infers `EmptyView` from its default (nested, the
/// tone depended on `Actions`).
enum AOMNoticeTone { case warning, error, info }

/// The inline warning or error banner (e.6): a severity glyph, a `.primary`
/// sentence covering the problem and its consequence, an optional detail line
/// and one verb button, on the severity colour at 12%. Only shown when
/// something is wrong; at most two per page, at the top of the affected section.
/// 9.3 (U4): what went wrong, why, and the button that puts it right. A warning
/// or an error without a button doesn't compile; only `AOMNotice(info:)`, which
/// asks for nothing, goes without.
struct AOMNotice<Actions: View>: View {
    typealias Tone = AOMNoticeTone
    let tone: Tone
    let title: String
    var detail: String?
    @ViewBuilder var actions: Actions
    @Environment(\.aomContrast) private var contrast

    init(_ tone: AOMNoticeTone, _ title: String, detail: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.tone = tone
        self.title = title
        self.detail = detail
        self.actions = actions()
    }

    private var semantic: AOMTone {
        switch tone {
        case .warning: return .warning
        case .error: return .danger
        case .info: return .info
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        // 6.1: a card, not a coloured box — the tone lives in the symbol and
        // a hairline in the tone (Linear's inline banners).
        HStack(alignment: .center, spacing: AOMSpace.x3) {
            AOMTitleMark(semantic.symbol, color: semantic.color)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(title).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: AOMSpace.x2) { actions }
                .buttonStyle(AOMSoftButtonStyle())
                .controlSize(.regular)
                .fixedSize()
        }
        // 8 pt above and below a regular button (8.4), the row inset at the sides.
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x3)
        .background(AOMColor.surface, in: shape)
        .overlay {
            shape.strokeBorder(semantic.color.opacity(contrast == .increased ? 0.85 : 0.35),
                               lineWidth: contrast == .increased ? 1 : 0.75)
        }
        .accessibilityElement(children: .contain)
    }
}

extension AOMNotice where Actions == EmptyView {
    /// Something to know, with nothing to do about it.
    init(info title: String, detail: String? = nil) {
        self.init(.info, title, detail: detail) { EmptyView() }
    }
}

/// 9.18 (AOM-UX-02): something that wasn't saved or applied says so where it
/// was asked for, until it goes through; a HUD is gone before it is read, and a
/// sheet that stays open alone looks like a button that did nothing. VoiceOver
/// reads it out as it comes.
struct AOMFailureNotice: View {
    struct Failure: Equatable {
        let title: String
        let detail: String
    }

    let failure: Failure
    let again: () -> Void

    var body: some View {
        AOMNotice(.error, failure.title, detail: failure.detail) { Button("Try Again", action: again) }
            .onChange(of: failure, initial: true) { _, failure in
                AccessibilityNotification.Announcement("\(failure.title). \(failure.detail)").post()
            }
    }
}

// MARK: - Run status

/// The outcome of the last manual run, shown next to the button that ran it.
enum AOMRunState: Equatable {
    case idle
    case running
    case succeeded(Date)
    case failed(Date)
}

struct AOMRunStatusView: View {
    let state: AOMRunState

    var body: some View {
        AOMPageTimeline(every: 30) { context in
            switch state {
            case .idle:
                EmptyView()
            case .running:
                HStack(spacing: AOMSpace.x1 + 2) {
                    ProgressView().controlSize(.small)
                    Text("Running…").foregroundStyle(AOMColor.textGuide)
                }
            case .succeeded(let date):
                Label("Ran \(AOMRelativeTime.string(date, now: context.date).lowercased())", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AOMColor.successText)
            case .failed(let date):
                Label("Failed or stopped \(AOMRelativeTime.string(date, now: context.date).lowercased())",
                      systemImage: "xmark.circle.fill")
                    .foregroundStyle(AOMColor.dangerText)
            }
        }
        .font(AOMFont.caption)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
