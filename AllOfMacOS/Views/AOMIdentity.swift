import AOMCore
import AppKit
import SwiftUI

// AOM 5.0 "Studio" identity layer.
//
// Up to 4.x every page and tool drew the same monochrome symbol tinted with
// the accent, so eleven tools read as one undifferentiated list. 5.0 gives
// each destination a fixed identity, the way System Settings, Raycast and
// Loop do: a filled SF Symbol in white on a squircle filled with the tool's
// own hue. The identity is used where a person looks for *which* tool they
// are in or about to open — the sidebar, the page header, the action bar,
// Workspace cards, the ⌘K palette, setting-row symbols and empty states.
// Interaction (switches, selection, prominent buttons) keeps the system
// accent, so controls behave identically on every page; status keeps the
// semantic colours with a glyph and words.

/// What a destination looks like: a filled symbol on a coloured squircle.
struct AOMIdentity: Equatable {
    let symbol: String
    let color: Color
    /// 9.0: the icon tile's gradient; nil takes `color`'s own.
    var tint: AOMTint?

    init(symbol: String, color: Color, tint: AOMTint? = nil) {
        self.symbol = symbol
        self.color = color
        self.tint = tint
    }

    /// The outline form of `symbol`, for the sidebar and the launcher's rows.
    var outlineSymbol: String { Self.outline(symbol) }

    /// 7.54: only a whole ".fill" part comes off, and only when the outline
    /// exists. Removing the text anywhere made "rectangle.lefthalf.filled"
    /// "rectangle.lefthalfed", a symbol that isn't there: the launcher drew
    /// Tile Window Left Half, Right Half and Dim Behind Front Window blank.
    static func outline(_ symbol: String) -> String {
        let outline = symbol.split(separator: ".").filter { $0 != "fill" }.joined(separator: ".")
        guard outline != symbol, NSImage(systemSymbolName: outline, accessibilityDescription: nil) != nil else { return symbol }
        return outline
    }

    /// The fill of the squircle. (7.30: the two-hue brand gradient Workspace
    /// wore is the app icon's alone; every mark is one hue.)
    var fill: AnyShapeStyle { tint.map { AnyShapeStyle($0.tile) } ?? AnyShapeStyle(color.gradient) }

    /// Neutral identity for Settings categories and anything without a tool.
    static func neutral(_ symbol: String) -> AOMIdentity {
        AOMIdentity(symbol: symbol, color: AOMBrand.graphite, tint: .graphite)
    }
}

/// Neutral identity colours. 7.30 (design spec v2): the indigo-to-magenta
/// brand pair (#544EE3 → #D93F96) is the app icon's only and no longer a token.
enum AOMBrand {
    /// System Settings' "General" grey: Workspace, Settings, neutral rows (7.57: lighter in Dark, 5:1 on the sidebar).
    static let graphite = Color.aomInk(0x7E828C, 0xA6A9B1, 0x646870, 0xC1C4CA)
    /// Recap: rose, clear of the danger red (9.0; Focus wore it before).
    static let rose = Color.aomInk(0xE04C78, 0xFD83A1, 0xB9355F, 0xFEAEBE)
    /// Menu Bar: a muted lavender, system chrome rather than a tool's colour.
    static let lavender = Color.aomInk(0x8E79AF, 0xB3A2CF, 0x725F8F, 0xCBBEE1)
}

extension AOMMainTab {
    /// The destination's fixed identity (symbol + hue).
    var identity: AOMIdentity {
        switch self {
        // 9.0: Today is the day ahead (a sunrise), Recap the week behind.
        case .home: return AOMIdentity(symbol: "sun.horizon.fill", color: AOMBrand.graphite, tint: .sunrise)
        case .gestures: return AOMIdentity(symbol: "bolt.fill", color: AOMModule.automation.hue, tint: AOMModule.automation.tint)
        case .snapping: return AOMIdentity(symbol: "rectangle.split.2x2.fill", color: AOMModule.tiling.hue, tint: AOMModule.tiling.tint)
        case .capture: return AOMIdentity(symbol: "camera.viewfinder", color: AOMModule.capture.hue, tint: AOMModule.capture.tint)
        case .clipboard: return AOMIdentity(symbol: "doc.on.clipboard.fill", color: AOMModule.clipboard.hue, tint: AOMModule.clipboard.tint)
        case .audio: return AOMIdentity(symbol: "waveform", color: AOMModule.audio.hue, tint: AOMModule.audio.tint)
        case .tools: return AOMIdentity(symbol: "wrench.and.screwdriver.fill", color: AOMModule.systemTools.hue, tint: AOMModule.systemTools.tint)
        case .insights: return AOMIdentity(symbol: "chart.bar.fill", color: AOMBrand.rose, tint: .rose)
        case .folderRules: return AOMIdentity(symbol: "folder.fill.badge.gearshape", color: AOMModule.folderRules.hue, tint: AOMModule.folderRules.tint)
        case .textActions: return AOMIdentity(symbol: "character.cursor.ibeam", color: AOMModule.textActions.hue, tint: AOMModule.textActions.tint)
        case .files: return AOMIdentity(symbol: "doc.on.doc.fill", color: AOMModule.files.hue, tint: AOMModule.files.tint)
        case .focus: return AOMIdentity(symbol: "timer", color: AOMModule.focus.hue, tint: AOMModule.focus.tint)
        case .menuBar: return AOMIdentity(symbol: "menubar.rectangle", color: AOMBrand.lavender, tint: .graphite)
        }
    }
}

extension AOMModule {
    var identity: AOMIdentity { tab.identity }
}


// MARK: - The mark

/// How strongly a mark carries its hue (6.0 "Calm", after the 5.0 reviews:
/// saturated squircles on every row read as decoration, not information).
enum AOMMarkStyle {
    /// The glyph in its hue on a soft wash of the same hue (Linear, Craft,
    /// Notion): the default wherever a destination or command is listed.
    case tinted
    /// The glyph alone in its hue, no plate (Things' sidebar).
    case glyph
    /// White glyph on the solid hue: reserved for the app's own brand mark.
    case solid
}

/// A destination's or command's mark. Off items turn grey (no filter
/// layers, so long lists never render offscreen); Increase Contrast adds an
/// edge to plated styles. On a selected row of a key window it turns white.
struct AOMAppIcon: View {
    let identity: AOMIdentity
    var size: CGFloat = AOMIcon.identityRow
    var active = true
    var style: AOMMarkStyle = .tinted
    /// 7.30 (design spec v2, colour): a mark carries its hue only where the
    /// hue is information — the page's own header (`AOMHeroBand`) and status
    /// (notices, live recording, tones). Lists, the sidebar, the palette and
    /// Settings rows draw it neutral, so a screen has at most the accent and
    /// a status colour.
    var colored = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.backgroundProminence) private var prominence

    init(_ identity: AOMIdentity, size: CGFloat = AOMIcon.identityRow, active: Bool = true,
         style: AOMMarkStyle = .tinted, colored: Bool = false) {
        self.identity = identity
        self.size = size
        self.active = active
        self.style = style
        self.colored = colored
    }

    init(_ tab: AOMMainTab, size: CGFloat = AOMIcon.identityRow, active: Bool = true,
         style: AOMMarkStyle = .tinted, colored: Bool = false) {
        self.init(tab.identity, size: size, active: active, style: style, colored: colored)
    }

    private var hue: Color {
        guard active else { return AOMColor.textTertiary }
        // 7.30 (HIG Sidebars: "by default, sidebar icons use your app's
        // accent color" and follow the one people choose): a glyph mark —
        // the sidebar's — takes the system accent; other neutral marks grey.
        guard colored else { return style == .glyph ? AOMColor.accent : AOMColor.textSecondary }
        return identity.color
    }

    /// A neutral mark is never a white glyph on grey: it's the quiet plate.
    private var shownStyle: AOMMarkStyle { !colored && style == .solid ? .tinted : style }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: (size * 0.28).rounded(), style: .continuous)
        let onSelection = prominence == .increased
        switch shownStyle {
        case .glyph:
            // 7.30: at the sidebar's text size (Finder), not filling the frame.
            // 7.33 (UI UX Pro Max, "one icon style per hierarchy level"): the
            // sidebar mixed filled and outline glyphs; all are outline now, as
            // Finder and Mail draw a sidebar.
            Image(systemName: identity.outlineSymbol)
                .font(.system(size: (size * 0.65).rounded(), weight: .regular))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(onSelection ? Color.white : hue)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        case .tinted:
            Image(systemName: identity.symbol)
                .font(.system(size: (size * 0.5).rounded(), weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(onSelection ? Color.white : hue)
                .frame(width: size, height: size)
                .background(onSelection ? Color.white.opacity(0.2)
                                : (colored ? hue.opacity(scheme == .dark ? 0.2 : 0.12) : AOMColor.track), in: shape)
                .overlay {
                    if contrast == .increased { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
                }
                .accessibilityHidden(true)
        case .solid:
            AOMIconTile(identity: identity, size: size, active: active)
        }
    }
}

/// 9.0 (second pass): a tool's icon as macOS draws an app's or a System
/// Settings pane's — a white symbol on a rounded square in the tool's two
/// colours, a light top edge and a soft contact shadow. Grey when the tool
/// is off. Decorative: the row beside it says the name.
struct AOMIconTile: View {
    let identity: AOMIdentity
    var size: CGFloat = AOMIcon.sidebarTile
    var active = true
    @Environment(\.colorSchemeContrast) private var contrast

    init(identity: AOMIdentity, size: CGFloat = AOMIcon.sidebarTile, active: Bool = true) {
        self.identity = identity
        self.size = size
        self.active = active
    }

    init(_ symbol: String, tint: AOMTint, size: CGFloat = AOMIcon.sidebarTile, active: Bool = true) {
        self.init(identity: AOMIdentity(symbol: symbol, color: tint.bottomColor, tint: tint), size: size, active: active)
    }

    /// The corner macOS gives a rounded-square icon of `size`.
    static func radius(_ size: CGFloat) -> CGFloat { size * 0.24 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius(size), style: .continuous)
        Image(systemName: identity.symbol)
            .font(.system(size: (size * 0.5).rounded(), weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.16), radius: 0.5, y: 0.5)
            .frame(width: size, height: size)
            .background {
                shape.fill(active ? identity.fill : AnyShapeStyle(AOMTint.graphite.tile.opacity(0.7)))
                    .shadow(color: .black.opacity(0.18), radius: max(0.5, size * 0.035), y: max(0.5, size * 0.03))
            }
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(AOMColor.strongLine, lineWidth: 1)
                } else {
                    // The light from above, as on every macOS icon.
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.04)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Page identity in the environment

private struct AOMPageTabKey: EnvironmentKey {
    static let defaultValue: AOMMainTab? = nil
}

extension EnvironmentValues {
    /// The main-window page a view belongs to (set by `AOMPageHost`). Rows,
    /// headers and empty states use it to draw the page's identity; views
    /// outside the main window (Settings, sheets, HUDs) see nil and stay neutral.
    var aomPageTab: AOMMainTab? {
        get { self[AOMPageTabKey.self] }
        set { self[AOMPageTabKey.self] = newValue }
    }
}

/// A setting row's symbol (6.0): a neutral glyph in a fixed column. Colour
/// marks *which tool*; a row inside a tool needs no second colour.
struct AOMRowIcon: View {
    let symbol: String
    var size: CGFloat = AOMIcon.identityRow
    var active = true

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: (size * 0.7).rounded(), weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(active ? AOMColor.textSecondary : AOMColor.textTertiary)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// MARK: - The tool's glyph (7.46)

/// 7.46 (Paste, System Settings, Workspace tiles): a tool's mark is its
/// outline SF Symbol in the tool's hue, hierarchical, with no tile behind it.
/// White on a selected sidebar row while the window is active
/// (`backgroundProminence`), the selection's grey otherwise; grey when the
/// tool is off.
struct AOMToolGlyph: View {
    let identity: AOMIdentity
    var active = true
    @Environment(\.backgroundProminence) private var prominence

    init(_ identity: AOMIdentity, active: Bool = true) {
        self.identity = identity
        self.active = active
    }

    var body: some View {
        let onSelection = prominence == .increased
        Image(systemName: identity.outlineSymbol)
            .imageScale(.large)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(onSelection ? Color.white : (active ? identity.color : AOMColor.textTertiary))
            .frame(width: AOMIcon.sidebarGlyph, height: AOMIcon.sidebarGlyph)
            .accessibilityHidden(true)
    }
}
