import AOMCore
import AppKit
import SwiftUI

/// AOM visual language (3.3.3). The values live in AOMTokens.swift; this file
/// adds the colours derived from them, plus the shared surfaces and pressable
/// styles. 7.32.2 (design-system audit): the 3.x alias layers `AOMTheme` and
/// `AOMType` are gone — one name per role, in `AOMColor` and `AOMFont`.
///
/// Two layers, as on macOS 26/27: content sits on one opaque canvas in opaque
/// cards one fill step above it, with no outline (`aomCard`); navigation and floating controls
/// (sidebar, toolbar, palette, HUDs) are Liquid Glass drawn by the system or
/// by `aomChrome`. Colour is reserved for interaction (the accent), status
/// (semantic colours with a glyph and text) and module identity badges.
extension AOMColor {
    /// Row and section separators. 7.32 (Linear 2026 "structure should be
    /// felt, not seen"; Oracle design-overhaul-20261024): half the system
    /// separator, full strength with Increase Contrast (`AOMDivider`).
    static let divider = hairline.opacity(0.5)

    /// Category hues for small glyphs only, never large fills.
    static let indigo = Color(nsColor: .systemIndigo)
    static let purple = Color(nsColor: .systemPurple)
    static let orange = Color(nsColor: .systemOrange)

    /// Label colour for text and glyphs on an accent fill. Light accents
    /// (yellow, orange, cyan, green) get near-black; the rest keep white.
    /// Derived from WCAG relative luminance of the fill, so it also holds for
    /// the user's accent choices in Settings → Appearance.
    static func onAccent(_ accent: Color) -> Color {
        guard let rgb = NSColor(accent).usingColorSpace(.deviceRGB) else { return .white }
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent)
            + 0.0722 * linear(rgb.blueComponent)
        // Above ~0.35 white text drops below ~3:1 contrast while black rises
        // past ~8:1, so the light accents flip to a dark label.
        if luminance > 0.35 {
            return Color(nsColor: NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1))
        }
        return .white
    }
}

extension View {
    /// A small group label inside a card: sentence case, secondary.
    func aomSectionCaps() -> some View {
        font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMColor.textSecondary)
    }
}

// MARK: - Surfaces

/// The surfaces AOM uses. There is one content surface (the card); wells sit
/// inside it; glass is for floating chrome only.
enum AOMCardStyle: Equatable {
    /// The opaque card: `surface` fill; an outline only with Increase
    /// Contrast or Show Borders.
    case paper
    /// Inset fill inside a card: no edge, no shadow.
    case well
    /// Floating chrome: system glass on macOS 26+, a material before.
    case glass
}

/// Applies one surface style. Cards never cast a shadow at rest and never
/// lift on hover; hover shifts the fill only (c.6).
struct AOMCardSurface: ViewModifier {
    var style: AOMCardStyle = .paper
    var radius: CGFloat = AOMRadius.card
    var padding: CGFloat? = AOMSpace.cardPadding
    var hovering = false
    var pressed = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.aomOpaqueContent) private var opaqueContent
    @Environment(\.aomInSectionCard) private var inCard
    @Environment(\.accessibilityShowBorders) private var showBorders
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AOMTranslucency.defaultsKey) private var translucent = AOMTranslucency.defaultOn
    @AppStorage(AOMTranslucency.levelKey) private var levelName = AOMTranslucency.Level.balanced.rawValue

    /// 7.8 (Codex UI-01): content that can reach the rounded corners (a card
    /// of rows, padding under the radius) is clipped to the card's own
    /// continuous shape, so a first or last row's hover, selection or
    /// coloured fill follows the curve instead of leaving square corners.
    /// The card's shadow and any focus ring outside stay in their own layers.
    static func clipsContent(padding: CGFloat?, radius: CGFloat) -> Bool {
        (padding ?? 0) < radius * 0.6
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch style {
        case .paper where inCard, .glass where inCard:
            // The outer surface already groups these controls. Keep their
            // spacing without a second fill, rim, clip or shadow.
            content.padding(padding ?? 0)
        case .paper:
            // 7.15 (mock-up M04): main-window content is opaque and flat;
            // floating panels keep their glass.
            let glass = translucent && !opaqueContent && !reduceTransparency && contrast != .increased
            let level = AOMTranslucency.Level(rawValue: levelName) ?? .balanced
            content
                .environment(\.aomInSectionCard, true)
                .coordinateSpace(name: AOMSectionCardSpace.space)
                .padding(padding ?? 0)
                .aomClipped(to: shape, Self.clipsContent(padding: padding, radius: radius))
                .background {
                    let fill = pressed ? AOMColor.surfacePressed : (hovering ? AOMColor.surfaceHover : AOMColor.surface)
                    if glass {
                        // 6.5: a glass card — the surface a little see-through
                        // over the window's desktop, a light rim along the top
                        // edge and a soft drop (the shape only, never the text).
                        shape.fill(fill.opacity(colorScheme == .dark ? level.card.dark : level.card.light))
                            .overlay(shape.strokeBorder(LinearGradient(
                                colors: [Color.white.opacity(colorScheme == .dark ? 0.16 : 0.75),
                                         Color.white.opacity(colorScheme == .dark ? 0.03 : 0.2)],
                                startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.07),
                                    radius: hovering ? 12 : 7, y: hovering ? 4 : 2)
                    } else {
                        shape.fill(fill)
                    }
                }
                // 7.22 (DeepSeek 7.21 report §5.3.3): a hairline edge, so a
                // card reads as a surface and not a wireframe on the canvas;
                // Increase Contrast and Show Borders make it 1 pt.
                .overlay {
                    if contrast == .increased || showBorders {
                        shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline, lineWidth: 1)
                            .allowsHitTesting(false)
                    } else if !glass {
                        shape.strokeBorder(AOMColor.hairline.opacity(colorScheme == .dark ? 0.9 : 0.7), lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                }
                .containerShape(shape)
        case .well:
            content
                .padding(padding ?? 0)
                .aomClipped(to: shape, Self.clipsContent(padding: padding, radius: radius))
                .background(AOMColor.sunken, in: shape)
                .overlay {
                    if contrast == .increased || showBorders {
                        shape.strokeBorder(AOMColor.strongLine, lineWidth: 1).allowsHitTesting(false)
                    }
                }
        case .glass:
            content
                .environment(\.aomInSectionCard, true)
                .coordinateSpace(name: AOMSectionCardSpace.space)
                .padding(padding ?? 0)
                .aomChrome(radius: radius)
        }
    }
}

extension View {
    /// Clips to a shape only when asked (a card's rows), so free content
    /// keeps whatever it draws past the card's padding.
    @ViewBuilder
    func aomClipped<S: Shape>(to shape: S, _ clips: Bool) -> some View {
        if clips { clipShape(shape) } else { self }
    }

    /// One AOM surface in the given style.
    func aomCardStyle(_ style: AOMCardStyle = .paper, radius: CGFloat = AOMRadius.card,
                      padding: CGFloat? = AOMSpace.cardPadding,
                      hovering: Bool = false) -> some View {
        modifier(AOMCardSurface(style: style, radius: radius, padding: padding, hovering: hovering))
    }

    /// The content layer's only card style: radius 10, `surface` fill, no
    /// outline (1 pt with Increase Contrast or Show Borders), no shadow, 12 pt
    /// padding for free content (pass 0 when the card holds rows).
    func aomCard(radius: CGFloat = AOMRadius.card, padding: CGFloat? = AOMSpace.cardPadding) -> some View {
        modifier(AOMCardSurface(style: .paper, radius: radius, padding: padding))
    }

}

/// A one-pixel separator that matches the card dividers.
///
/// Inside a section card (`AOMSection`) a horizontal divider at the very top
/// of the card is not drawn: rows draw their separator above themselves, and
/// the first one would sit on the pane's own edge. Until 3.8 a strip of the
/// pane colour covered it; the frosted pane is translucent, so the strip let
/// the line through and added a brighter band (with square ends past the
/// rounded corners) at the top of every pane.
struct AOMDivider: View {
    @Environment(\.colorSchemeContrast) private var dividerContrast
    var axis: Axis = .horizontal
    @Environment(\.displayScale) private var scale
    @Environment(\.aomInSectionCard) private var inSectionCard

    static func lineWidth(displayScale: CGFloat) -> CGFloat { 1 / max(displayScale, 1) }

    var body: some View {
        let line = Self.lineWidth(displayScale: scale)
        if axis == .horizontal {
            if inSectionCard {
                // The section's coordinate space does not move while the page
                // scrolls, so this reads once per layout, not per frame.
                GeometryReader { proxy in
                    if !AOMSectionCardSpace.isAtTop(proxy.frame(in: .named(AOMSectionCardSpace.space))) {
                        Rectangle().fill(dividerContrast == .increased ? AOMColor.hairline : AOMColor.divider)
                    }
                }
                .frame(height: line)
            } else {
                Rectangle().fill(dividerContrast == .increased ? AOMColor.hairline : AOMColor.divider).frame(height: line)
            }
        } else {
            Rectangle().fill(dividerContrast == .increased ? AOMColor.hairline : AOMColor.divider).frame(width: line)
        }
    }
}

/// The coordinate space and environment flag the outer card gives its content,
/// so a divider can tell it is the card's first.
enum AOMSectionCardSpace {
    static let space = "AOMSectionCard"
    /// Within half a point of the card's top edge.
    static func isAtTop(_ frame: CGRect) -> Bool { frame.minY < 0.5 }
}

private struct AOMInSectionCardKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var aomInSectionCard: Bool {
        get { self[AOMInSectionCardKey.self] }
        set { self[AOMInSectionCardKey.self] = newValue }
    }
}

/// The vertical hairline between a sheet's content and its trailing editor.
/// Dragging it resizes the editor, like a split-view divider; the hit area is
/// a few points wider than the line.
///
/// Workbench 2 (D04): pass `displayed` when the pane is drawn narrower than
/// the stored width (the window has no room for it) and `maximum` for the
/// room there is. A drag then starts from what is on screen and stops where
/// the window ends; only a drag writes the stored width, so a window that
/// shrinks and grows again gets the user's width back.
struct AOMResizeDivider: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    /// Which side of the divider the resized pane is on.
    var paneEdge: HorizontalEdge = .trailing
    var displayed: CGFloat? = nil
    var maximum: CGFloat? = nil
    @State private var dragStart: Double?
    @State private var hovering = false

    @Environment(\.displayScale) private var scale
    private static let horizontalPadding = AOMSpace.x1 - 1

    static func layoutWidth(displayScale: CGFloat) -> CGFloat {
        AOMDivider.lineWidth(displayScale: displayScale) + horizontalPadding * 2
    }

    var body: some View {
        AOMDivider(axis: .vertical)
            .padding(.horizontal, Self.horizontalPadding)
            .frame(width: Self.layoutWidth(displayScale: scale))
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != hovering else { return }
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if hovering { NSCursor.pop(); hovering = false }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? displayed.map { Double($0) }
                            ?? AOMPaneWidth.sanitized(width, range: range, fallback: range.lowerBound)
                        dragStart = start
                        let delta = Double(value.translation.width) * (paneEdge == .trailing ? -1 : 1)
                        let next = AOMPaneWidth.dragged(start: start, delta: delta, range: range,
                                                        maximum: maximum.map { Double($0) })
                        if next != width { width = next }
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityHidden(true)
    }
}

// MARK: - Pressable surfaces

/// A row or cell inside a card as a button: a quiet hover wash and the shared
/// press response, no edge of its own. Floating lists (the Files dialog) use
/// it too, at `AOMRadius.control` (7.32.2: was a private copy there).
struct AOMRowButtonStyle: ButtonStyle {
    var radius: CGFloat = AOMRadius.well

    func makeBody(configuration: Configuration) -> some View {
        AOMRowButtonBody(configuration: configuration, radius: radius)
    }
}

private struct AOMRowButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let radius: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            // A disabled row shows no hover (it would promise a click).
            .background(shape.fill(AOMColor.sunken.opacity(configuration.isPressed ? 1 : (hovering && isEnabled ? 0.7 : 0))))
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .aomAnimation(.quick, value: configuration.isPressed)
            .aomAnimation(.quick, value: hovering)
            .onHover { hovering = $0 }
    }
}
// MARK: - Buttons

/// A secondary action in content: the system bordered style. The tint is
/// ignored on purpose; colour is reserved for the primary action and status.
struct AOMTintedButtonStyle: PrimitiveButtonStyle {
    var tint: Color = AOMColor.accent
    var height: CGFloat = 26

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(AOMSoftButtonStyle())
            .controlSize(height >= 32 ? .large : .regular)
    }
}

/// A key cap for shortcut hints: the one keycap in Settings, the ⌘K palette
/// and Workspace (the launcher's glass keeps `AOMCraftKeycap`).
struct AOMKeycap: View {
    let text: String
    /// White-on-transparent rendering for caps inside a selected list row.
    var onSelection = false
    @Environment(\.colorSchemeContrast) private var contrast

    // 7.38: the colours and the border as typed values; as one chain the
    // body took 0.24 s to type-check.
    private var textColor: Color { onSelection ? Color.white.opacity(0.92) : AOMColor.textSecondary }
    private var fill: Color { onSelection ? Color.white.opacity(0.18) : AOMColor.sunken }
    private var border: Color {
        onSelection ? Color.white.opacity(0.35)
                    : (contrast == .increased ? AOMColor.strongLine : AOMColor.hairline)
    }
    private var borderWidth: CGFloat { contrast == .increased ? 1 : 0.5 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
        Text(text)
            .font(AOMFont.badge)
            .foregroundStyle(textColor)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, AOMSpace.x1)
            .frame(minWidth: AOMIcon.row, minHeight: AOMIcon.row)
            .background(fill, in: shape)
            .overlay {
                shape.strokeBorder(border, lineWidth: borderWidth)
            }
            .accessibilityLabel(text)
    }
}

// MARK: - Main-window content role (7.15)

private struct AOMOpaqueContentKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside the main window's pages (mock-up M04): cards there are an
    /// opaque surface with no rim or shadow, whatever Translucent Window says
    /// about the window itself. HUDs, the launcher and floating panels keep
    /// the default (false) and their glass.
    var aomOpaqueContent: Bool {
        get { self[AOMOpaqueContentKey.self] }
        set { self[AOMOpaqueContentKey.self] = newValue }
    }
}

/// The shell's one canvas: every page sits on the same opaque neutral grey
/// (`AOMColor.canvas`), edge to edge under the toolbar, so the system draws
/// the toolbar glass and scroll-edge effect over it. Glass belongs to the
/// functional layer only (HIG Materials; WWDC25 219 "avoid glass on glass").
struct AOMWorkspaceBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AOMTranslucency.defaultsKey) private var translucent = AOMTranslucency.defaultOn
    @AppStorage(AOMTranslucency.levelKey) private var levelName = AOMTranslucency.Level.balanced.rawValue

    /// 6.5 (Raycast's window): the desktop seen through the window, a soft
    /// accent light from the top corner; the pages lay their canvas tint on
    /// top. The opaque canvas otherwise.
    var body: some View {
        Group {
            if translucent && !reduceTransparency && contrast != .increased {
                ZStack {
                    VisualEffectBackground(material: (AOMTranslucency.Level(rawValue: levelName) ?? .balanced).material,
                                           blendingMode: .behindWindow, state: .followsWindowActiveState)
                    // 7.30: no accent or brand light on the chrome — Linear's 2024
                    // redesign took the blue out of its chrome for a neutral,
                    // timeless look; the desktop shows through the material alone.
                }
            } else {
                AOMColor.canvas
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// 7.8 (Codex WIN-01): the page's canvas tint over the window's blur, as a
/// view that re-reads Translucent window and its level — so switching either
/// in Settings changes an open window at once (the shared dynamic colour was
/// resolved once and kept). Opaque with Reduce Transparency or Increase
/// Contrast; the user's own setting returns when those are turned off.
struct AOMPageTint: View {
    @AppStorage(AOMTranslucency.defaultsKey) private var translucent = AOMTranslucency.defaultOn
    @AppStorage(AOMTranslucency.levelKey) private var levelName = AOMTranslucency.Level.balanced.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dark = colorScheme == .dark
        let base = dark ? NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1)
                        : NSColor(srgbRed: 0.969, green: 0.965, blue: 0.953, alpha: 1)
        let alpha = AOMTranslucency.pageAlpha(enabled: translucent, reduceTransparency: reduceTransparency,
                                              increaseContrast: contrast == .increased, dark: dark,
                                              level: AOMTranslucency.Level(rawValue: levelName) ?? .balanced)
        Color(nsColor: base.withAlphaComponent(alpha))
            .accessibilityHidden(true)
    }
}

// MARK: - Surfaces

extension View {

    /// Bottom floating confirmation shared by every page: a glass capsule
    /// (floating chrome), announced to VoiceOver. Failures use `.danger` and
    /// say why; an item may offer one action ("Undo").
    func aomToast(_ model: AOMToastModel) -> some View {
        modifier(AOMToastModelPresenter(model: model))
    }
}

private struct AOMToastModelPresenter: ViewModifier {
    @ObservedObject var model: AOMToastModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message = model.message {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: model.tone.symbol)
                            .foregroundStyle(model.tone.color)
                            .accessibilityHidden(true)
                        Text(message)
                            .foregroundStyle(AOMColor.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if let title = model.actionTitle {
                            Button(title) { model.performAction() }
                                .aomGlassButton()
                                .controlSize(.small)
                                // A hidden page's toast must not take ⌘Z.
                                .aomShortcut("z")
                        }
                    }
                    .font(AOMFont.body.weight(.medium))
                    .padding(.leading, AOMSpace.x3)
                    .padding(.trailing, model.actionTitle == nil ? AOMSpace.x3 : AOMSpace.x2)
                    .padding(.vertical, AOMSpace.x2 - 1)
                    .frame(maxWidth: AOMSize.toastMaxWidth)
                    .fixedSize(horizontal: true, vertical: false)
                    .aomChrome(radius: AOMRadius.panel, role: .hud, inWindow: true)
                    .padding(.bottom, AOMSpace.x4)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .accessibilityElement(children: .contain)
                    .onAppear {
                        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                             userInfo: [.announcement: message,
                                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
                    }
                }
            }
            .aomAnimation(.standard, value: model.message)
    }
}

// MARK: - Stat strip

/// One figure in an `AOMStatStrip`.
struct AOMStatItem: Identifiable {
    var id: String { title }
    let title: String
    let value: String
    var unit: String?
    var detail: String?
    let systemImage: String
    var tint: Color = AOMColor.accent
    var action: (() -> Void)?
}

/// Summary figures as one integrated band: equal columns divided by
/// hairlines instead of a row of separate cards. Each cell is its label
/// (Caption, secondary) over the figure (Title 2 medium) and its unit
/// (Caption). Columns with an action are buttons.
struct AOMStatStrip: View {
    let items: [AOMStatItem]
    /// Figures per row; `nil` keeps them all on one row.
    var columns: Int?

    var body: some View {
        let perRow = max(1, columns ?? items.count)
        let rows = stride(from: 0, to: items.count, by: perRow).map { Array(items[$0..<min($0 + perRow, items.count)]) }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                if rowIndex > 0 {
                    AOMDivider().padding(.horizontal, AOMSpace.x3)
                }
                // Top-aligned: a cell with a detail line must not push its
                // neighbours' values down half a line.
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            AOMDivider(axis: .vertical).padding(.vertical, AOMSpace.x3)
                        }
                        AOMStatCell(item: item).padding(AOMSpace.x1)
                    }
                    // Keep column widths equal on a short last row.
                    ForEach(0..<(perRow - row.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity).padding(AOMSpace.x1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct AOMStatCell: View {
    let item: AOMStatItem

    var body: some View {
        if let action = item.action {
            Button(action: action) { content(navigates: true) }
                .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.card))
                .help("Open \(item.title)")
        } else {
            content(navigates: false)
        }
    }

    private func content(navigates: Bool) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x1 + 2) {
                Image(systemName: item.systemImage)
                    .imageScale(.small)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
                Text(item.title)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(1)
                if navigates {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(AOMColor.textTertiary)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1 + 1) {
                    Text(item.value)
                        .font(AOMFont.metricLarge)
                        .foregroundStyle(AOMColor.text)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let unit = item.unit {
                        Text(unit)
                            .font(AOMFont.caption)
                            .foregroundStyle(AOMColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                if let detail = item.detail {
                    Text(detail)
                        .font(AOMFont.caption)
                        .foregroundStyle(AOMColor.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, AOMSpace.cardPadding)
        .padding(.vertical, AOMSpace.x2 + AOMSpace.x0_5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title, item.value, item.unit, item.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.aomIf(navigates, .isButton))
    }
}

// MARK: - Empty state

/// An empty state centred in the space it is given (e.5), laid out like
/// `ContentUnavailableView` at the page's scale: a 28 pt hierarchical symbol,
/// the title in Body medium, one sentence in Callout secondary and at most
/// one action at regular size, about 130 pt tall in all.
struct AOMEmptyState<Actions: View>: View {
    let title: String
    let systemImage: String
    let message: String
    @ViewBuilder var actions: Actions

    init(_ title: String, systemImage: String, message: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.actions = actions()
    }

    @Environment(\.aomPageTab) private var pageTab

    var body: some View {
        VStack(spacing: AOMSpace.x2) {
            // 7.30 (design spec v2, colour): the page's hue stays in its
            // header; an empty state is a neutral glyph.
            Image(systemName: systemImage)
                .font(.system(size: AOMIcon.empty, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AOMColor.textSecondary)
                .frame(height: AOMIcon.empty)
                .accessibilityHidden(true)
            VStack(spacing: AOMSpace.x1) {
                Text(title)
                    .font(pageTab == nil ? AOMFont.headline : AOMFont.title)
                    .foregroundStyle(AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(AOMFont.callout)
                    .foregroundStyle(AOMColor.textSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: AOMSize.readableText)
            // Narrow columns (the Automation list) must stack the actions
            // instead of clipping them: try one row first, fall back to a
            // leading-aligned column.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) { actions }
                VStack(alignment: .leading, spacing: AOMSpace.x2) { actions }
            }
            .controlSize(.regular)
            .padding(.top, AOMSpace.x1)
        }
        .padding(.horizontal, AOMSpace.pageMargin)
        .padding(.vertical, AOMSpace.x4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Toast state

/// Shared transient-message timer used by the pages' `aomToast`. 3.4: a
/// toast can carry a tone and one action ("Undo"), which keeps it on screen
/// longer (`AOMMotion.undoToastSeconds`) so the action can be reached.
@MainActor
final class AOMToastModel: ObservableObject {
    @Published private(set) var message: String?
    @Published private(set) var tone: AOMTone = .success
    @Published private(set) var actionTitle: String?
    private(set) var action: (() -> Void)?
    /// 7.40.2: whether the action on screen is an Undo that only the toast holds.
    private var actionNeedsUndoHandOff = false
    private var task: Task<Void, Never>?

    /// `undoRegistered`: the change is already on ⌘Z (`AOMUndo.perform`), so
    /// the toast's Undo is only a shortcut to it. Otherwise an Undo the next
    /// toast replaces is handed to the window's Edit › Undo instead of being
    /// lost (one toast at a time, 6 seconds).
    func show(_ text: String, tone: AOMTone = .success, seconds: Double? = nil,
              actionTitle: String? = nil, undoRegistered: Bool = false, action: (() -> Void)? = nil) {
        handOffUndo()
        task?.cancel()
        actionNeedsUndoHandOff = action != nil && (actionTitle ?? "Undo") == "Undo" && !undoRegistered
        self.tone = tone
        self.actionTitle = action == nil ? nil : (actionTitle ?? "Undo")
        self.action = action
        message = text
        let duration = seconds ?? (action == nil ? AOMMotion.toastSeconds : AOMMotion.undoToastSeconds)
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    /// Runs the toast's action (Undo) once and hides the toast.
    func performAction() {
        let run = action
        actionNeedsUndoHandOff = false
        dismiss()
        run?()
    }

    private func handOffUndo() {
        guard actionNeedsUndoHandOff, let action, let name = message,
              let undoManager = NSApplication.shared.keyWindow?.undoManager ?? NSApplication.shared.mainWindow?.undoManager else { return }
        actionNeedsUndoHandOff = false
        undoManager.registerUndo(withTarget: self) { _ in MainActor.assumeIsolated { action() } }
        undoManager.setActionName(name)
    }

    func dismiss() {
        task?.cancel()
        message = nil
        actionTitle = nil
        action = nil
    }
}

// MARK: - Relative time

/// 7.40: the one relative-date helper. The clipboard shelf, the capture
/// history overlay and the automation rows each had their own copy; the
/// overlay's said "5m ago" in English whatever the system language.
enum AOMRelativeTime {
    enum Style {
        /// "5 min. ago" — lists and accessories.
        case abbreviated
        /// "16 minutes ago", "yesterday" — the clipboard shelf's cards.
        case full
    }

    private static let abbreviated: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static let full: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter
    }()

    static func string(_ date: Date, now: Date = Date(), style: Style = .abbreviated) -> String {
        if now.timeIntervalSince(date) < 60 { return String(localized: "Just now") }
        let formatter = style == .full ? full : abbreviated
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}
