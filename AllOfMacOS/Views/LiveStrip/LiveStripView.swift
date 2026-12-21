import AOMCore
import AppKit
import SwiftUI

/// The band's drawing: black, as the notch is, so on a Mac with one it reads
/// as the notch growing; a dark pill elsewhere. Each line is a symbol, a
/// name and its state in words; a ring shows how far a round or runbook is.
struct LiveStripView: View {
    @ObservedObject var controller: LiveStripController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let geometry = controller.geometry
        let notched = geometry.notchHeight > 0
        VStack(spacing: 0) {
            if notched {
                // Behind the notch: nothing to read there.
                Color.clear.frame(width: geometry.notchWidth, height: geometry.notchHeight)
            }
            content
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(width: geometry.frame.width, height: geometry.frame.height, alignment: .top)
        .background(alignment: .top) { LiveStripShape(notchWidth: geometry.notchWidth, notchHeight: geometry.notchHeight,
                                                      radius: notched ? AOMRadius.object : geometry.frame.height / 2,
                                                      pill: !notched)
            .fill(Color.black)
        }
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controller.expanded)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live Strip")
    }

    @ViewBuilder private var content: some View {
        if controller.expanded {
            let shown = LiveStripModel.expanded(controller.items)
            VStack(spacing: 0) {
                ForEach(shown.lines) { item in
                    LiveStripRow(item: item, open: { controller.activate(item) },
                                 dismiss: item.id.hasPrefix("agent.") ? { controller.dismissAgent(item) } : nil)
                }
                if shown.more > 0 {
                    Text("\(shown.more) more")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .frame(height: LiveStripController.rowHeight * 0.7)
                }
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.bottom, AOMSpace.x2)
        } else if let item = LiveStripModel.collapsed(controller.items) {
            LiveStripRow(item: item, compact: true, open: { controller.activate(item) }, dismiss: nil)
                .padding(.horizontal, AOMSpace.x2)
        }
    }
}

/// One line: glyph (or ring), name, state; the whole line is its button.
struct LiveStripRow: View {
    let item: LiveStripItem
    var compact = false
    let open: () -> Void
    let dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Button(action: open) {
                HStack(spacing: AOMSpace.x2) {
                    ZStack {
                        if let progress = item.progress {
                            FocusRing(progress: progress, lineWidth: 2.5, isBreak: item.kind == .focusBreak)
                        }
                        Image(systemName: item.symbol)
                            .font(item.progress == nil ? AOMFont.body : AOMFont.badge)
                            .foregroundStyle(tint)
                    }
                    .frame(width: AOMSpace.x5, height: AOMSpace.x5)
                    Text(item.title)
                        .font(AOMFont.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.detail)
                        .font(AOMFont.callout.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                        .layoutPriority(compact ? 1 : 0)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(LiveStripButtonStyle())
            .help(item.actionTitle)
            .accessibilityLabel(item.spoken)
            .accessibilityHint(item.actionTitle)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(AOMFont.badge)
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: AOMSpace.x5, height: AOMSpace.x5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LiveStripButtonStyle())
                .help("Dismiss")
                .accessibilityLabel("Dismiss \(item.title)")
            }
        }
        .frame(height: LiveStripController.rowHeight)
    }

    /// Status by word first; the glyph's colour only repeats it.
    private var tint: Color {
        switch item.kind {
        case .agentWaiting, .recording: AOMColor.warning
        case .agentDone: AOMColor.success
        case .focusBreak: AOMColor.success
        default: .white
        }
    }
}

/// A soft fill on hover and press, the 97 % dip (DESIGN.md, Interaction answers).
private struct LiveStripButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LiveStripButtonBody(configuration: configuration)
    }
}

private struct LiveStripButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .padding(.horizontal, AOMSpace.x1)
            .background(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                .fill(Color.white.opacity(configuration.isPressed ? 0.16 : hovering ? 0.08 : 0)))
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

/// The notch's own width at the top, the band's width below it, rounded at
/// the bottom; a capsule on a display without a notch.
struct LiveStripShape: Shape {
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var radius: CGFloat
    var pill: Bool

    func path(in rect: CGRect) -> Path {
        if pill { return Path(roundedRect: rect, cornerRadius: min(radius, rect.height / 2), style: .continuous) }
        var path = Path()
        let top = CGRect(x: rect.midX - notchWidth / 2, y: rect.minY, width: notchWidth, height: notchHeight + radius)
        path.addRect(top)
        let body = CGRect(x: rect.minX, y: rect.minY + notchHeight, width: rect.width, height: rect.height - notchHeight)
        path.addPath(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 0, bottomLeading: radius,
                                                               bottomTrailing: radius, topTrailing: 0),
                                            style: .continuous).path(in: body))
        return path
    }
}

/// Takes the first click (the band is never the key window) and opens the
/// band while the pointer is on its part below the menu bar.
final class LiveStripHostingView: NSHostingView<LiveStripView> {
    weak var controller: LiveStripController?
    private var area: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let notch = controller?.geometry.notchHeight ?? 0
        var rect = bounds
        rect.size.height = max(0, rect.height - notch)
        if isFlipped { rect.origin.y = notch }
        let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        self.area = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        MainActor.assumeIsolated { controller?.setExpanded(true) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        MainActor.assumeIsolated { controller?.setExpanded(false) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateTrackingAreas()
    }
}
