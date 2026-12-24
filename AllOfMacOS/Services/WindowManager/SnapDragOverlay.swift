import AOMCore
import AppKit
import Combine

/// Drawn only while a window is actually being dragged. Two reusable, click-through
/// nonactivating panels communicate the drop zones and resulting window frame.
/// 9.3.1: they go half a minute after the last drag. Each is drawn as large as
/// its display, about 20 MB on a Retina one, and stayed for as long as AOM ran.
final class SnapDragOverlay {
    private final class LayerView: NSView {
        var zones: [CustomSnapZone] = []
        var activeID: UUID?
        /// 9.4: the second of two zones taken together.
        var otherID: UUID?
        var target: (CGRect, String)?
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            for zone in zones {
                let rect = CGRect(x: bounds.width * zone.hotX,
                                  y: bounds.height * (1 - zone.hotY - zone.hotHeight),
                                  width: bounds.width * zone.hotWidth,
                                  height: bounds.height * zone.hotHeight)
                let active = zone.id == activeID || zone.id == otherID
                let path = NSBezierPath(roundedRect: rect, xRadius: AOMRadius.well, yRadius: AOMRadius.well)
                NSColor.controlAccentColor.withAlphaComponent(active ? 0.30 : 0.17).setFill()
                path.fill()
                NSColor.controlAccentColor.withAlphaComponent(active ? 0.95 : 0.70).setStroke()
                path.lineWidth = active ? 3 : 2
                path.stroke()
                let text = NSString(string: zone.name)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.labelColor
                ]
                let size = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: rect.midX - size.width / 2,
                                      y: rect.midY - size.height / 2), withAttributes: attrs)
            }
            if let (frame, name) = target {
                let path = NSBezierPath(roundedRect: frame, xRadius: AOMRadius.well, yRadius: AOMRadius.well)
                NSColor.systemGreen.withAlphaComponent(0.19).setFill(); path.fill()
                NSColor.systemGreen.withAlphaComponent(0.88).setStroke()
                path.lineWidth = 3; path.stroke()
                let text = NSString(string: "⇥  \(name) · Window destination")
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 13, weight: .bold),
                    .foregroundColor: NSColor.labelColor
                ]
                let size = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: frame.midX - size.width / 2,
                                      y: frame.midY - size.height / 2), withAttributes: attrs)
            }
        }
    }
    private typealias Layer = (panel: NSPanel, view: LayerView)
    private var drop: Layer?
    private var target: Layer?
    private var letGo: DispatchWorkItem?
    static let keptAfterADrag: TimeInterval = 30

    private func layer() -> Layer {
        let view = LayerView()
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.contentView = view
        return (window, view)
    }
    func show(zones: [CustomSnapZone], pointerScreen: NSScreen, zoneScreen: NSScreen,
              active: CustomSnapZone?, other: UUID? = nil, windowFrame: CGRect?) {
        letGo?.cancel()
        letGo = nil
        let (dropPanel, dropView) = drop ?? layer()
        drop = (dropPanel, dropView)
        // A title bar can straddle the seam: show the matched hot zone
        // on its own screen, but keep an explicit "pointer" destination.
        let source = zoneScreen.visibleFrame
        dropPanel.setFrame(source, display: true)
        dropView.frame = CGRect(origin: .zero, size: source.size)
        dropView.zones = zones
        dropView.activeID = active?.id
        dropView.otherID = other
        dropView.target = nil
        if let active {
            let screens = NSScreen.screens
            guard screens.contains(zoneScreen), screens.contains(pointerScreen) else {
                hide()
                return
            }
            let frames = WindowManager.shared.screens(from: screens).map(\.frame)
            let current = windowFrame.flatMap { WindowGeometry.screenIndex(for: $0, screens: frames) } ?? 0
            let next: Int
            switch active.targetDisplay {
            case "pointer": next = screens.firstIndex(of: pointerScreen) ?? current
            case "primary": next = 0
            case "next": next = (current + (screens.count > 1 ? 1 : 0)) % screens.count
            default: next = current
            }
            if screens.indices.contains(next) {
                let dest = screens[next].visibleFrame
                let rectangle = CGRect(x: dest.width * active.targetX,
                                       y: dest.height * (1 - active.targetY - active.targetHeight),
                                       width: dest.width * active.targetWidth,
                                       height: dest.height * active.targetHeight)
                if screens[next] == zoneScreen {
                    dropView.target = (rectangle, active.name)
                    target?.panel.orderOut(nil)
                } else {
                    let (targetPanel, targetView) = target ?? layer()
                    target = (targetPanel, targetView)
                    targetPanel.setFrame(dest, display: true)
                    targetView.frame = CGRect(origin: .zero, size: dest.size)
                    targetView.zones = []
                    targetView.target = (rectangle, active.name)
                    targetView.needsDisplay = true
                    targetPanel.orderFrontRegardless()
                }
            }
        } else { target?.panel.orderOut(nil) }
        dropView.needsDisplay = true
        dropPanel.orderFrontRegardless()
    }
    func hide() {
        guard drop != nil || target != nil, letGo == nil else { return }
        drop?.panel.orderOut(nil)
        target?.panel.orderOut(nil)
        let work = DispatchWorkItem { [weak self] in
            self?.drop = nil
            self?.target = nil
            self?.letGo = nil
        }
        letGo = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.keptAfterADrag, execute: work)
    }
}
