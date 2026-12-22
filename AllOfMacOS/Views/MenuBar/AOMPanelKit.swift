import AOMCore
import AppKit
import SwiftUI

// What the menu bar panel's pages share: its sizes and fills, a quick command,
// a running session, the round command key and the press. (9.0: the 8.x panel
// these came from, 1,470 lines, was no longer opened by anything.)

/// One of the person's own quick commands.
struct AOMPanelQuickAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var fullTitle: String?
    var isEnabled = true
    let onRun: () -> Void
}

/// Something that runs now, with its way out: a recording, a muted mic,
/// Keep Awake, a timer.
struct AOMPanelSession: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let detail: String
    let tint: AOMTint
    let stopLabel: String
    let onStop: () -> Void
    /// A detail that counts, read once a second while the row is on screen.
    var live: ((Date) -> String)?
}

/// Pure: how the person's commands fill the panel, which the menu editor's
/// preview draws too.
enum AOMPanelCommands {
    static func columns(_ perRow: Int) -> Int { min(5, max(3, perRow)) }
    static func visible(count: Int, columns: Int) -> Int { min(max(0, count), columns) }

    /// A command the panel already shows as a session row isn't drawn twice.
    /// IDs, not titles, tell the real control from a similarly named one.
    static func hasDedicatedRow(_ id: String, sessionIDs: Set<String>, hasShelfRow: Bool) -> Bool {
        switch id {
        case "qa.dropShelf": return hasShelfRow
        case "qa.recordScreen": return sessionIDs.contains("rec")
        case "qa.muteMicrophone": return sessionIDs.contains("mic")
        case "focus.awake": return sessionIDs.contains("awake")
        default: return false
        }
    }
}

enum AOMMenuBarPanelStyle {
    /// A tile is one solid colour, lighter than the glass it sits on, so what
    /// is behind the panel never changes how a name reads (9.0-q; N013).
    static let groupFill = AOMColor.overlaySurface
    /// Fields, round keys and the page switch's track.
    static let controlFill = Color.primary.opacity(0.08)
    static let fieldHeight: CGFloat = 38
    static let tileRadius: CGFloat = AOMRadius.card
    static let tileGap: CGFloat = AOMSpace.x2
    static let tilePressScale: CGFloat = 0.96
    /// How long a closing panel waits before another floating panel or the
    /// launcher opens, and before a capture starts (it must not catch the
    /// panel while the system fades it out).
    static let panelDelay: TimeInterval = 0.08
    static let captureDelay: TimeInterval = 0.15
    /// A round key, a tile's smaller one, and the least height of a key with its name.
    static let keyDisc: CGFloat = 46
    static let tileDisc: CGFloat = 36
    static let commandHeight: CGFloat = 72
}

/// A round key with its name under it (Control Center's small modules). The
/// panel and both editors draw it; chosen in an editor, the disc is the accent.
struct AOMPanelCommandKey: View {
    let title: String
    let symbol: String
    var selected = false

    var body: some View {
        VStack(spacing: AOMSpace.x1) {
            Image(systemName: symbol)
                .font(AOMFont.section)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(selected ? Color.white : AOMColor.text)
                .frame(width: AOMMenuBarPanelStyle.keyDisc, height: AOMMenuBarPanelStyle.keyDisc)
                .background(selected ? AOMColor.accent : AOMMenuBarPanelStyle.groupFill, in: Circle())
                .accessibilityHidden(true)
            // Two lines, so no name is cut ("Window Switcher"); a longer one
            // loses its middle and is whole in the tip.
            Text(title)
                .aomText(AOMFont.caption.weight(.medium), selected ? AOMColor.accent : AOMCraftColor.ink)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, AOMSpace.x1)
        .frame(maxWidth: .infinity, minHeight: AOMMenuBarPanelStyle.commandHeight, alignment: .top)
        .contentShape(Rectangle())
    }
}

/// The panel's press: a tile or key darkens a little and dips.
struct AOMPanelPressStyle: ButtonStyle {
    static let pressScale: CGFloat = 0.92
    /// Big tiles dip less than round buttons.
    var scale: CGFloat = AOMPanelPressStyle.pressScale

    func makeBody(configuration: Configuration) -> some View {
        AOMPanelPressBody(configuration: configuration, scale: scale)
    }
}

private struct AOMPanelPressBody: View {
    let configuration: ButtonStyle.Configuration
    let scale: CGFloat
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.08 : (hovering && isEnabled ? 0.03 : 0))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : AOMMotion.pressSpring, value: configuration.isPressed)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: hovering)
            .onHover { inside in hovering = inside && isEnabled }
    }
}

extension View {
    /// A module of the panel: the solid fill in the tile's corner, with a line
    /// round it under Increase Contrast.
    func aomPanelTile(radius: CGFloat = AOMMenuBarPanelStyle.tileRadius) -> some View { modifier(AOMPanelTile(radius: radius)) }
}

private struct AOMPanelTile: ViewModifier {
    let radius: CGFloat
    @Environment(\.aomContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(AOMMenuBarPanelStyle.groupFill, in: shape)
            .overlay { if contrast == .increased { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1).allowsHitTesting(false) } }
    }
}
