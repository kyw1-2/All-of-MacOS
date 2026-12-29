import AOMCore
import AppKit
import SwiftUI

// What a tool, a setting, an action or a state looks like: one component,
// `AOMIconTile`, a white symbol on a coloured rounded square, as in System
// Settings. 9.0 replaced three marks that drew the same things in grey (a
// tinted plate, a bare glyph and a sidebar glyph). Interaction keeps the
// accent, so controls behave the same on every page; status keeps its
// semantic colours, always with words.

/// What a destination looks like: a filled symbol and its tile's colour.
struct AOMIdentity: Equatable {
    let symbol: String
    let color: Color
    /// The icon tile's colour; nil takes `color`.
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
        // Without its fill the clipboard behind the page is still filled.
        if outline == "doc.on.clipboard" { return "clipboard" }
        guard outline != symbol, NSImage(systemSymbolName: outline, accessibilityDescription: nil) != nil else { return symbol }
        return outline
    }

    /// The fill of the squircle: one flat colour.
    var fill: Color { tint?.tile ?? color }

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
    /// Today: the day ahead, 3:1 as a bare symbol on the sidebar.
    static let sunrise = Color.aomInk(0xB8650A, 0xF2A541, 0x8F4E05, 0xF8C681)
    /// Menu Bar: a muted lavender, system chrome rather than a tool's colour.
    static let lavender = Color.aomInk(0x8E79AF, 0xB3A2CF, 0x725F8F, 0xCBBEE1)
}

extension AOMMainTab {
    /// The destination's fixed identity (symbol + hue).
    var identity: AOMIdentity { Self.identities[self] ?? .neutral("square.grid.2x2") }

    private static let identities = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.look) })

    private var look: AOMIdentity {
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


// MARK: - Colours for what an automation does and hears

extension ActionCategory {
    /// 9.0: an action takes the colour of what it touches, as in Shortcuts, so
    /// a list of steps can be read by colour as well as by name.
    var tint: AOMTint {
        switch self {
        case .workflow, .controlFlow: .graphite
        case .windowManagement: .blue
        case .keyboardActions: .steel
        case .applicationControl: .indigo
        case .systemActions: .ink
        case .scriptExecution: .green
        case .mediaControls: .fuchsia
        case .mouseActions: .teal
        case .screenCapture: .purple
        case .clipboard: .orange
        case .spacesMissionControl: .sky
        case .utilityActions: .amber
        }
    }
}

extension TriggerCategory {
    var tint: AOMTint {
        switch self {
        case .all: .graphite
        case .trackpad: .blue
        case .keyboard: .steel
        case .normalMouse: .teal
        case .drawings: .purple
        case .otherTriggers: .amber
        }
    }
}

extension TextActionID {
    /// By what it does with the words: edit, look up, compute, say, keep.
    var tint: AOMTint {
        switch self {
        case .copy, .cut, .paste, .copyWithSource: .blue
        case .search, .openLink, .newEmail: .sky
        case .githubSearch, .askChatGPT: .ink
        case .lookUp, .translate: .teal
        case .calculate, .count: .amber
        case .speak: .fuchsia
        case .pinToClipboard: .orange
        case .changeCase, .markdown: .indigo
        case .formatJSON, .urlCoding, .base64: .purple
        }
    }
}

extension AOMTone {
    /// The tile of a notice or a HUD in this tone.
    var tint: AOMTint {
        switch self {
        case .success: .green
        case .warning: .orange
        case .danger, .recording: .red
        case .info: .blue
        case .neutral: .graphite
        }
    }
}

// MARK: - The tile

/// A tool's icon as System Settings draws a pane's: a white symbol on a
/// rounded square in the tool's colours, with one hairline round it. No glow,
/// no light edge, no shadow (9.0-o; N012, N021, N025): four sizes of glowing
/// tiles on every page were the look the owner called generated. For the
/// sidebar, Settings, a launcher result and the front of a list; a page's
/// header has its symbol plain. Grey when the tool is off. Decorative: the row
/// beside it says the name.
struct AOMIconTile: View {
    let identity: AOMIdentity
    var size: CGFloat = AOMIcon.sidebarTile
    var active = true
    @Environment(\.aomContrast) private var contrast

    init(identity: AOMIdentity, size: CGFloat = AOMIcon.sidebarTile, active: Bool = true) {
        self.identity = identity
        self.size = size
        self.active = active
    }

    init(_ symbol: String, tint: AOMTint, size: CGFloat = AOMIcon.sidebarTile, active: Bool = true) {
        self.init(identity: AOMIdentity(symbol: symbol, color: tint.bottomColor, tint: tint), size: size, active: active)
    }

    /// The corner of a rounded-square icon of `size`, as macOS rounds an app's.
    static func radius(_ size: CGFloat) -> CGFloat { size * 0.24 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius(size), style: .continuous)
        Image(systemName: identity.symbol)
            .font(.system(size: (size * 0.5).rounded(), weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            // Off is grey, and the white symbol keeps 3:1 on it: seen through at
            // 70 % the same grey left it 2.6:1 (9.2).
            .background(active ? identity.fill : AOMTint.graphite.tile, in: shape)
            .overlay {
                shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : Color.black.opacity(0.12),
                                   lineWidth: contrast == .increased ? 1 : 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// 9.12: a tool's or a category's symbol with nothing round it, in the frame a
/// tile would take, so names stay in line. The sidebar draws it in the tool's
/// ink, as Finder does; a list inside a page in the words' ink. White symbols on
/// coloured squares stood in the sidebar and again in the list beside it.
struct AOMToolGlyph: View {
    let symbol: String
    var ink: Color = AOMColor.text
    var size: CGFloat = AOMIcon.sidebarTile
    var active = true

    init(_ symbol: String, ink: Color = AOMColor.text, size: CGFloat = AOMIcon.sidebarTile, active: Bool = true) {
        self.symbol = AOMIdentity.outline(symbol)
        self.ink = ink
        self.size = size
        self.active = active
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: (size * 0.68).rounded(), weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(active ? ink : AOMColor.textSecondary)
            .frame(width: size, height: size)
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

/// A title's symbol: plain and grey, as large as the words it stands beside.
/// For a page's header, a sheet's title, an empty page and a HUD (9.0-o); the
/// coloured tile is for telling tools apart in a list.
struct AOMTitleMark: View {
    let symbol: String
    var font: Font
    var color: Color

    init(_ symbol: String, font: Font = .title2.weight(.medium), color: Color = AOMColor.textGuide) {
        self.symbol = symbol
        self.font = font
        self.color = color
    }

    var body: some View {
        Image(systemName: symbol)
            .font(font)
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(color)
            .accessibilityHidden(true)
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
