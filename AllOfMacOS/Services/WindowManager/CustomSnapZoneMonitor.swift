import AOMCore
import AppKit
import Combine

/// Accessibility is top-left based, but NSEvent and NSScreen are bottom-left
/// based. Keep the pointer-to-centre offset from the first verified move; it
/// follows a continued drag without issuing an AX request on every event.
struct SnapDragCenter {
    private let offset: CGPoint

    init?(frame: CGRect, pointer: CGPoint, primaryTop: CGFloat) {
        guard !frame.isNull, !frame.isInfinite, frame.size.width > 0, frame.size.height > 0,
              frame.midX.isFinite, frame.midY.isFinite,
              primaryTop.isFinite, pointer.x.isFinite, pointer.y.isFinite else { return nil }
        offset = CGPoint(x: frame.midX - pointer.x, y: primaryTop - frame.midY - pointer.y)
    }

    func at(_ pointer: CGPoint) -> CGPoint {
        CGPoint(x: pointer.x + offset.x, y: pointer.y + offset.y)
    }
}

/// BTT-style regular window drag into a zone. Mouse events pass through.
/// AX movement proves this is a window drag (not ordinary text selection).
/// No monitor exists until a valid enabled snap zone has been saved.
final class CustomSnapZoneMonitor {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var zones: [CustomSnapZone] = []
    private var startWindow: WindowManager.Target?
    private var startFrame: CGRect?
    private let preview = SnapDragOverlay()
    private var windowMoved = false
    private var lastFrameProbe: TimeInterval = 0
    private var dragCenter: SnapDragCenter?
    private var overlayScreen: NSScreen?
    private var overlayZoneScreen: NSScreen?
    private var overlayZoneID: UUID?
    /// Where the button went down. The window under it is only looked up
    /// once the mouse is actually dragged: an Accessibility hit-test per
    /// click is a synchronous IPC round trip (and, for AOM's own SwiftUI
    /// windows, a full accessibility-tree rebuild on the main thread).
    private var downPoint: CGPoint?
    private var probedStart = false

    var isMonitoring: Bool { globalMonitor != nil && !zones.isEmpty }
    private var requiresOption = false
    private var showsPreview = true
    func registerZones(_ newZones: [CustomSnapZone], requiresOption: Bool = false, showsPreview: Bool = true) {
        self.requiresOption = requiresOption; self.showsPreview = showsPreview
        unregister()
        zones = newZones.filter { $0.isEnabled && $0.isValid }
        guard !zones.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown, .flagsChanged]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            // AOM's floating panels (clipboard shelf, Quick Access, HUDs) are
            // never snap targets; their clicks and drags stay untouched.
            if let window = event.window, window.styleMask.contains(.nonactivatingPanel) || !window.styleMask.contains(.titled) {
                return event
            }
            self?.handle(event)
            return event
        }
        GestureLog.shared.logFromAnyThread(
            globalMonitor != nil ? "Window snapping listening (\(zones.count) layouts, normal drag)" :
                                  "Window snapping: global mouse monitoring unavailable", level: globalMonitor != nil ? .detect : .error)
    }
    private func clear() {
        downPoint = nil; probedStart = false
        startWindow = nil; startFrame = nil
        windowMoved = false; lastFrameProbe = 0; dragCenter = nil; overlayZoneScreen = nil
        overlayScreen = nil; overlayZoneID = nil
        preview.hide()
    }
    /// The zone under the drag, judged from the cursor first and the window's
    /// own centre second.
    ///
    /// The cursor alone cannot reach a zone in the middle of the screen. A
    /// window is dragged by its title bar, which sits at the window's top, so
    /// placing a window at the screen centre leaves the cursor well above the
    /// centre — to bring the cursor into a centre hot zone the window would
    /// have to hang mostly off the bottom of the display. Every other starter
    /// layout sits on an edge, which the cursor reaches naturally; Centre was
    /// the only one that could not be selected at all.
    ///
    /// So the cursor is tried first, keeping the edge zones behaving exactly as
    /// before, and the window centre is used only when the cursor lands on
    /// nothing. A cursor that is on a zone always wins, which is what stops the
    /// centre fallback from stealing a drag that is clearly aimed at an edge.
    private func hitZone(at point: CGPoint, center: SnapDragCenter?) -> (CustomSnapZone, NSScreen)? {
        if let direct = zone(at: point) { return direct }
        guard let center else { return nil }
        return zone(at: center.at(point))
    }

    private func zone(at point: CGPoint) -> (CustomSnapZone, NSScreen)? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              screen.visibleFrame.width > 0, screen.visibleFrame.height > 0 else { return nil }
        guard let normalized = WindowGeometry.screenEdgeDropPoint(point, screen: screen.frame, visible: screen.visibleFrame) else { return nil }
        guard let zone = CustomSnapZone.matching(zones, x: normalized.x, y: normalized.y) else { return nil }
        return (zone, screen)
    }
    private func handle(_ event: NSEvent) {
        // Ctrl+Option drag is reserved for AOM drawing gestures.
        if event.modifierFlags.contains(.control) && event.modifierFlags.contains(.option) {
            clear(); return
        }
        if event.type == .keyDown {
            if event.keyCode == 53 { clear() }; return
        }
        if event.type == .flagsChanged {
            if requiresOption && !event.modifierFlags.contains(.option) { preview.hide(); overlayScreen = nil; overlayZoneID = nil }
            return
        }
        switch event.type {
        case .leftMouseDown:
            clear()
            downPoint = NSEvent.mouseLocation
        case .leftMouseDragged:
            if !probedStart, let point = downPoint {
                probedStart = true
                // Hit test the clicked window, not the previous focused window.
                let target = WindowManager.shared.captureTarget(atMousePoint: point)
                startWindow = target
                startFrame = target.flatMap { WindowManager.shared.frame(of: $0, within: 0.1) }
            }
            guard let initial = startFrame, let target = startWindow else { return }
            // AX queries are throttled; the overlay is only updated when its
            // active zone or display changes, not on every drag event.
            if !windowMoved, ProcessInfo.processInfo.systemUptime - lastFrameProbe > 0.075 {
                lastFrameProbe = ProcessInfo.processInfo.systemUptime
                let probed = WindowManager.shared.frame(of: target, within: 0.05)
                // An app that doesn't answer is left alone for half a second.
                if probed == nil { lastFrameProbe += 0.5 }
                if let current = probed {
                    windowMoved = WindowGeometry.windowActuallyMoved(from: initial, to: current)
                    if windowMoved, let top = NSScreen.screens.first?.frame.maxY {
                        dragCenter = SnapDragCenter(frame: current, pointer: NSEvent.mouseLocation, primaryTop: top)
                    }
                }
            }
            guard windowMoved else { return }
            guard showsPreview, !requiresOption || event.modifierFlags.contains(.option) else {
                preview.hide(); overlayScreen = nil; overlayZoneID = nil; return
            }
            let pointer = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) else {
                preview.hide(); overlayScreen = nil; overlayZoneID = nil; return
            }
            let hit = hitZone(at: pointer, center: dragCenter)
            let zoneScreen = hit?.1 ?? screen
            if overlayScreen !== screen || overlayZoneScreen !== zoneScreen || overlayZoneID != hit?.0.id {
                overlayScreen = screen
                overlayZoneScreen = zoneScreen
                overlayZoneID = hit?.0.id
                preview.show(zones: zones, pointerScreen: screen, zoneScreen: zoneScreen,
                             active: hit?.0, windowFrame: initial)
            }
        case .leftMouseUp:
            // The final cursor position, not the last throttled drag event,
            // determines the target; the configured Option requirement is checked below.
            guard let initial = startFrame, let target = startWindow,
                  let current = WindowManager.shared.frame(of: target, within: 0.1) else { clear(); return }
            let didMove = WindowGeometry.windowActuallyMoved(from: initial, to: current)
            let permitted = !requiresOption || event.modifierFlags.contains(.option)
            let pointer = NSEvent.mouseLocation
            // Re-read the real frame for the drop: a window may have been
            // constrained by its app or the display boundary during the drag.
            let center = NSScreen.screens.first.flatMap {
                SnapDragCenter(frame: current, pointer: pointer, primaryTop: $0.frame.maxY)
            }
            let matched = didMove && permitted ? hitZone(at: pointer, center: center)?.0 : nil
            clear()
            guard let matched else { return }
            WindowManager.shared.execute(.customSnapWindow, target: target,
                parameters: matched.actionParameters, referenceFrame: initial) { success in
                GestureLog.shared.logFromAnyThread(
                    success ? "Snapped window: \(matched.name)" : "Snap failed: \(matched.name)",
                    level: success ? .action : .error)
            }
        default: break
        }
    }
    func unregister() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil; localMonitor = nil
        clear()
    }
    deinit { unregister() }
}
