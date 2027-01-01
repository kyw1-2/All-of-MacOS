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

/// Pure: how the person's commands fill the Tools page, which the menu
/// editor's preview draws too.
enum AOMPanelCommands {
    /// "Actions per row" in Edit Panel.
    static func columns(_ perRow: Int) -> Int { min(5, max(3, perRow)) }

    /// Every command in the person's order, less those a tile on the page
    /// already is and those that run now with a row of their own.
    static func shown(_ ids: [String], tiles: AOMTileLayout, sessionIDs: Set<String>) -> [String] {
        ids.filter { !tiles.covers(command: $0) && !hasSessionRow($0, sessionIDs: sessionIDs) }
    }

    /// IDs, not titles, tell the real control from a similarly named one.
    static func hasSessionRow(_ id: String, sessionIDs: Set<String>) -> Bool {
        switch id {
        case "qa.recordScreen": sessionIDs.contains("rec")
        case "qa.muteMicrophone": sessionIDs.contains("mic")
        case "focus.awake": sessionIDs.contains("awake")
        default: false
        }
    }
}

/// The panel's page bar, its page and its footer. A page taller than the
/// screen leaves room for scrolls between the other two (7.25.1's promise,
/// lost with 9.0's new panel: a long page was cut at its foot).
struct AOMPanelColumn: Layout {
    var limit: CGFloat = .infinity
    var spacing: CGFloat = AOMSpace.x3

    /// What the page gets of its own height.
    static func pageHeight(_ ideal: CGFloat, others: CGFloat, limit: CGFloat) -> CGFloat {
        min(ideal, max(0, limit - others))
    }

    /// 9.18: the height to fill: its own, or the window's while that is another
    /// one. A window on its way to a taller page gives the page what it has, so
    /// that the page bar and the foot stand where they belong all the while:
    /// the whole panel stuck out over the window's edges until it had grown.
    /// `least` is what the bar and the foot take. Pure.
    static func height(_ own: CGFloat, offered: CGFloat?, least: CGFloat, limit: CGFloat) -> CGFloat {
        guard let offered, offered.isFinite else { return own }
        return max(least, min(offered, limit))
    }

    private func measure(_ subviews: Subviews, width: CGFloat?) -> [CGFloat] {
        var heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        guard heights.count == 3 else { return heights }
        heights[1] = Self.pageHeight(heights[1], others: heights[0] + heights[2] + spacing * 2, limit: limit)
        return heights
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = measure(subviews, width: proposal.width)
        let own = heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
        let least = heights.count == 3 ? own - heights[1] : own
        return CGSize(width: proposal.width ?? 0, height: Self.height(own, offered: proposal.height, least: least, limit: limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY, heights = measure(subviews, width: bounds.width)
        if heights.count == 3 { heights[1] = max(0, bounds.height - heights[0] - heights[2] - spacing * 2) }
        for (view, height) in zip(subviews, heights) {
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height + spacing
        }
    }
}

/// The panel's page, which scrolls where it is taller than the screen leaves
/// room for. 9.18 (the person's report): a press that unfolded a list made it
/// taller than the window for the moment the window takes to grow. With a mouse
/// attached macOS then drew its wide scroll bar beside the page, the page
/// became narrower, its lines broke anew, and the taller page kept the bar. So
/// the page has one width whatever stands beside it, no bar comes while the
/// window grows, and the one of a page that has to scroll lies over it.
struct AOMPanelScroll<Content: View>: View {
    /// The tiles' width.
    var width: CGFloat = AOMSize.menuPanelWidth - AOMSpace.x3 * 2
    @ViewBuilder var content: Content

    /// Held without drawing the page again with each step of the window.
    private final class Room {
        var page: CGFloat = 0
        var seen: CGFloat = 0
        var isShort: Bool { page > seen + 1 }
    }
    @State private var room = Room()
    @State private var isShort = false
    @State private var scrolls = false

    var body: some View {
        ScrollView {
            content
                .frame(width: width, alignment: .topLeading)
                // 9.15: room inside the clip for what stands over a tile's
                // corner; taken back outside, so nothing moves.
                .padding(AOMSpace.x2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { room.page = $0; look() }
                .background(NativeScrollChrome(.overlay))
        }
        .scrollIndicators(scrolls ? .automatic : .never)
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { room.seen = $0; look() }
        .padding(-AOMSpace.x2)
        // Still short once the window has had its time to grow: the screen ends here.
        .task(id: isShort) {
            guard isShort else { scrolls = false; return }
            do { try await Task.sleep(for: .seconds(AOMStatusPanelController.resizeSeconds * 2)) } catch { return }
            scrolls = true
        }
    }

    private func look() {
        if isShort != room.isShort { isShort = room.isShort }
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
    static let tileDisc: CGFloat = 36
    static let commandHeight: CGFloat = 72
}

/// A round key with its name under it (Control Center's small modules). The
/// panel and both editors draw it; chosen in an editor, the disc is the accent.
struct AOMPanelCommandKey: View {
    let title: String
    let symbol: String
    var selected = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: AOMSpace.x1) {
            Image(systemName: symbol)
                .font(AOMFont.section)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(selected ? Color.white : AOMColor.text)
                .frame(width: AOMMenuBarPanelStyle.tileDisc, height: AOMMenuBarPanelStyle.tileDisc)
                .background(selected ? AOMColor.accent : AOMColor.controlFill(scheme), in: Circle())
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
        // From the top, so a two-line name doesn't lift its icon above the row.
        .frame(maxWidth: .infinity, minHeight: AOMMenuBarPanelStyle.commandHeight, maxHeight: .infinity, alignment: .top)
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
    @Environment(\.aomReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.08 : (hovering && isEnabled ? 0.03 : 0))
            .opacity(isEnabled ? 1 : AOMDim.off)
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
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(AOMMenuBarPanelStyle.groupFill, in: shape)
            .overlay {
                // White modules can disappear into a bright desktop behind the panel.
                if contrast == .increased {
                    shape.strokeBorder(AOMColor.strongLine, lineWidth: 1).allowsHitTesting(false)
                } else if scheme == .light {
                    shape.strokeBorder(AOMColor.hairline.opacity(0.55), lineWidth: 1).allowsHitTesting(false)
                }
            }
    }
}
