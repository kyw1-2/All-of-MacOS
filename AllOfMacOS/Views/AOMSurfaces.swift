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
        font(AOMFont.caption.weight(.semibold)).foregroundStyle(AOMColor.textGuide)
    }
}

// MARK: - Surfaces

/// The one content surface, the card. Cards never cast a shadow at rest and
/// never lift on hover; hover shifts the fill only (c.6). 7.60: the well and
/// glass styles and the pressed fill had no caller (line audit W15).
struct AOMCardSurface: ViewModifier {
    var radius: CGFloat = AOMRadius.card
    var padding: CGFloat? = AOMSpace.cardPadding
    var hovering = false
    @Environment(\.aomInSectionCard) private var inCard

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
        if inCard {
            // The outer surface already groups these controls. Keep their
            // spacing without a second fill, rim, clip or shadow.
            content.padding(padding ?? 0)
        } else {
            // 9.0: a group is a white card on the grey page (a lighter one in
            // Dark), with a short shadow and no outline; glass is chrome only,
            // so cards are opaque. A line appears only with Increase Contrast
            // or Show Borders.
            content
                .environment(\.aomInSectionCard, true)
                .coordinateSpace(name: AOMSectionCardSpace.space)
                .padding(padding ?? 0)
                // Rows stay clear of the round corners.
                .padding(.vertical, padding == 0 && radius >= AOMRadius.card ? AOMSpace.x1 : 0)
                .aomClipped(to: shape, Self.clipsContent(padding: padding, radius: radius))
                .background { AOMCardFill(shape: shape, hovering: hovering) }
                .aomCardOutline(radius: radius)
                .containerShape(shape)
        }
    }
}

/// Stationary groups use a fine edge in both appearances. Dark uses a
/// lighter fill with one hairline and no shadow, since black on black says
/// nothing. Under the pointer the fill changes and nothing lifts (N021). With
/// Increase Contrast or Show Borders every card has the same 1 pt line.
struct AOMCardFill<S: InsettableShape>: View {
    let shape: S
    var hovering = false
    var fill: Color?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.aomContrast) private var contrast
    @Environment(\.accessibilityShowBorders) private var showBorders

    var body: some View {
        let color = fill ?? (hovering ? AOMColor.groupHover : AOMColor.group)
        if contrast == .increased || showBorders {
            shape.fill(color)
                .overlay { shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline, lineWidth: 1) }
        } else if scheme == .dark {
            shape.fill(color).overlay { shape.strokeBorder(.white.opacity(0.06), lineWidth: 0.5) }
        } else {
            shape.fill(color).overlay { shape.strokeBorder(AOMColor.hairline.opacity(0.55), lineWidth: 0.5) }
        }
    }
}

/// The line a card has with Increase Contrast or Show Borders, over content
/// whose own fill (a selected row, a pressed tile) reaches the card's edge.
private struct AOMCardOutline: ViewModifier {
    let radius: CGFloat
    @Environment(\.aomContrast) private var contrast
    @Environment(\.accessibilityShowBorders) private var showBorders

    func body(content: Content) -> some View {
        content.overlay {
            if contrast == .increased || showBorders {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMColor.hairline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 9.0-o (N012, N021; spec F15): the one shadow anything on a page has, a step
/// off the ground. The sky card's was its own blue, 20 pt wide.
private struct AOMCardShadow: ViewModifier {
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.aomContrast) private var contrast

    func body(content: Content) -> some View {
        content.shadow(color: AOMColor.cardShadow.opacity(on && scheme == .light && contrast != .increased ? 0.09 : 0), radius: 4, y: 1)
    }
}

extension View {
    /// The shadow of a card, for a surface that draws its own fill (a hero).
    func aomCardShadow(_ on: Bool = true) -> some View { modifier(AOMCardShadow(on: on)) }

    /// The line of a card with Increase Contrast or Show Borders, above it.
    func aomCardOutline(radius: CGFloat = AOMRadius.card) -> some View { modifier(AOMCardOutline(radius: radius)) }

    /// 9.0: the shared card fill behind content that sets its own padding.
    func aomCardBackground(radius: CGFloat = AOMRadius.card, hovering: Bool = false, fill: Color? = nil) -> some View {
        background { AOMCardFill(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), hovering: hovering, fill: fill) }
    }

    /// Clips to a shape only when asked (a card's rows), so free content
    /// keeps whatever it draws past the card's padding.
    @ViewBuilder
    func aomClipped<S: Shape>(to shape: S, _ clips: Bool) -> some View {
        if clips { clipShape(shape) } else { self }
    }

    /// The content layer's only card style: radius 18, the group fill, a short
    /// shadow in Light, no outline (1 pt with Increase Contrast or Show
    /// Borders), 16 pt padding for free content (pass 0 when it holds rows).
    func aomCard(radius: CGFloat = AOMRadius.card, padding: CGFloat? = AOMSpace.cardPadding, hovering: Bool = false) -> some View {
        modifier(AOMCardSurface(radius: radius, padding: padding, hovering: hovering))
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
    @Environment(\.aomContrast) private var dividerContrast
    var axis: Axis = .horizontal
    @Environment(\.displayScale) private var scale
    @Environment(\.aomInSectionCard) private var inSectionCard

    static func lineWidth(displayScale: CGFloat) -> CGFloat { 1 / max(displayScale, 1) }

    var body: some View {
        let line = Self.lineWidth(displayScale: scale)
        if axis == .horizontal {
            let rule = Rectangle().fill(dividerContrast == .increased ? AOMColor.hairline : AOMColor.divider).frame(height: line)
            if inSectionCard {
                // 9.2: looked at as it is drawn. A GeometryReader in every row
                // had the card laid out a second time.
                rule.visualEffect { line, proxy in
                    line.opacity(AOMSectionCardSpace.isAtTop(proxy.frame(in: .named(AOMSectionCardSpace.space))) ? 0 : 1)
                }
            } else {
                rule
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
/// the window ends; only a drag writes the stored width (`AOMStoredWidth`),
/// so a window that shrinks and grows again gets the user's width back.
struct AOMResizeDivider: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    /// Which side of the divider the resized pane is on.
    var paneEdge: HorizontalEdge = .trailing
    var displayed: CGFloat? = nil
    var maximum: CGFloat? = nil
    /// Beside a card the line is only a handle that shows under the pointer.
    var line = true
    @State private var dragStart: Double?
    @State private var hovering = false

    @Environment(\.displayScale) private var scale
    private static let horizontalPadding = AOMSpace.x1 - 1

    static func layoutWidth(displayScale: CGFloat) -> CGFloat {
        AOMDivider.lineWidth(displayScale: displayScale) + horizontalPadding * 2
    }

    var body: some View {
        Group {
            if line {
                AOMDivider(axis: .vertical).padding(.horizontal, Self.horizontalPadding)
            } else {
                Capsule().fill(hovering ? AOMColor.textTertiary : .clear)
                    .frame(width: AOMSpace.x1, height: AOMSpace.x10)
                    .frame(maxHeight: .infinity)
            }
        }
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
    /// 8.4: a cell in a grid of tiles (the menu bar panel's Quick Actions)
    /// dips when pressed, like a button; list rows stay still.
    var dips = false

    func makeBody(configuration: Configuration) -> some View {
        AOMRowButtonBody(configuration: configuration, radius: radius, dips: dips)
    }

    /// 8.9 (R-13): list and settings rows show no hover fill, only the
    /// press and selection fills. Tiles (`dips`) are objects and keep it.
    static func fillOpacity(pressed: Bool, hovering: Bool, enabled: Bool, dips: Bool) -> Double {
        if pressed { return 0.10 }
        return dips && hovering && enabled ? 0.05 : 0
    }
}

private struct AOMRowButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let radius: CGFloat
    let dips: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            // A disabled row shows no hover (it would promise a click).
            // 7.46: hover 5 %, press 10 % of the label colour, 0.12 s, no scale.
            .background(shape.fill(Color.primary.opacity(AOMRowButtonStyle.fillOpacity(pressed: configuration.isPressed, hovering: hovering, enabled: isEnabled, dips: dips))))
            .contentShape(shape)
            .opacity(isEnabled ? 1 : AOMDim.off)
            .aomPressDip(dips && configuration.isPressed)
            .aomAnimation(.hover, value: configuration.isPressed)
            .aomAnimation(.hover, value: hovering)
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
    /// 7.48: the larger cap at the end of Workspace's command field.
    var prominent = false
    @Environment(\.aomContrast) private var contrast

    // 7.38: the colours and the border as typed values; as one chain the
    // body took 0.24 s to type-check.
    private var textColor: Color { onSelection ? Color.white.opacity(AOMDim.hover) : AOMColor.textGuide }
    private var fill: Color { onSelection ? AOMFill.dark(.chosen) : AOMColor.sunken }
    private var border: Color {
        onSelection ? Color.white.opacity(0.35)
                    : (contrast == .increased ? AOMColor.strongLine : AOMColor.hairline)
    }
    private var borderWidth: CGFloat { contrast == .increased ? 1 : 0.5 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        Text(text)
            .aomText(prominent ? AOMFont.callout.weight(.medium) : AOMFont.badge, textColor)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, prominent ? AOMSpace.x2 : AOMSpace.x1)
            .frame(minWidth: prominent ? AOMIcon.hitArea : AOMIcon.row,
                   minHeight: prominent ? AOMIcon.hitArea : AOMIcon.row)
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
    @Environment(\.aomReduceTransparency) private var reduceTransparency
    @Environment(\.aomContrast) private var contrast
    @AppStorage(AOMTranslucency.defaultsKey) private var translucent = AOMTranslucency.defaultOn
    @AppStorage(AOMTranslucency.levelKey) private var levelName = AOMTranslucency.Level.balanced.rawValue

    /// 6.5: the desktop seen through the window; the pages lay their canvas
    /// tint on top. The opaque canvas otherwise, which macOS 26 also draws
    /// under a floating sidebar.
    /// 9.0: on macOS 26 and later too. Since 8.16 the window there was solid
    /// and the page a grey material over it, whatever the setting said.
    var body: some View {
        Group {
            if translucent && !reduceTransparency && contrast != .increased {
                VisualEffectBackground(material: (AOMTranslucency.Level(rawValue: levelName) ?? .balanced).material,
                                       blendingMode: .behindWindow, state: .followsWindowActiveState)
                    .ignoresSafeArea()
            } else if #available(macOS 26.0, *) {
                AOMColor.canvas.backgroundExtensionEffect()
            } else {
                AOMColor.canvas.ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct AOMPageTintedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var aomPageTinted: Bool {
        get { self[AOMPageTintedKey.self] }
        set { self[AOMPageTintedKey.self] = newValue }
    }
}

extension View {
    /// The page's ground, drawn once however many panes and pages sit inside
    /// it: a second tint over the window's blur would show as a step.
    func aomPageGround() -> some View {
        environment(\.aomPageTinted, true).background(AOMPageTint())
    }
}

/// 7.8 (Codex WIN-01): the page's canvas tint over the window's blur, as a
/// view that re-reads Translucent window and its level — so switching either
/// in Settings changes an open window at once (the shared dynamic colour was
/// resolved once and kept). Opaque with Reduce Transparency or Increase
/// Contrast; the user's own setting returns when those are turned off.
///
/// 9.0-o (N004, N025): neutral on every page. A tool's colour is on its tile
/// and on the plate of what is selected, where it says which tool; a light of
/// the same colour behind the whole page said it once more and meant nothing.
private struct AOMPageTint: View {
    @AppStorage(AOMTranslucency.defaultsKey) private var translucent = AOMTranslucency.defaultOn
    @AppStorage(AOMTranslucency.levelKey) private var levelName = AOMTranslucency.Level.balanced.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.aomReduceTransparency) private var reduceTransparency
    @Environment(\.aomContrast) private var contrast
    @Environment(\.aomPageTinted) private var tinted

    var body: some View {
        if !tinted { ground.ignoresSafeArea(edges: .top).accessibilityHidden(true) }
    }

    /// The canvas laid over the window's blur, solid without it.
    private var ground: some View {
        AOMColor.canvas.opacity(Double(AOMTranslucency.pageAlpha(
            enabled: translucent, reduceTransparency: reduceTransparency, increaseContrast: contrast == .increased,
            dark: colorScheme == .dark, level: AOMTranslucency.Level(rawValue: levelName) ?? .balanced)))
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
    @Environment(\.aomReduceMotion) private var reduceMotion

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
                            .help(message)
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
                    .aomText(AOMFont.caption, AOMColor.textGuide)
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
                        .aomText(AOMFont.metricLarge, AOMColor.text)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let unit = item.unit {
                        Text(unit)
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                            .lineLimit(1)
                    }
                }
                if let detail = item.detail {
                    Text(detail)
                        .aomText(AOMFont.caption, AOMColor.textGuide)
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

/// The shared native empty state. Give a reason in one sentence and one
/// main action; keep any existing secondary command accessible.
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

    var body: some View {
        // A plain symbol over one sentence, what it means and one large button
        // (Things 3's "a clean sheet of paper"), as macOS's own empty lists
        // are drawn. A region too low for the symbol keeps the words.
        ViewThatFits(in: .vertical) {
            VStack(spacing: AOMSpace.x3) {
                AOMTitleMark(systemImage, font: AOMFont.hero).accessibilityHidden(true)
                words
            }
            words
        }
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        VStack(spacing: AOMSpace.x2) {
            Text(title)
                .font(AOMFont.section)
                .foregroundStyle(AOMColor.text)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if !message.isEmpty {
                Text(message)
                    .font(AOMFont.callout)
                    .foregroundStyle(AOMColor.textGuide)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: AOMSize.readableText)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) { actions }
                VStack(alignment: .center, spacing: AOMSpace.x2) { actions }
            }
            // 8.4 (design-8.4 R1): the action that starts an empty page
            // is the page's one big button.
            .controlSize(.large)
            .padding(.top, AOMSpace.x1)
        }
    }
}

/// 9.3 (U4): an empty place says which kind it is. Nothing there yet is an
/// `AOMEmptyState` of its own words; these three are the same everywhere.
extension AOMEmptyState where Actions == Button<Text> {
    /// A search that finds nothing, with the way back to all.
    static func noResults(for query: String, clear: @escaping @MainActor () -> Void) -> Self {
        Self("No Results for “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”", systemImage: "magnifyingglass",
             message: "Check the spelling or try other words.") {
            Button("Clear Search") { clear() }
        }
    }

    /// It is there, but reading it failed.
    static func unreadable(_ title: String, message: String, retry: @escaping @MainActor () -> Void) -> Self {
        Self(title, systemImage: "exclamationmark.triangle", message: message) { Button("Try Again") { retry() } }
    }

    /// macOS doesn't let AOM look.
    static func noPermission(_ permission: AOMPermission, _ title: String, message: String) -> Self {
        Self(title, systemImage: "lock.circle", message: message) {
            Button("Open System Settings") { _ = permission.openSettings() }
        }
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
        Self.say(text)
        let duration = seconds ?? (action == nil ? AOMMotion.toastSeconds : AOMMotion.undoToastSeconds)
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    /// 9.3.1: each message as it is shown. The view said it when it appeared,
    /// and one that takes the place of another doesn't appear.
    private static func say(_ text: String) {
        guard let app = NSApp else { return }
        NSAccessibility.post(element: app, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// Runs the toast's action (Undo) once and hides the toast.
    func performAction() {
        let run = action
        actionNeedsUndoHandOff = false
        dismiss()
        run?()
    }

    /// 9.3.1: what a handed-over Undo belongs to. An undo manager doesn't hold
    /// its target, and this model goes with its page, before the window does.
    private final class UndoTarget {}
    private static let undoTarget = UndoTarget()

    private func handOffUndo() {
        guard actionNeedsUndoHandOff, let action, let name = message,
              let undoManager = NSApplication.shared.keyWindow?.undoManager ?? NSApplication.shared.mainWindow?.undoManager else { return }
        actionNeedsUndoHandOff = false
        undoManager.registerUndo(withTarget: Self.undoTarget) { _ in MainActor.assumeIsolated { action() } }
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
