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

/// 9.2 (re-review 09-6): whether a drag takes the window it began on along,
/// told by where the window server has that window. Text being selected or a
/// file being carried shows after a moment.
struct SnapDragWatch {
    enum Verdict { case wait, moved, somethingElse }
    static let patience: TimeInterval = 0.3
    static let reach: CGFloat = 24

    /// The window before it moved, and the press, both top-left based.
    let window: CGRect
    let press: CGPoint
    let began: TimeInterval

    func verdict(_ now: CGRect?, pointer: CGPoint, at time: TimeInterval) -> Verdict {
        guard let now else { return .somethingElse }
        if Self.cameAlong(from: window, to: now) { return .moved }
        // Held by its top it may push against the menu bar for a while first.
        if SwishSnap.inPreFilterBand(pointerY: press.y, windowTop: window.minY, anywhere: false) { return .wait }
        return time - began > Self.patience && hypot(pointer.x - press.x, pointer.y - press.y) > Self.reach ? .somethingElse : .wait
    }

    /// Pure: the window moved, or moved and got another size on the way. 9.3.1:
    /// a snapped window has its old size back as soon as it is dragged (Drag to
    /// unsnap here, macOS's own tiling too). That looked like a pulled edge, and
    /// a window snapped once could not be dragged to a zone. A pulled edge keeps
    /// the one opposite, or the middle with ⌥ held.
    static func cameAlong(from before: CGRect, to after: CGRect) -> Bool {
        if WindowGeometry.windowActuallyMoved(from: before, to: after) { return true }
        guard resized(from: before, to: after) else { return false }
        func stays(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 4 }
        let across = stays(before.minX, after.minX) || stays(before.maxX, after.maxX) || stays(before.midX, after.midX)
        let down = stays(before.minY, after.minY) || stays(before.maxY, after.maxY) || stays(before.midY, after.midY)
        return !(across && down)
    }

    static func resized(from before: CGRect, to after: CGRect) -> Bool {
        abs(before.width - after.width) > 4 || abs(before.height - after.height) > 4
    }
}

/// BTT-style regular window drag into a zone. Mouse events pass through.
/// The window's own movement proves this is a window drag (not ordinary text
/// selection). No monitor exists until a valid enabled snap zone has been saved.
///
/// 9.2 (re-review 09-6): only presses of the button are heard. A press hears
/// the drag that follows, a window that moves hears the keys, and its app is
/// asked about it for the first time then. Every key and every drag on the Mac
/// used to come here, and each drag asked its app 13 times a second.
final class CustomSnapZoneMonitor {
    private struct Watched {
        let id: CGWindowID
        let pid: pid_t
        let watch: SnapDragWatch
        var nextLook: TimeInterval
    }
    private struct Dragged {
        let target: WindowManager.Target
        let start: CGRect
        let center: SnapDragCenter?
    }
    private enum Phase {
        case idle
        case pressed(CGPoint)
        case watching(Watched)
        case dragging(Dragged)
    }

    private var phase = Phase.idle
    private var interruption: AnyCancellable?
    private var pressMonitors: [Any] = []
    private var dragMonitors: [Any] = []
    private var zones: [CustomSnapZone] = []
    private let preview = SnapDragOverlay()
    private var overlayScreen: NSScreen?
    private var overlayZoneScreen: NSScreen?
    private var overlayZoneID: UUID?
    /// The other zone of two taken together (9.4).
    private var overlayOtherID: UUID?

    private(set) var isMonitoring = false
    private var requiresOption = false
    private var showsPreview = true

    func registerZones(_ newZones: [CustomSnapZone], requiresOption: Bool = false, showsPreview: Bool = true) {
        self.requiresOption = requiresOption; self.showsPreview = showsPreview
        unregister()
        zones = newZones.filter { $0.isEnabled && $0.isValid }
        guard !zones.isEmpty, AXIsProcessTrusted() else { return }
        interruption = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification),
                   NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityLost))
            .sink { [weak self] note in
                if note.name == PermissionWatchdog.accessibilityLost { self?.unregister() }
                else { self?.clear() }
            }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.press(event)
        }
        let here = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            // AOM's floating panels (clipboard shelf, Quick Access, HUDs) are
            // never snap targets; their clicks and drags stay untouched.
            if let window = event.window, window.styleMask.contains(.nonactivatingPanel) || !window.styleMask.contains(.titled) {
                return event
            }
            self?.press(event)
            return event
        }
        pressMonitors = [elsewhere, here].compactMap { $0 }
        isMonitoring = elsewhere != nil
        GestureLog.shared.logFromAnyThread(
            isMonitoring ? "Window snapping listening (\(zones.count) layouts, normal drag)" :
                           "Window snapping: global mouse monitoring unavailable", level: isMonitoring ? .detect : .error)
    }

    private func follow(_ mask: NSEvent.EventTypeMask) {
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in self?.handle(event) }
        let here = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in self?.handle(event); return event }
        dragMonitors += [elsewhere, here].compactMap { $0 }
    }

    private func clear() {
        phase = .idle
        dragMonitors.forEach(NSEvent.removeMonitor)
        dragMonitors.removeAll()
        hidePreview()
    }

    /// Nothing more to follow until the next press. Called from the monitors
    /// that go away with it, so they go once it returned.
    private func rest() {
        phase = .idle
        hidePreview()
        DispatchQueue.main.async { [weak self] in
            guard let self, case .idle = self.phase else { return }
            self.clear()
        }
    }

    private func hidePreview() {
        overlayScreen = nil; overlayZoneScreen = nil; overlayZoneID = nil; overlayOtherID = nil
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
    ///
    /// 9.4: on the line between two drop areas that meet, both zones are taken.
    private func hitZone(at point: CGPoint, center: SnapDragCenter?) -> Hit? {
        if let direct = zone(at: point) { return direct }
        guard let center else { return nil }
        return zone(at: center.at(point))
    }

    private struct Hit {
        let zone: CustomSnapZone
        let screen: NSScreen
        var other: UUID?
    }

    private func zone(at point: CGPoint) -> Hit? {
        let screens = NSScreen.screens
        guard let place = Self.place(of: point, in: screens.map(\.frame)) else { return nil }
        let screen = screens[place.screen]
        guard screen.visibleFrame.width > 0, screen.visibleFrame.height > 0 else { return nil }
        guard let normalized = WindowGeometry.screenEdgeDropPoint(place.point, screen: screen.frame, visible: screen.visibleFrame) else { return nil }
        let reach = CGSize(width: CustomSnapZone.borderReach / screen.visibleFrame.width, height: CustomSnapZone.borderReach / screen.visibleFrame.height)
        if let both = CustomSnapZone.between(zones, x: normalized.x, y: normalized.y, reach: reach) {
            return Hit(zone: both.zone, screen: screen, other: both.other)
        }
        guard let zone = CustomSnapZone.matching(zones, x: normalized.x, y: normalized.y) else { return nil }
        return Hit(zone: zone, screen: screen)
    }

    /// Pure: the display `point` is on, and the point inside that display.
    /// 9.3.1: a pointer pushed against the top of a display is at the frame's
    /// `maxY`, which `contains` leaves out. A window thrown to the top edge met
    /// no zone, or one at the foot of the display above.
    static func place(of point: CGPoint, in frames: [CGRect]) -> (screen: Int, point: CGPoint)? {
        guard let index = frames.firstIndex(where: { NSMouseInRect(point, $0, false) })
                ?? frames.firstIndex(where: { $0.contains(point) }) else { return nil }
        return (index, CGPoint(x: point.x, y: min(point.y, frames[index].maxY.nextDown)))
    }

    /// Ctrl+Option drag is reserved for AOM drawing gestures.
    private static func isDrawing(_ event: NSEvent) -> Bool { event.modifierFlags.contains([.control, .option]) }

    private static func topLeft(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: AOMScreenCoords.primaryHeight - point.y) }

    /// The window server's word, without asking the app.
    private static func describe(_ id: CGWindowID) -> (pid: pid_t, frame: CGRect)? {
        guard let info = WindowInfoQuery.descriptions(for: [id])?.first,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid > 0,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        return (pid, frame)
    }

    private func press(_ event: NSEvent) {
        if event.type == .leftMouseUp {
            if case .watching(let watched) = phase { look(at: watched, now: ProcessInfo.processInfo.systemUptime) }
            guard case .dragging(let drag) = phase else { clear(); return }
            drop(drag, with: event)
        } else {
            clear()
            guard !Self.isDrawing(event) else { return }
            phase = .pressed(NSEvent.mouseLocation)
            follow(.leftMouseDragged)
        }
    }

    private func handle(_ event: NSEvent) {
        if Self.isDrawing(event) { rest(); return }
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 { rest() }
        case .flagsChanged:
            // 9.3.1: ⌥ pressed shows the zones at once, not with the next move.
            if requiresOption, case .dragging(let drag) = phase { showZones(for: drag, optionHeld: event.modifierFlags.contains(.option)) }
        case .leftMouseDragged:
            let now = ProcessInfo.processInfo.systemUptime
            if case .pressed(let point) = phase {
                let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
                guard number > 0, let window = Self.describe(CGWindowID(number)) else { rest(); return }
                phase = .watching(Watched(id: CGWindowID(number), pid: window.pid,
                                          watch: SnapDragWatch(window: window.frame, press: Self.topLeft(point), began: now), nextLook: now + 0.075))
            } else if case .watching(let watched) = phase, now >= watched.nextLook {
                look(at: watched, now: now)
            }
            if case .dragging(let drag) = phase { showZones(for: drag, optionHeld: event.modifierFlags.contains(.option)) }
        default: break
        }
    }

    private func look(at watched: Watched, now: TimeInterval) {
        var watched = watched
        let window = Self.describe(watched.id)
        switch watched.watch.verdict(window?.frame, pointer: Self.topLeft(NSEvent.mouseLocation), at: now) {
        case .wait:
            watched.nextLook = now + 0.075
            phase = .watching(watched)
        case .somethingElse:
            rest()
        case .moved:
            // The window came along with the pointer, so it is still under it.
            guard let window, let target = WindowManager.shared.captureTarget(atMousePoint: NSEvent.mouseLocation),
                  let frame = WindowManager.shared.frame(of: target, within: 0.1) else {
                // An app that doesn't answer is left alone for half a second.
                watched.nextLook = now + 0.5
                phase = .watching(watched)
                return
            }
            // An app can name another of its windows; that one stays where it is.
            guard target.pid == watched.pid, abs(frame.width - window.frame.width) <= 4, abs(frame.height - window.frame.height) <= 4,
                  hypot(frame.minX - window.frame.minX, frame.minY - window.frame.minY) < 200 else {
                // Just being given its old size: the two are read a moment apart.
                guard SnapDragWatch.resized(from: watched.watch.window, to: window.frame) else { rest(); return }
                watched.nextLook = now + 0.15
                phase = .watching(watched)
                return
            }
            phase = .dragging(Dragged(target: target, start: watched.watch.window,
                                      center: SnapDragCenter(frame: frame, pointer: NSEvent.mouseLocation, primaryTop: AOMScreenCoords.primaryHeight)))
            follow([.keyDown, .flagsChanged])
        }
    }

    /// The overlay is only updated when its active zone or display changes,
    /// not on every drag event.
    private func showZones(for drag: Dragged, optionHeld: Bool) {
        let pointer = NSEvent.mouseLocation
        guard showsPreview, !requiresOption || optionHeld,
              let screen = NSScreen.containing(pointer) else { hidePreview(); return }
        let hit = hitZone(at: pointer, center: drag.center)
        let zoneScreen = hit?.screen ?? screen
        if overlayScreen !== screen || overlayZoneScreen !== zoneScreen || overlayZoneID != hit?.zone.id || overlayOtherID != hit?.other {
            overlayScreen = screen
            overlayZoneScreen = zoneScreen
            overlayZoneID = hit?.zone.id
            overlayOtherID = hit?.other
            preview.show(zones: zones, pointerScreen: screen, zoneScreen: zoneScreen, active: hit?.zone, other: hit?.other, windowFrame: drag.start)
        }
    }

    /// The final cursor position, not the last throttled drag event, determines
    /// the target.
    private func drop(_ drag: Dragged, with event: NSEvent) {
        drop(drag, optionHeld: event.modifierFlags.contains(.option), draws: Self.isDrawing(event))
    }

    @discardableResult
    private func drop(_ drag: Dragged, optionHeld: Bool, draws: Bool) -> Bool {
        defer { clear() }
        guard !requiresOption || optionHeld, !draws,
              let current = WindowManager.shared.frame(of: drag.target, within: 0.1),
              SnapDragWatch.resized(from: drag.start, to: current)
                || WindowGeometry.windowActuallyMoved(from: drag.start, to: current) else { return false }
        let pointer = NSEvent.mouseLocation
        // Re-read the real frame for the drop: a window may have been
        // constrained by its app or the display boundary during the drag.
        let center = SnapDragCenter(frame: current, pointer: pointer, primaryTop: AOMScreenCoords.primaryHeight)
        guard let matched = hitZone(at: pointer, center: center)?.zone else { return false }
        WindowManager.shared.execute(.customSnapWindow, target: drag.target,
            parameters: matched.actionParameters, referenceFrame: drag.start) { success in
            GestureLog.shared.logFromAnyThread(
                success ? "Snapped window: \(matched.name)" : "Snap failed: \(matched.name)",
                level: success ? .action : .error)
        }
        return true
    }

    // MARK: Carried by another hand

    /// 9.4 (A2): a window dragged from anywhere with the keys held. Its events
    /// go to no app and so not to the monitors above; WindowGrab tells of them.
    func carry(_ target: WindowManager.Target, from start: CGRect, now frame: CGRect, optionHeld: Bool) {
        guard isMonitoring else { return }
        let drag = Dragged(target: target, start: start,
                           center: SnapDragCenter(frame: frame, pointer: NSEvent.mouseLocation, primaryTop: AOMScreenCoords.primaryHeight))
        phase = .dragging(drag)
        showZones(for: drag, optionHeld: optionHeld)
    }

    /// Whether a zone took it.
    func dropCarried(optionHeld: Bool) -> Bool {
        guard case .dragging(let drag) = phase else { return false }
        return drop(drag, optionHeld: optionHeld, draws: false)
    }

    func letGoOfCarried() { clear() }

    func unregister() {
        interruption = nil
        pressMonitors.forEach(NSEvent.removeMonitor)
        pressMonitors.removeAll()
        isMonitoring = false
        clear()
    }
    deinit { unregister() }
}
