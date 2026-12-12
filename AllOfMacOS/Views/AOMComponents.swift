import AOMCore
import AppKit
import SwiftUI

// AOM components: one implementation per job (ux-refs-3.3.3 §b.5, e.1–e.7).
//
//   AOMPage            standard page scroll: canvas, 20 pt margins, 860 pt centred column, 18 pt between sections
//   AOMPageHeader      one line: status sentence · context · status pill · trailing controls
//   AOMSection         section title above an opaque card, optional ⓘ and footer under the card
//   AOMSettingRow      label · optional secondary line · trailing control · optional ⓘ popover
//   AOMToggleRow       AOMSettingRow with a switch
//   AOMInfoButton      the ⓘ popover (≤ 3 sentences) that replaces caption walls
//   AOMStatusPill      glyph or dot + a few words in a semantic tone
//   AOMModuleBadge     module mark (neutral squircle, monochrome glyph)
//   AOMModuleTile      Workspace module tile: squircle, name, status line, one control, live count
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
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-scroll-bottom") ? .bottom : nil
    }
}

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

    var body: some View {
        ScrollView {
            // Lazy: a page builds only the sections on screen, so opening it
            // no longer creates every switch, pop-up and chart below the fold.
            LazyVStack(alignment: .leading, spacing: spacing) { content }
                .controlSize(.small)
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
        .aomScrollEdge()
        .background(AOMPageTint())
    }
}

/// The content column of a Settings sheet (Permissions, Shortcuts,
/// Backups): leading-aligned at `AOMSize.settingsColumn` with the page
/// margins, so switching sheets never moves the panes. Apply inside the
/// sheet's scroll view.
extension View {
    func aomSettingsSheetContent() -> some View {
        frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
            .padding(.horizontal, AOMSpace.pageMargin)
            .padding(.top, AOMSpace.x3)
            .padding(.bottom, AOMSpace.pageMargin)
            .frame(maxWidth: .infinity, alignment: .leading)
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

/// Shared module header: a distinct heading, wrapping context and status,
/// with a visible control area. Long explanations remain readable at the
/// minimum window width. `help` adds optional supplemental information.
struct AOMPageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var status: AOMStatus?
    var help: String?
    /// Off modules show the badge without its hue.
    var active = true
    @ViewBuilder var trailing: Trailing
    var headlineID: AOMHeaderContentID? = nil
    var subtitleID: AOMHeaderContentID? = nil
    @Environment(\.aomToolbarSubtitleID) private var toolbarSubtitleID

    /// Draw the page's identity mark (5.0). Sub-headers inside an editor or
    /// a detail pane pass false, so a page shows its mark once.
    var identity = true
    @Environment(\.aomPageTab) private var pageTab

    init(_ title: String, subtitle: String? = nil,
         status: AOMStatus? = nil, help: String? = nil, active: Bool = true, identity: Bool = true,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.help = help
        self.active = active
        self.identity = identity
        self.trailing = trailing()
    }

    var body: some View {
        // 7.14: a page's own header is its mark and status sentence;
        // sub-headers stay compact. 7.15 (50refs §1): when the controls and
        // the sentence don't fit side by side (a narrow window, a long
        // translated string), the controls move under the sentence instead
        // of squeezing it.
        if identity, let pageTab, !pageTab.headerShowsMark {
            // 7.23: no mark beside the sentence on tool pages.
            // 7.39 (Oracle §5.3.1): one large title per window — Workspace's.
            // A tool page starts with its state at Title 2, its controls beside.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: AOMSpace.x3) {
                    toolText.frame(minWidth: 200, idealWidth: 300, maxWidth: .infinity, alignment: .leading)
                    trailingControls
                }
                .frame(minHeight: AOMSize.rowDetail)
                .padding(.horizontal, AOMSpace.rowInset)
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    toolText.frame(maxWidth: .infinity, alignment: .leading)
                    trailingControls
                }
                .padding(.horizontal, AOMSpace.rowInset)
            }
        } else if identity, let pageTab {
            ViewThatFits(in: .horizontal) {
                AOMHeroBand(identity: pageTab.identity, active: active) {
                    headerText.frame(minWidth: 200, idealWidth: 300, maxWidth: .infinity, alignment: .leading)
                    trailingControls
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    AOMHeroBand(identity: pageTab.identity, active: active) {
                        headerText.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    trailingControls.padding(.leading, AOMSpace.rowInset + AOMIcon.heroMark + AOMSpace.x3)
                }
            }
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

    // 7.41 (UI/UX review, contrast): the sentence under a page's state says
    // what to do next ("Read Icons Again checks…", "Allow Accessibility…"),
    // so it is guide text: textSecondary measured 3.82:1 on the light canvas.
    private var headerText: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            // 7.30 (design spec v2, hierarchy): the page's one large element.
            // 7.34: set bold at Large Title size (DESIGN.md, type).
            headline(font: AOMFont.pageDisplay)
            if let subtitle = shownSubtitle, !subtitle.isEmpty {
                Text(subtitle).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 7.46: the tool variant is one line — the page's name, its state as a
    /// pill, and the explanation behind ⓘ. Nothing sits under the title.
    private var toolText: some View {
        headline(font: AOMFont.pageTitle, info: explanation)
    }

    /// The subtitle and the help, read together behind the ⓘ button.
    private var explanation: String? {
        let parts = [shownSubtitle, help].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    private func headline(font: Font, info: String? = nil) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if let headline = shownHeadline {
                Text(headline).font(font).foregroundStyle(AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if let status = shownStatus { AOMStatusPill(status.text, tone: status.tone, symbol: status.symbol) }
            if let text = info ?? help { AOMInfoButton(text, topic: title) }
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
                    Text(subtitle).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: AOMSpace.x2) { trailing }.controlSize(.regular).fixedSize()
        }
        .frame(minHeight: AOMSize.rowDetail)
        .padding(.horizontal, AOMSpace.rowInset)
        .foregroundStyle(active ? AOMColor.text : AOMColor.textSecondary)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Section

/// A section title in title case (7.46: semibold, a size up, in the label
/// colour; the count stays secondary) with an optional count or detail in Caption and a
/// trailing accessory such as `AOMCardLink("View All")`. It is inset by
/// `AOMSpace.rowInset`, so the title starts on the rows' label line and the
/// accessory ends on their control line. `help` becomes the title's tooltip.
struct AOMSectionTitle<Accessory: View>: View {
    let title: String
    var detail: String?
    var help: String?
    @ViewBuilder var accessory: Accessory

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
        .padding(.horizontal, AOMSpace.rowInset)
        .frame(minHeight: AOMSize.sectionTitleHeight)
    }

    /// A title wraps to a second line before it is cut.
    private var titleText: some View {
        Text(title)
            .font(AOMFont.section)
            .foregroundStyle(AOMColor.text)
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
                .font(isCount ? AOMFont.caption.weight(.semibold) : AOMFont.caption)
                .foregroundStyle(AOMColor.textSecondary)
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
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @Environment(\.aomInSectionCard) private var inCard

    init(_ title: String? = nil, detail: String? = nil, help: String? = nil, footer: String? = nil,
         padding: CGFloat = 0,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.help = help
        self.footer = footer
        self.padding = padding
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            if let title {
                AOMSectionTitle(title, detail: detail, help: help) { accessory }
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .aomCard(padding: padding)
            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AOMSpace.rowInset)
            }
        }
        .padding(.top, inCard && title != nil ? AOMSpace.x2 : 0)
        .overlay(alignment: .top) {
            if inCard && title != nil { AOMRowDivider().allowsHitTesting(false) }
        }
        .accessibilityElement(children: .contain)
    }
}

/// An inset hairline between rows of a card.
struct AOMRowDivider: View {
    var inset: CGFloat = AOMSpace.rowInset
    var trailingInset: CGFloat = AOMSpace.rowInset

    var body: some View {
        AOMDivider()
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
    @ViewBuilder var control: Control

    init(_ title: String, detail: String? = nil, symbol: String? = nil, indent: Bool = false,
         help: String? = nil, showsDivider: Bool = true, onLabelTap: (() -> Void)? = nil,
         @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.help = help
        self.indent = indent
        self.showsDivider = showsDivider
        self.onLabelTap = onLabelTap
        self.control = control()
    }

    private var hasDetail: Bool { !(detail ?? "").isEmpty }
    private var leadingInset: CGFloat {
        (symbol == nil ? AOMSpace.rowInset : AOMSpace.rowSymbolInset) + (indent ? AOMSpace.x5 : 0)
    }

    var body: some View {
        HStack(alignment: .center, spacing: AOMSpace.rowInset) {
            label.modifier(AOMLabelTap(action: onLabelTap))
            Spacer(minLength: AOMSpace.x2)
            control
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.leading, AOMSpace.rowInset + (indent ? AOMSpace.x5 : 0))
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.rowPadding)
        .frame(minHeight: hasDetail ? AOMSize.rowDetail : AOMSize.rowStandard)
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: leadingInset) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }

    private var label: some View {
        HStack(alignment: .center, spacing: AOMSpace.rowInset) {
            if let symbol {
                // 5.0: a System Settings row icon in the page's hue.
                AOMRowIcon(symbol: symbol)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .center, spacing: AOMSpace.x1) {
                    Text(title)
                        .font(AOMFont.body)
                        .foregroundStyle(AOMColor.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let help { AOMInfoButton(help, topic: title) }
                }
                if let detail, hasDetail {
                    // 7.36 (Web Interface Guidelines, content handling): a
                    // description wraps to a second line in a narrow column
                    // instead of losing its end ("…never while the shelf is st…").
                    // 7.41 (contrast): a row's detail is its condition or how
                    // to use it ("Shake the pointer…"): 3.95:1 in light before.
                    Text(detail)
                        .font(AOMFont.caption)
                        .foregroundStyle(AOMColor.textGuide)
                        .lineLimit(AOMSettingRowText.detailLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .layoutPriority(1)
    }
}

/// How much of a row's text shows before it truncates (held by AOM736SkillTests).
enum AOMSettingRowText {
    static let detailLines = 2
}

/// How many lines a section title takes before it truncates (held by AOM736SkillTests).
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
        AOMSettingRow(title, detail: detail, symbol: symbol, indent: indent, help: help) {
            Toggle(title, isOn: $isOn)
        }
    }
}

/// Switches in grouped rows are mini switches so rows keep control height (R24).
/// Checkboxes and other explicit styles set on the control itself still win.
struct AOMRowSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .controlSize(.mini)
    }
}

/// An "Advanced" disclosure at the end of a page (b.7): one row that reveals
/// the rarely used rows in place.
struct AOMDisclosureRows<Content: View>: View {
    let title: String
    var detail: String?
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    init(_ title: String = "Advanced", detail: String? = nil, isExpanded: Binding<Bool>,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self._isExpanded = isExpanded
        self.content = content()
    }

    var body: some View {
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
                .foregroundStyle(hovering || shown ? AOMColor.accent : AOMColor.textTertiary)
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
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(AOMFont.callout)
                .foregroundStyle(AOMColor.text)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: AOMSize.helpPopoverWidth, alignment: .leading)
                .padding(AOMSpace.x3)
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
    @Environment(\.colorSchemeContrast) private var contrast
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
        .font(AOMFont.caption.weight(.medium))
        .foregroundStyle(filled ? Color.white : label)
        .padding(.horizontal, AOMSpace.x2 - AOMSpace.x0_5)
        // 18 pt: one Caption line with 2 pt above and below its glyph.
        .frame(minHeight: AOMIcon.row + AOMSpace.x0_5)
        .background(filled ? AnyShapeStyle(fill) : AnyShapeStyle(fill.opacity(wash)), in: Capsule())
        .overlay {
            if increased { Capsule().strokeBorder(fill.opacity(0.9), lineWidth: 1) }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

// MARK: - Module badge and tile

/// A module or item mark (5.0): the module's identity — its filled symbol in
/// white on the module's hue — or, for a plain symbol, the same mark in the
/// hue of the page it sits on (graphite outside the main window). An
/// inactive mark desaturates.
struct AOMModuleBadge: View {
    let symbol: String
    var color: Color?
    var size: CGFloat = AOMIcon.tileBadge
    var active = true
    @Environment(\.aomPageTab) private var pageTab

    init(_ module: AOMModule, size: CGFloat = AOMIcon.tileBadge, active: Bool = true) {
        self.symbol = module.identity.symbol
        self.color = module.identity.color
        self.size = size
        self.active = active
    }

    init(symbol: String, size: CGFloat = AOMIcon.tileBadge, active: Bool = true) {
        self.symbol = symbol
        self.size = size
        self.active = active
    }

    var body: some View {
        let pageColor = pageTab.map { $0.identity.color }
        AOMAppIcon(AOMIdentity(symbol: symbol, color: color ?? pageColor ?? AOMBrand.graphite),
                   size: size, active: active)
    }
}

/// A Workspace module row: glyph, name over status, the live figure and the
/// module's switch.
struct AOMModuleTile<Control: View, MenuItems: View>: View {
    let module: AOMModule
    let metric: String
    var unit: String?
    let status: String
    var statusTone: AOMTone?
    /// 7.32: the last 7 days, oldest first (runs, captures, copies), drawn as
    /// a line in the tool's hue beside the figure.
    var history: [Int]?
    var active = true
    var running = false
    let open: () -> Void
    /// 7.11 (spec §3): the card's commands also behind a visible button, not
    /// only the right-click menu.
    var menuButton = false
    @ViewBuilder var control: Control
    @ViewBuilder var menuItems: MenuItems
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspaceCardLayout) private var isCard
    @State private var hovering = false

    init(_ module: AOMModule, metric: String, unit: String? = nil, status: String, statusTone: AOMTone? = nil,
         history: [Int]? = nil,
         active: Bool = true, running: Bool = false, menuButton: Bool = false, open: @escaping () -> Void,
         @ViewBuilder control: () -> Control, @ViewBuilder menu: () -> MenuItems) {
        self.module = module
        self.metric = metric
        self.unit = unit
        self.status = status
        self.statusTone = statusTone
        self.history = history
        self.active = active
        self.running = running
        self.open = open
        self.control = control()
        self.menuItems = menu()
        self.menuButton = menuButton
    }

    /// Warning, danger and recording statuses carry their glyph and text colour.
    private var emphasisedTone: AOMTone? {
        guard let statusTone, statusTone != .neutral, statusTone != .success else { return nil }
        return statusTone
    }

    /// The name and state take priority over the optional count and chart.
    /// VoiceOver and the tooltip still get the unit when a short card cannot.
    private var spokenSummary: String {
        let count = [metric, unit].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return [module.title, count, status].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        // One page target behind the readout. The menu and control are
        // siblings, not nested inside the button that opens the tool.
        let height = isCard ? AOMSize.toolCardHeight : AOMSize.moduleRowHeight
        ZStack {
            Button(action: open) {
                Color.clear.frame(maxWidth: .infinity, minHeight: height, maxHeight: .infinity)
            }
            .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.well))
            .accessibilityLabel(spokenSummary)
            .accessibilityHint("Opens \(module.title)")
            .help(spokenSummary)

            if isCard { card } else { row }
        }
        .frame(minHeight: height, maxHeight: isCard ? nil : height)
        // 7.46: a tool is an object: its own card, one step above the group.
        .aomObjectCard()
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Open \(module.title)", action: open)
            menuItems
        }
        .accessibilityElement(children: .contain)
    }

    private var glyph: some View {
        AOMToolGlyph(AOMIdentity(symbol: module.symbol, color: module.hue), active: active)
            .symbolEffect(.pulse, options: .repeating, isActive: running && !reduceMotion)
            .allowsHitTesting(false)
    }

    private var row: some View {
        HStack(spacing: AOMSpace.x2) {
            glyph
            readout
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            controls
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .frame(maxHeight: .infinity)
    }

    /// A narrow tile has two separate lines for its title and its state.
    /// Controls never compete with a long device name or a recovery message.
    private var card: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                glyph
                if let history, history.contains(where: { $0 > 0 }) {
                    AOMSparkline(counts: history, tint: active ? module.hue : AOMColor.textTertiary)
                        .frame(maxWidth: AOMSpace.x12, maxHeight: AOMIcon.row)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                controls
            }
            .frame(height: AOMIcon.hitArea)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                ViewThatFits(in: .horizontal) {
                    if !metric.isEmpty && metric != "0" {
                        if unit != nil { cardHeading(showUnit: true) }
                        cardHeading(showUnit: false)
                    }
                    toolName
                }
                statusLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
    }

    private func cardHeading(showUnit: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            toolName.fixedSize()
            Spacer(minLength: 0)
            figure(showUnit: showUnit)
        }
    }

    private var controls: some View {
        HStack(spacing: AOMSpace.x2) {
            // 7.24 (menu bar spec §4.3): every row keeps the same 22 pt
            // slot here, with visible commands (these commands
            // are also on right-click), so the controls form one column.
            ZStack {
                if menuButton {
                    Menu { menuItems } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(AOMFont.callout)
                            .foregroundStyle(AOMColor.textSecondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .tint(AOMColor.textSecondary)
                    .opacity(hovering ? 1 : 0.85)
                    .fixedSize()
                    .help("\(module.title) commands")
                    .accessibilityLabel("\(module.title) commands")
                }
            }
            .frame(width: 22)
            control
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
                .controlSize(.small)
                .fixedSize()
                .frame(width: AOMSize.moduleControlSlot, alignment: .trailing)
        }
    }

    /// Fit the actual labels, not the nominal width of the tile. A large
    /// count, a long audio route or a larger type size must drop the chart
    /// and then the unit before taking space from the tool's name and state.
    @ViewBuilder
    private var readout: some View {
        let hasFigure = !metric.isEmpty && metric != "0"
        ViewThatFits(in: .horizontal) {
            if let history, history.contains(where: { $0 > 0 }) {
                HStack(spacing: AOMSpace.x2) {
                    lines.fixedSize()
                    Spacer(minLength: 0)
                    AOMSparkline(counts: history, tint: active ? module.hue : AOMColor.textTertiary)
                        .frame(width: 64, height: 22)
                    if hasFigure { figure(showUnit: true) }
                }
            }
            if hasFigure {
                if unit != nil {
                    HStack(spacing: AOMSpace.x2) {
                        lines.fixedSize()
                        Spacer(minLength: 0)
                        figure(showUnit: true)
                    }
                }
                HStack(spacing: AOMSpace.x2) {
                    lines.fixedSize()
                    Spacer(minLength: 0)
                    figure(showUnit: false)
                }
            }
            lines
        }
    }

    private func figure(showUnit: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
            Text(metric)
                .font(AOMFont.metric)
                .foregroundStyle(active ? AOMColor.text : AOMColor.textSecondary)
                .contentTransition(.numericText())
            if showUnit, let unit {
                Text(unit).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var toolName: some View {
        Text(module.title)
            .font(isCard ? AOMFont.body.weight(.semibold) : AOMFont.headline)
            .foregroundStyle(AOMColor.text)
            .lineLimit(1)
    }

    private var statusLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
            if let tone = emphasisedTone {
                Image(systemName: tone.symbol)
                    .imageScale(.small)
                    .foregroundStyle(tone.color)
                    .accessibilityHidden(true)
            } else if active {
                Circle()
                    .fill(AOMColor.success)
                    .frame(width: AOMIcon.dot, height: AOMIcon.dot)
                    .accessibilityHidden(true)
            }
            Text(status)
                .font(AOMFont.caption)
                .foregroundStyle(emphasisedTone?.textColor ?? AOMColor.textGuide)
                .lineLimit(isCard ? 2 : 1)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 1) {
            toolName
            statusLine
        }
        .accessibilityHidden(true)
    }
}

extension AOMModuleTile where MenuItems == EmptyView {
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
                .foregroundStyle(dimmed ? .tertiary : .secondary)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(title)
                    .font(AOMFont.body)
                    .foregroundStyle(dimmed ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail, hasDetail {
                    Text(detail)
                        .font(AOMFont.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(detailLines)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: detailLines > 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
                .controlSize(.small)
        }
        // With the padding the row is `rowSingle` / `rowDouble` tall.
        .frame(minHeight: (hasDetail ? AOMSize.rowDouble : AOMSize.rowSingle) - AOMSpace.rowPadding * 2)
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
struct AOMNotice<Actions: View>: View {
    typealias Tone = AOMNoticeTone
    let tone: Tone
    let title: String
    var detail: String?
    @ViewBuilder var actions: Actions
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ tone: AOMNoticeTone, _ title: String, detail: String? = nil, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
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
        // 6.1: a card, not a coloured box — the tone lives in the glyph's
        // tinted plate and a hairline in the tone (Linear's inline banners).
        HStack(alignment: .center, spacing: AOMSpace.x2 + AOMSpace.x0_5) {
            AOMAppIcon(AOMIdentity(symbol: semantic.symbol, color: semantic.color), size: 26, colored: true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(title).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: AOMSpace.x2) { actions }
                .buttonStyle(AOMSoftButtonStyle())
                .controlSize(.small)
                .fixedSize()
        }
        // 8 pt above and below a small button, the row inset at the sides.
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .background(AOMColor.surface, in: shape)
        .overlay {
            shape.strokeBorder(semantic.color.opacity(contrast == .increased ? 0.85 : 0.35),
                               lineWidth: contrast == .increased ? 1 : 0.75)
        }
        .accessibilityElement(children: .contain)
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
                    Text("Running…").foregroundStyle(AOMColor.textSecondary)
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

// MARK: - Shortcut text

/// A shortcut as separate key caps (⌥ P), for places where the trigger is
/// the thing being read.
struct AOMShortcutKeys: View {
    let shortcut: KeyboardShortcut
    /// Renders the caps white-on-transparent so they read inside a selected
    /// list row; plain key caps keep the chip look everywhere else.
    var onSelection = false

    var body: some View {
        let display = shortcut.displayString
        HStack(spacing: AOMSpace.x0_5) {
            ForEach(Array(Self.parts(display).enumerated()), id: \.offset) { _, part in
                AOMKeycap(text: part, onSelection: onSelection)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display)
    }

    /// Splits "⌃⌥P" into ["⌃", "⌥", "P"]; multi-letter keys stay whole.
    static func parts(_ display: String) -> [String] {
        let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        var result: [String] = []
        var rest = Substring(display)
        while let first = rest.first, modifiers.contains(first) {
            result.append(String(first))
            rest = rest.dropFirst()
        }
        if rest.hasPrefix("fn") {
            result.append("fn")
            rest = rest.dropFirst(2)
        }
        if !rest.isEmpty { result.append(String(rest)) }
        return result
    }
}

// MARK: - Pane

extension View {
    /// The content pane background (the canvas), edge to edge.
    func aomPane() -> some View {
        background(AOMColor.canvas)
    }
}


// MARK: - Tool card (6.1)

/// A compact card that opens a tool: tinted mark, name over one line of live
/// detail, a chevron. Used where a page links to its sub-tools (Window
/// Tiling's zones, profiles, saved windows).
struct AOMToolCard: View {
    let title: String
    let detail: String
    let identity: AOMIdentity
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        Button(action: action) {
            HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
                AOMAppIcon(identity, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(AOMFont.body.weight(.medium)).foregroundStyle(AOMColor.text).lineLimit(1)
                    Text(detail).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                }
                Spacer(minLength: AOMSpace.x1)
                Image(systemName: "chevron.right")
                    .font(AOMFont.caption.weight(.semibold))
                    .foregroundStyle(hovering ? AOMColor.textSecondary : AOMColor.textTertiary)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: 48)
            .background(hovering ? AOMColor.surfaceHover : AOMColor.surface, in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline,
                                   lineWidth: contrast == .increased ? 1 : 0.5)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .help("\(title) — \(detail)")
        .accessibilityLabel(title)
        .accessibilityValue(detail)
    }
}

// MARK: - Hero band (7.14)

/// The tool's identity mark beside a status sentence; off tools keep their colour, dimmed.
struct AOMHeroBand<Content: View>: View {
    let identity: AOMIdentity
    var active = true
    @ViewBuilder var content: Content

    init(identity: AOMIdentity, active: Bool = true, @ViewBuilder content: () -> Content) {
        self.identity = identity
        self.active = active
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .center, spacing: AOMSpace.x3) {
            // 7.18: the tool's own colour stays (identity, 7.14); off dims it.
            AOMAppIcon(identity, size: AOMIcon.heroMark + AOMSpace.x1, active: true, style: .solid, colored: true)
                .opacity(active ? 1 : 0.6)
            content
        }
        .frame(minHeight: AOMSize.rowDetail)
        .padding(.horizontal, AOMSpace.rowInset)
        .accessibilityElement(children: .contain)
    }
}
