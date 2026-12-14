import AOMCore
import AppKit
import SwiftUI

// AOM design kit: chrome (glass), page chrome, cards with titles, mode
// buttons, scope bars and tiling diagrams. Values come from AOMTokens.swift.
//
// - Content layer: one opaque canvas, opaque cards one fill step above it with
//   no outline, colour only for interaction, status and module identity badges.
// - Functional layer: the system sidebar and toolbar, plus floating chrome
//   (palette, HUDs, Quick Access, shelf, toasts) through `aomChrome`: system
//   Liquid Glass on macOS 26+, an AppKit material before. Never glass on glass,
//   never a hand-made blur, never an extra shadow on glass.

// MARK: - Floating surfaces

/// The role a floating surface plays; it picks the fallback material.
enum AOMFloatingRole {
    /// Panels people work in: the clipboard shelf, capture history, palette.
    case panel
    /// Short-lived status: HUDs, toasts, the recording bar.
    case hud
    /// Control strips floating over the screen: All-In-One, scrolling capture.
    case bar

    var fallbackMaterial: NSVisualEffectView.Material {
        switch self {
        case .panel: return .popover
        case .hud: return .hudWindow
        case .bar: return .popover
        }
    }
}

/// The one look shared by every piece of floating chrome (c.4).
/// - macOS 26+: system Liquid Glass in the given shape, which follows the
///   Liquid Glass slider, Reduce Transparency and Increase Contrast by itself.
///   `.interactive()` only when the chrome itself is clickable.
/// - macOS 14–25: the AppKit material with a 0.5 pt hairline; Reduce
///   Transparency or Increase Contrast get an opaque raised surface with a
///   1 pt border.
struct AOMChromeSurface: ViewModifier {
    var radius: CGFloat = AOMRadius.panel
    var interactive = false
    var role: AOMFloatingRole = .panel
    /// Floats over the app's own window (palette, toast) rather than in a panel
    /// of its own, so the fallback blur samples the window, not the desktop.
    var inWindow = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityShowBorders) private var showBorders

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                .overlay {
                    // 7.54: floating chrome has no window shadow (it outlined
                    // the window's rectangle), so it always keeps a rim.
                    shape.strokeBorder(showBorders ? AOMColor.hairline : AOMCraftColor.panelRim, lineWidth: showBorders ? 1 : 0.5)
                        .allowsHitTesting(false)
                }
        } else if reduceTransparency || contrast == .increased {
            content
                .background(AOMColor.raised, in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline, lineWidth: 1)
                    .allowsHitTesting(false))
        } else {
            content
                // 7.54: masked to the shape — a behind-window blur ignores
                // SwiftUI's clip and showed square corners.
                .background(VisualEffectBackground(material: role.fallbackMaterial,
                                                   blendingMode: inWindow ? .withinWindow : .behindWindow,
                                                   state: .active, cornerRadius: radius))
                .clipShape(shape)
                .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5).allowsHitTesting(false))
                // Panels of their own already get the window shadow; chrome
                // floating inside the main window gets the overlay level.
                .aomElevation(inWindow ? .overlay : .raised, enabled: inWindow)
        }
    }
}

/// Every floating panel (shelf, history, Quick Access, palette, HUDs,
/// recording bar, capture toolbar) uses this; it renders `AOMChromeSurface`.
struct AOMFloatingSurface: ViewModifier {
    var role: AOMFloatingRole = .panel
    var radius: CGFloat = AOMRadius.panel
    /// Floats over the app's own window (palette, welcome) rather than in a
    /// panel of its own.
    var inWindow = false

    func body(content: Content) -> some View {
        content.modifier(AOMChromeSurface(radius: radius, interactive: false, role: role, inWindow: inWindow))
    }
}

extension View {
    /// Functional layer: system glass on macOS 26+, a material before. Never
    /// use on content (cards, tiles, rows, forms).
    func aomChrome(radius: CGFloat = AOMRadius.panel, interactive: Bool = false,
                   role: AOMFloatingRole = .panel, inWindow: Bool = true) -> some View {
        modifier(AOMChromeSurface(radius: radius, interactive: interactive, role: role, inWindow: inWindow))
    }

    /// Primary action (6.0): the accent-filled AOM button. Use for the one
    /// action a page or sheet exists for.
    @ViewBuilder func aomPrimaryButton() -> some View {
        buttonStyle(AOMPrimaryButtonStyle())
    }

    /// A button on floating chrome (HUDs, Quick Access, pins). macOS 26
    /// renders real glass; earlier systems the bordered style. Buttons inside
    /// cards and forms stay `.bordered` / `.borderedProminent`.
    @ViewBuilder func aomGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    /// The one top-edge treatment for every page: the automatic scroll edge
    /// effect under the toolbar (macOS 26+).
    @ViewBuilder func aomScrollEdge() -> some View {
        if #available(macOS 26.0, *) {
            scrollEdgeEffectStyle(.automatic, for: .top)
        } else {
            self
        }
    }

    /// A main-window page filling the detail column. `title` names the page
    /// it is; the shell shows it in the toolbar from the selected tab, since
    /// pages kept alive behind the selected one must not set it. Context
    /// belongs in the page header (`AOMPageHeader`), not in a toolbar subtitle.
    func aomPage(_ title: String) -> some View {
        modifier(AOMPageChrome())
    }

    /// Floating chrome (panels, HUDs, bars) in the shared AOM material.
    func aomFloatingSurface(_ role: AOMFloatingRole = .panel, radius: CGFloat = AOMRadius.panel,
                            inWindow: Bool = false) -> some View {
        modifier(AOMFloatingSurface(role: role, radius: radius, inWindow: inWindow))
    }
}

/// A main-window page's frame. The canvas and the title belong to the shell
/// (`AOMMainShell`).
private struct AOMPageChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Content cards

/// A titled card (3.x API). Renders the one section pattern: the title sits
/// above the card (Section style, sentence case), with an optional detail and a
/// trailing accessory such as `AOMCardLink("View All")`; the content sits in an
/// opaque card; the optional footer is a strip inside the card's bottom edge.
/// New code uses `AOMSection` directly.
struct AOMSectionCard<Accessory: View, Content: View, Footer: View>: View {
    let title: String
    var symbol: String?
    var tint: Color = AOMColor.textSecondary
    var detail: String?
    var contentPadding: CGFloat = AOMSpace.cardPadding
    /// Grow to the height offered (cards sharing a grid row line up).
    var fillsHeight = false
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    init(_ title: String, fillsHeight: Bool = false, symbol: String? = nil, tint: Color = AOMColor.textSecondary,
         detail: String? = nil, contentPadding: CGFloat = AOMSpace.cardPadding,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() },
         @ViewBuilder content: () -> Content,
         @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.detail = detail
        self.contentPadding = contentPadding
        self.fillsHeight = fillsHeight
        self.accessory = accessory()
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle(title, detail: detail) { accessory }
            VStack(alignment: .leading, spacing: 0) {
                content
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                if fillsHeight { Spacer(minLength: 0) }
                footer
            }
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .aomCard(padding: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }
}
struct AOMCardLink: View {
    let title: String
    /// `chevron.right` for links that open a page (the default),
    /// `chevron.down`/`chevron.up` for Show All / Show Less, nil for none.
    var symbol: String?
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, symbol: String? = "chevron.right", action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x0_5) {
                Text(title)
                if let symbol {
                    Image(systemName: symbol).imageScale(.small)
                }
            }
            .font(AOMFont.callout.weight(.medium))
            .foregroundStyle(hovering ? AOMColor.text : AOMColor.textSecondary)
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMIcon.row + AOMSpace.x0_5)
            .background(hovering ? AOMColor.track : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .help(title)
    }
}

// MARK: - Mode buttons

// MARK: - Scope bar

/// One choice in an `AOMScopeBar`.
struct AOMScopeItem<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    var symbol: String?
    var count: Int?
    /// A coloured dot instead of a glyph (pinboards).
    var dot: Color?
}

/// Filters for the content below as a row of quiet capsules; the selected
/// one carries the accent. Counts read as part of the label, so "Trackpad 7"
/// answers what the filter holds before it is chosen. Scrolls sideways when
/// space runs out instead of truncating.
struct AOMScopeBar<ID: Hashable>: View {
    let items: [AOMScopeItem<ID>]
    @Binding var selection: ID
    var accessibilityLabel: String = "Filter"
    /// Pages with room for a second line can keep every choice legible.
    var wrapsLabels = false

    var body: some View {
        Group {
            if wrapsLabels {
                AOMFlowLayout { chips(compact: false) }
            } else {
                singleLine
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    /// Full labels when they fit; then glyph-and-count chips (the selected one
    /// keeps its title, the rest name themselves in a tooltip and to
    /// VoiceOver); only then a sideways scroll that fades at its trailing edge,
    /// so a cut-off chip never reads as the last one. 7.38 (review: System
    /// Tools at 980 pt was "All" and ten glyphs): once the chips are glyphs,
    /// a menu at the end lists every choice by name.
    private var singleLine: some View {
        ViewThatFits(in: .horizontal) {
            row(compact: false)
            HStack(spacing: AOMSpace.x1) {
                row(compact: true)
                namesMenu
            }
            HStack(spacing: AOMSpace.x1) {
                ScrollView(.horizontal) {
                    row(compact: true).padding(.trailing, AOMSpace.x4)
                }.scrollIndicators(.never)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                namesMenu
            }
        }
    }

    /// Every choice by name and glyph, the current one checked.
    private var namesMenu: some View {
        Menu {
            Picker(accessibilityLabel, selection: $selection) {
                ForEach(items) { item in
                    Group {
                        if let symbol = item.symbol {
                            Label(item.count.map { "\(item.title)  \($0)" } ?? item.title, systemImage: symbol)
                        } else {
                            Text(item.count.map { "\(item.title)  \($0)" } ?? item.title)
                        }
                    }
                    .tag(item.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(accessibilityLabel)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(AOMFont.callout)
        .help("Choose by name")
        .accessibilityLabel("\(accessibilityLabel) names")
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) { chips(compact: compact) }
            .padding(.vertical, 1)
            .fixedSize()
    }

    private func chips(compact: Bool) -> some View {
        ForEach(items) { item in
            AOMScopeChip(item: item, selected: item.id == selection,
                         compact: compact && item.id != selection && (item.symbol != nil || item.dot != nil)) {
                selection = item.id
            }
        }
    }
}

private struct AOMScopeChip<ID: Hashable>: View {
    let item: AOMScopeItem<ID>
    let selected: Bool
    /// Glyph and count only; the title moves to the tooltip.
    var compact = false
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    /// Increase Contrast and Differentiate Without Color outline the selected
    /// chip, so selection is not carried by a tint alone (WCAG 1.4.11).
    private var outlined: Bool { selected && (contrast == .increased || differentiateWithoutColor) }

    // 6.0: Linear's view tabs — the selected item on a raised plate with a
    // hairline, the rest plain words; no accent gradient, no shadow.
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        Button(action: action) {
            // 7.46 (Paste, CleanShot): text-only capsules. A glyph appears only
            // when the chip has become one (compact), and a coloured dot when
            // the choice has one (a clip's app, a status).
            HStack(spacing: AOMSpace.x1 + 1) {
                if let dot = item.dot {
                    Circle().fill(dot).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                }
                if compact, let symbol = item.symbol {
                    Image(systemName: symbol).imageScale(.small)
                }
                if !compact { Text(item.title).lineLimit(1) }
                if let count = item.count {
                    Text("\(count)")
                        .monospacedDigit()
                        .foregroundStyle(AOMColor.textTertiary)
                }
            }
            .font(AOMFont.caption.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected || hovering ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x2)
            .frame(height: AOMFeatureSize.chip)
            .background {
                if selected {
                    shape.fill(AOMColor.labelFill(scheme))
                } else if hovering {
                    shape.fill(AOMColor.rowHover)
                }
            }
            .overlay {
                // Only Increase Contrast and Differentiate Without Color draw an edge.
                if outlined {
                    shape.strokeBorder(Color.primary, lineWidth: 1.2)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(compact ? item.title : "")
        .onHover { hovering = $0 }
        .aomAnimation(.hover, value: hovering)
        .aomAnimation(.hover, value: selected)
        .accessibilityLabel(item.count.map { "\(item.title), \($0)" } ?? item.title)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
    }
}

// MARK: - 7.21 segmented controls

extension View {
    /// 7.21 (design refs: WWDC25 "Get to know the new design system" and
    /// "Build an AppKit app with the new design", HIG Segmented controls):
    /// a segmented picker shows its selection with the system's neutral
    /// raised thumb. The window-wide `.tint` turned every selected segment
    /// into a solid accent slab, which competed with the one prominent action
    /// on each page and read as a second, louder primary button. The app
    /// root sets both `.accentColor` and `.tint`, so both are cleared here.
    func aomSegmented() -> some View {
        pickerStyle(.segmented).tint(nil).accentColor(nil)
    }
}

/// 7.21 (Vercel Web Interface Guidelines "minimum loading-state duration",
/// Raycast's "no flickering when views appear"): a progress indicator that
/// appears only when the wait passes `delay`. A search that answers in 50 ms
/// no longer flashes a spinner for one frame; a slow one still says it works.
struct AOMDelayedProgress<Content: View>: View {
    var delay: Duration = .milliseconds(200)
    @ViewBuilder var content: () -> Content
    @State private var visible = false

    var body: some View {
        content()
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: delay)
                if !Task.isCancelled { visible = true }
            }
    }
}
