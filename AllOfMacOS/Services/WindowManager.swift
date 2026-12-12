import AOMCore
import AppKit
import Combine

final class WindowManager: ObservableObject {
    static let shared = WindowManager()
    final class Target {
        let window: AXUIElement
        let pid: pid_t
        init(window: AXUIElement, pid: pid_t) { self.window = window; self.pid = pid }
    }
    private struct Saved { let target: Target; let frame: CGRect }
    private var saved: [Saved] = []
    @Published private var history = PlacementHistory<Saved>()
    @Published private var moving = Set<String>()
    var historyCount: Int { history.count }
    var snapUndo: SnapUndo? { moving.isEmpty ? history.snap : nil }

    /// An offer belongs to the newest request, not the last AX callback.
    /// It carries no window name or AX object. An old menu item cannot
    /// restore a different placement.
    struct SnapUndo: Identifiable, Equatable {
        let id: UUID
        let landed: CGRect

        init?(request: UUID, successful: Bool, interactiveSnap: Bool, before: CGRect, landed: CGRect) {
            guard successful, interactiveSnap, !WindowGeometry.close(before, landed) else { return nil }
            self.id = request
            self.landed = landed
        }

        func canRestore(request: UUID, current: CGRect, original: CGRect, visibleAreas: [CGRect]) -> Bool {
            request == id && WindowGeometry.close(current, landed)
                && visibleAreas.contains { $0.intersects(original) }
                && visibleAreas.contains { $0.intersects(current) }
        }
    }

    /// Keep regular Undo in completion order. A late move on A still belongs
    /// to that history, but cannot displace B's more recent snap request.
    struct PlacementHistory<Frame> {
        private struct Step {
            let frames: [Frame]
            let receipt: SnapUndo?
        }
        private var steps: [Step] = []
        private var latest: UUID?
        var count: Int { steps.count }
        private var current: Step? {
            guard let latest else { return nil }
            return steps.last { $0.receipt?.id == latest }
        }
        var snap: SnapUndo? { current?.receipt }

        mutating func begin() -> UUID {
            let request = UUID()
            latest = request
            return request
        }

        mutating func invalidate(_ request: UUID? = nil) {
            if request == nil || latest == request { latest = nil }
        }

        mutating func append(_ frames: [Frame], snap: SnapUndo? = nil) {
            guard !frames.isEmpty else { return }
            steps.append(Step(frames: frames, receipt: frames.count == 1 ? snap : nil))
            if steps.count > 50 { steps.removeFirst() }
        }

        mutating func popLast() -> [Frame]? {
            invalidate()
            return steps.popLast()?.frames
        }

        func frame(for request: UUID) -> Frame? {
            guard request == latest else { return nil }
            return current?.frames.first
        }

        /// Only after a successful restore. A later pending native request
        /// must not be retired by this earlier callback.
        mutating func consume(_ request: UUID) {
            guard let index = steps.lastIndex(where: { $0.receipt?.id == request }) else { return }
            steps.remove(at: index)
            invalidate(request)
        }
    }

    /// The action dispatcher can reject a tile before reaching execute().
    func discardSnapOffer() { history.invalidate() }

    /// Native tiling runs outside the AX writer. Reserve its place *before*
    /// opening the menu. Only the AX fallback can produce a verified receipt.
    @MainActor func beginNativeSnap() -> UUID { history.begin() }
    @MainActor func endNativeSnap(_ request: UUID) { history.invalidate(request) }

    @Published private(set) var layouts: [SavedWindowLayout] = {
        guard let data = UserDefaults.standard.data(forKey: "AOMWindowLayoutsV1"), data.count <= 2_000_000,
              let layouts = try? JSONDecoder().decode([SavedWindowLayout].self, from: data) else { return [] }
        return Array(layouts.prefix(20))
    }()
    @Published private(set) var layoutBusy = false
    @Published private(set) var lastLayoutResult = ""
    private func text(_ target: Target, _ attribute: String) -> String {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target.window, attribute as CFString, &value) == .success else { return "" }
        return value as? String ?? ""
    }
    /// Processes owning a layer-0 window on any Space; nil if the window
    /// server can't be read (then every app is asked, as before).
    static func windowOwnerPIDs() -> Set<pid_t>? {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        var pids = Set<pid_t>()
        for window in list where (window[kCGWindowLayer as String] as? Int) == 0 {
            if let pid = window[kCGWindowOwnerPID as String] as? pid_t { pids.insert(pid) }
        }
        return pids
    }

    private func visibleWindows() -> [(Target, SavedWindowPlacement)] {
        let screens = self.screens()
        let ids = NSScreen.screens.map { DisplayTopology.identifier($0) ?? "" }
        var result: [(Target, SavedWindowPlacement)] = []
        // 7.20: one window-server call names the processes that own any
        // ordinary window (any Space); apps without one are not asked over AX.
        let owners = Self.windowOwnerPIDs()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !AOMApp.isOwn(app.bundleIdentifier) && !app.isHidden {
            guard let bundle = app.bundleIdentifier, owners?.contains(app.processIdentifier) ?? true else { continue }
            var list: CFTypeRef?
            guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute as CFString, &list) == .success,
                  let windows = list as? [AXUIElement] else { continue }
            for window in windows {
                let target = Target(window: window, pid: app.processIdentifier)
                // Minimized, full screen and subrole in one round trip (was three).
                var values: CFArray?
                let names = [kAXMinimizedAttribute, "AXFullScreen", kAXSubroleAttribute] as CFArray
                guard AXUIElementCopyMultipleAttributeValues(window, names, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
                      let fields = values as? [Any], fields.count == 3 else { continue }
                guard fields[0] as? Bool != true, fields[1] as? Bool != true,
                      fields[2] as? String == kAXStandardWindowSubrole,
                      let frame = frame(of: target), frame.width > 0, frame.height > 0,
                      let index = WindowGeometry.screenIndex(for: frame, screens: screens.map(\.frame)), !ids[index].isEmpty else { continue }
                let visible = screens[index].visible
                let normalized = CGRect(x: (frame.minX-visible.minX)/visible.width, y: (frame.minY-visible.minY)/visible.height,
                    width: frame.width/visible.width, height: frame.height/visible.height)
                result.append((target, SavedWindowPlacement(bundleID: bundle, title: text(target, kAXTitleAttribute),
                    identifier: text(target, kAXIdentifierAttribute), displayID: ids[index], normalizedFrame: normalized)))
                if result.count >= 100 { return result }
            }
        }
        return result
    }
    /// Accessible, unminimized standard windows of visible apps, for the bulk
    /// window actions (gather, side by side).
    func standardWindowTargets() -> [Target] { visibleWindows().map(\.0) }
    /// Places several windows as one undo step, so Undo Last Window Placement
    /// puts all of them back. Reports (moved, failed).
    func applyPlacements(_ placements: [(Target, CGRect)], completion: @escaping (Int, Int) -> Void) {
        guard !layoutBusy, moving.isEmpty else { completion(0, placements.count); return }
        applyBatch(placements.map { Saved(target: $0.0, frame: $0.1) }, recordUndo: true, completion: completion)
    }
    @discardableResult
    func saveLayout(name: String, onlyPID: pid_t? = nil) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !layoutBusy, !name.isEmpty, name.count <= 128 else { return false }
        let windows = visibleWindows().filter { onlyPID == nil || $0.0.pid == onlyPID }.map { $0.1 }
        guard !windows.isEmpty else { lastLayoutResult = "No accessible normal windows to save."; return false }
        let previousLayouts = layouts
        if let index = layouts.firstIndex(where: { $0.name == name }) { layouts[index].windows = windows }
        else {
            guard layouts.count < 20 else { lastLayoutResult = "Up to 20 layouts can be saved."; return false }
            layouts.append(SavedWindowLayout(name: name, windows: windows))
        }
        guard persistLayouts() else { layouts = previousLayouts; lastLayoutResult = "Could not save the layout; previous layouts kept."; return false }
        lastLayoutResult = "Saved \(windows.count) windows."; return true
    }
    func removeLayout(_ id: UUID) { guard !layoutBusy else { return }; layouts.removeAll { $0.id == id }; persistLayouts() }
    @discardableResult
    private func persistLayouts() -> Bool {
        guard let data = try? JSONEncoder().encode(layouts) else { return false }
        UserDefaults.standard.set(data, forKey: "AOMWindowLayoutsV1")
        return true
    }
    func restoreLayout(name: String, completion: @escaping (Bool) -> Void) {
        guard !layoutBusy, moving.isEmpty, let layout = layouts.first(where: { $0.name == name }) else { completion(false); return }
        let live = visibleWindows()
        let displays = screens()
        let ids = NSScreen.screens.map { DisplayTopology.identifier($0) ?? "" }
        // Workbench 2 (D22): the same matching, as a plan the editor can show first.
        let plan = SavedWindowRestorePlan.make(layout.windows, candidates: live.map { $0.1 }, displayIDs: ids,
                                               visibleFrames: displays.map { $0.visible })
        var changes: [Saved] = []
        let skipped = plan.skipped.count
        for move in plan.moves { changes.append(Saved(target: live[move.candidate].0, frame: move.frame)) }
        applyBatch(changes, recordUndo: true) { success, failed in
            self.lastLayoutResult = "Restored \(success) · skipped \(skipped) · failed \(failed)."
            completion(success > 0 && skipped == 0 && failed == 0)
        }
    }
    /// D22: what restoring `name` would do now — which windows move where,
    /// which are skipped and why — without moving anything.
    func restorePreview(name: String) -> SavedWindowRestorePlan? {
        guard let layout = layouts.first(where: { $0.name == name }) else { return nil }
        let live = visibleWindows()
        let ids = NSScreen.screens.map { DisplayTopology.identifier($0) ?? "" }
        return SavedWindowRestorePlan.make(layout.windows, candidates: live.map { $0.1 }, displayIDs: ids,
                                           visibleFrames: screens().map { $0.visible })
    }

    func undoLastPlacement(completion: @escaping (Bool) -> Void) {
        guard !layoutBusy, moving.isEmpty, let changes = history.popLast() else { completion(false); return }
        applyBatch(changes, recordUndo: false) { success, failed in
            self.lastLayoutResult = "Undo: \(success) restored · \(failed) unavailable."
            completion(success > 0 && failed == 0)
        }
    }

    /// Only the exact window AOM just snapped, and only if it is still
    /// there. No AX polling while the page or the Window menu is visible.
    @MainActor
    func undoLastSnap(_ request: UUID, completion: @escaping (Bool) -> Void) {
        guard !layoutBusy, moving.isEmpty, let receipt = snapUndo, receipt.id == request,
              let item = history.frame(for: request),
              !PresetManager.isUIPreview, !PresetManager.isRunningTests,
              AutomationGate.allows(.system), !ScreenLock.isLocked, AXIsProcessTrusted(),
              !TitleBarWindowSnap.appPaused(item.target.pid),
              let owner = NSRunningApplication(processIdentifier: item.target.pid), !owner.isHidden,
              let live = currentSnapFrame(item.target),
              receipt.canRestore(request: request, current: live, original: item.frame, visibleAreas: screens().map(\.visible)),
              snapUndo?.id == request, !layoutBusy, moving.isEmpty else { completion(false); return }
        layoutBusy = true
        applyFrame(item.frame, target: item.target) { success in
            if success {
                TitleBarWindowSnap.shared.cancelResnap(for: item.target)
                self.history.consume(request)
            }
            self.layoutBusy = false
            completion(success)
        }
    }

    /// One bounded preflight. Reject closed, minimized, full-screen and
    /// nonstandard windows, and any window whose state can't be verified.
    private func currentSnapFrame(_ target: Target) -> CGRect? {
        let window = target.window
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid == target.pid,
              AXUIElementSetMessagingTimeout(window, 0.15) == .success else { return nil }
        defer { AXUIElementSetMessagingTimeout(window, 0) }
        let keys = [kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute, "AXFullScreen", kAXSubroleAttribute] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(window, keys, [], &values) == .success,
              let fields = values as? [AnyObject], fields.count == 5,
              fields[2] as? Bool == false, fields[3] as? Bool == false, fields[4] as? String == kAXStandardWindowSubrole,
              let position = Self.axValue(fields[0]), let size = Self.axValue(fields[1]) else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    private func applyBatch(_ changes: [Saved], recordUndo: Bool, completion: @escaping (Int, Int) -> Void) {
        history.invalidate()
        layoutBusy = true
        var before: [Saved] = []; var successes = 0; var failures = 0
        func step(_ index: Int) {
            guard index < changes.count else {
                if recordUndo { self.history.append(before) }
                self.layoutBusy = false; completion(successes, failures); return
            }
            let item = changes[index]
            guard let original = self.frame(of: item.target), NSRunningApplication(processIdentifier: item.target.pid) != nil else {
                failures += 1; step(index + 1); return
            }
            // Do not restore to a monitor that disappeared since this undo was recorded.
            guard self.screens().contains(where: { $0.visible.intersects(item.frame) }) else {
                failures += 1; step(index + 1); return
            }
            self.applyFrame(item.frame, target: item.target) { ok in
                if let actual = self.frame(of: item.target), !WindowGeometry.close(original, actual) { before.append(Saved(target: item.target, frame: original)) }
                if ok { successes += 1 } else { failures += 1 }
                step(index + 1)
            }
        }
        step(0)
    }

    func captureTarget(pid: pid_t? = nil) -> Target? {
        guard let pid = pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let ref = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ref, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return Target(window: value as! AXUIElement, pid: pid)
    }
    /// Capture the window actually under the mouse, including a background
    /// app's window clicked before it becomes frontmost. macOS AX coordinates
    /// are top-left based, unlike NSEvent.mouseLocation.
    func captureTarget(atMousePoint point: CGPoint) -> Target? {
        // 7.46 audit: this runs on the main thread (snap-zone drags, pins) and
        // hit-tested the system-wide element with no limit of its own, so a
        // hung app under the pointer held AOM for the 6 s default. A limit set
        // on the system-wide element would change every AX call in AOM, so the
        // window server names the owner of the window a click would hit, and
        // only that app is hit-tested, each request bounded (titleBarHit's
        // AXDeadline). The window handed back gets the default timeout again,
        // so the snap's or pin's own writes are not cut short.
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number > 0,
              let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]])?.first,
              let owner = info[kCGWindowOwnerPID as String] as? pid_t, owner > 0 else { return nil }
        return titleBarHit(atMousePoint: point, pid: owner, timeout: 0.25, budget: 0.5, anywhere: true)?.target
    }
    /// The window under the pointer and whether the element under it belongs
    /// to the window's title bar or toolbar: the window itself (empty title
    /// bar), anything inside an AXToolbar (unified toolbars, about 52 pt),
    /// the title text, or one of the window buttons. The title-bar snap uses
    /// this so a swipe on Safari's or Finder's toolbar counts, while a swipe
    /// in the document below it scrolls as usual.
    ///
    /// 3.3.2 review: this walk runs on main while trackpad frames queue
    /// behind it. It used to hit-test the system-wide element with no time
    /// limit of its own (6 s against a hung app). It now hit-tests the
    /// window's owner (`pid`: `kCGWindowOwnerPID` of the window the window
    /// server reports under the pointer), each request gives up after
    /// `timeout` and the whole walk after `budget`. The window handed back
    /// gets the default timeout again, so the snap's own size and position
    /// writes are not cut short.
    func titleBarTarget(atMousePoint point: CGPoint, pid owner: pid_t, timeout: Float = 0.25,
                        budget: TimeInterval = 0.3) -> (target: Target, onTitleBar: Bool)? {
        titleBarHit(atMousePoint: point, pid: owner, timeout: timeout, budget: budget)
            .map { ($0.target, $0.onTitleBar) }
    }

    /// What `titleBarHit` found (3.3.3): the window, whether the element
    /// under the pointer belongs to its title bar or toolbar, whether it lies
    /// in a tab bar (an AXTabGroup: native window tabs, Safari, Chromium
    /// browsers), and the tab under the pointer, if any.
    struct TitleBarHit {
        let target: Target
        let onTitleBar: Bool
        let onTabBar: Bool
        let tab: AXUIElement?
    }

    /// `titleBarTarget`, plus the tab bar and tab (F02, F04). Each element on
    /// the way up is read in one request (role and subrole together), so the
    /// walk costs no more requests than before. `anywhere` (the Super
    /// modifier's whole-window gestures) asks the hit element for its window
    /// first, since content can sit deeper than the walk goes.
    /// `depth` (3.4.12) bounds the walk up from the element under the pointer.
    /// The snap's full walk is 24 levels; a capture of a window found by its
    /// frame asks for a shallow one (a tab button or a toolbar sits within
    /// four levels), since the deep walk is the expensive part on an app that
    /// is not in front.
    func titleBarHit(atMousePoint point: CGPoint, pid owner: pid_t, timeout: Float = 0.25,
                     budget: TimeInterval = 0.3, anywhere: Bool = false, depth: Int = 24) -> TitleBarHit? {
        guard owner > 0 else { return nil }
        let limit = AXDeadline(perRequest: min(timeout, 0.25), budget: budget)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let app = AXUIElementCreateApplication(owner)
        var hit: AXUIElement?
        guard limit.allow(app),
              AXUIElementCopyElementAtPosition(app, Float(point.x), Float(top - point.y), &hit) == .success,
              let hit else { return nil }
        func roles(_ element: AXUIElement) -> (role: String?, subrole: String?) {
            guard limit.allow(element) else { return (nil, nil) }
            var values: CFArray?
            let attributes = [kAXRoleAttribute, kAXSubroleAttribute] as CFArray
            guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &values) == .success,
                  let list = values as? [AnyObject], list.count == 2 else {
                // Fall back to the role alone.
                var value: CFTypeRef?
                guard limit.allow(element),
                      AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success else { return (nil, nil) }
                return (value as? String, nil)
            }
            func text(_ value: AnyObject) -> String? {
                CFGetTypeID(value) == CFStringGetTypeID() ? value as? String : nil
            }
            return (text(list[0]), text(list[1]))
        }
        func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
            guard limit.allow(element) else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
                  let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }
        let buttonSubroles: Set<String> = [kAXCloseButtonSubrole as String, kAXMinimizeButtonSubrole as String,
                                           kAXZoomButtonSubrole as String, kAXFullScreenButtonSubrole as String]
        var chain: [(role: String?, subrole: String?)] = []
        var elements: [AXUIElement] = []
        func found(_ window: AXUIElement, _ pid: pid_t, _ onTitleBar: Bool) -> TitleBarHit {
            AXUIElementSetMessagingTimeout(window, 0)
            let tabIndex = SwishTabs.tabIndex(chain)
            let tab = tabIndex.map { elements[$0] }
            if let tab { AXUIElementSetMessagingTimeout(tab, 0) }
            let onTabBar = chain.contains { $0.role == "AXTabGroup" } || tab != nil
            return TitleBarHit(target: Target(window: window, pid: pid), onTitleBar: onTitleBar, onTabBar: onTabBar, tab: tab)
        }
        if anywhere, let window = element(hit, kAXWindowAttribute) {
            var pid: pid_t = 0
            guard AXUIElementGetPid(window, &pid) == .success, pid > 0 else { return nil }
            return found(window, pid, false)
        }
        var current = hit
        var onTitleBar = false
        for level in 0..<max(1, depth) {
            guard !limit.isSpent else { return nil }
            var pid: pid_t = 0
            guard AXUIElementGetPid(current, &pid) == .success, pid > 0 else { return nil }
            let entry = roles(current)
            if entry.role == kAXWindowRole as String {
                // The window itself was hit: its title bar has no element of its own.
                return found(current, pid, onTitleBar || level == 0)
            }
            chain.append(entry)
            elements.append(current)
            if entry.role == kAXToolbarRole as String { onTitleBar = true }
            if level == 0, let subrole = entry.subrole, buttonSubroles.contains(subrole) { onTitleBar = true }
            guard let parent = element(current, kAXParentAttribute) else {
                // No parent chain: fall back to the element's window attribute.
                guard let window = element(current, kAXWindowAttribute) else { return nil }
                return found(window, pid, onTitleBar)
            }
            current = parent
        }
        return nil
    }

    /// The app's own window whose frame is the window server's record of the
    /// window under the pointer (3.4.12), or nil when none matches
    /// (`SwishSnap.sameWindow`, `tolerance` points).
    ///
    /// This is the capture path for a background window whose Accessibility
    /// hit-test is refused, slow, or answers with another window: one request
    /// for the app's windows and, per window, one for its position and size
    /// together, all inside `budget` and every request bound. The window it
    /// hands back keeps the default timeout. Nothing here activates the app,
    /// writes to it, or asks the window server anything.
    func window(matching bounds: CGRect, pid owner: pid_t, tolerance: CGFloat = 1,
                budget: TimeInterval = 0.2) -> (target: Target, frame: CGRect)? {
        guard owner > 0, owner != ProcessInfo.processInfo.processIdentifier,
              bounds.width > 0, bounds.height > 0 else { return nil }
        let limit = AXDeadline(perRequest: 0.25, budget: budget)
        let app = AXUIElementCreateApplication(owner)
        guard limit.allow(app) else { return nil }
        var list: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list) == .success,
              let windows = list as? [AXUIElement] else { return nil }
        let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        func axFrame(_ window: AXUIElement) -> CGRect? {
            guard limit.allow(window) else { return nil }
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(window, attributes, [], &values) == .success,
                  let pair = values as? [AnyObject], pair.count == 2,
                  let position = Self.axValue(pair[0]), let size = Self.axValue(pair[1]) else { return nil }
            var origin = CGPoint.zero; var extent = CGSize.zero
            guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
            return CGRect(origin: origin, size: extent)
        }
        for window in windows.prefix(64) {
            guard !limit.isSpent else { return nil }
            guard let candidate = axFrame(window),
                  SwishSnap.sameWindow(accessibilityFrame: candidate, windowServerBounds: bounds,
                                       tolerance: tolerance) else { continue }
            // The snap's own size and position writes must not be cut short.
            AXUIElementSetMessagingTimeout(window, 0)
            return (Target(window: window, pid: owner), candidate)
        }
        return nil
    }

    private static func axValue(_ value: AnyObject) -> AXValue? {
        CFGetTypeID(value) == AXValueGetTypeID() ? (value as! AXValue) : nil
    }

    /// Continuous gesture path (window drag layer): writes position and
    /// optionally size in one AX round-trip. AX frames are top-left based.
    func setFrame(_ frame: CGRect, of target: Target) -> Bool {
        var position = frame.origin
        var size = frame.size
        guard let posValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return false }
        let setResult = AXUIElementSetAttributeValue(target.window, kAXPositionAttribute as CFString, posValue)
        let sizeResult = AXUIElementSetAttributeValue(target.window, kAXSizeAttribute as CFString, sizeValue)
        return setResult == .success && sizeResult == .success
    }
    func frame(of target: Target) -> CGRect? {
        var p: CFTypeRef?; var s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target.window, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(target.window, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero; var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
    func screens() -> [(frame: CGRect, visible: CGRect)] {
        screens(from: NSScreen.screens)
    }
    func screens(from screens: [NSScreen]) -> [(frame: CGRect, visible: CGRect)] {
        let top = screens.first?.frame.maxY ?? 0
        return screens.map { (WindowGeometry.accessibilityFrame($0.frame, primaryTop: top),
                              WindowGeometry.accessibilityFrame($0.visibleFrame, primaryTop: top)) }
    }
    func execute(_ type: ActionType, target: Target?, parameters: ActionParameters = ActionParameters(), referenceFrame: CGRect? = nil, completion: @escaping (Bool) -> Void) {
        if type == .undoWindowPlacement { undoLastPlacement(completion: completion); return }
        if type == .saveWindowLayout { completion(saveLayout(name: parameters.windowLayoutName ?? "")); return }
        if type == .restoreWindowLayout { restoreLayout(name: parameters.windowLayoutName ?? "", completion: completion); return }
        let request = history.begin()
        guard !layoutBusy else { completion(false); return }
        // Pointer-follow moves and resizes pick their own window under the cursor.
        if WindowDragMath.verb(for: type) != nil {
            completion(WindowDragController.shared.perform(type, timeout: parameters.windowDragTimeoutSeconds, target: target))
            return
        }
        var chosen = target
        if parameters.windowTarget == "underCursor",
           [.moveResizeWindow, .zoomWindow, .closeWindow, .toggleFullscreenWindow].contains(type) {
            guard let under = captureTarget(atMousePoint: NSEvent.mouseLocation) else {
                fail("No window under the cursor", completion); return
            }
            chosen = under
        }
        guard let target = chosen ?? captureTarget(), let current = frame(of: target) else {
            fail("No accessible focused window", completion); return
        }
        guard !moving.contains("\(target.pid):\(CFHash(target.window))") else { completion(false); return }
        if type == .minimizeWindow {
            completion(AXUIElementSetAttributeValue(target.window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success)
            return
        }
        if type == .zoomWindow || type == .closeWindow {
            let attribute = type == .zoomWindow ? kAXZoomButtonAttribute : kAXCloseButtonAttribute
            var button: CFTypeRef?
            guard AXUIElementCopyAttributeValue(target.window, attribute as CFString, &button) == .success,
                  let button, CFGetTypeID(button) == AXUIElementGetTypeID() else {
                fail("The window has no \(type == .zoomWindow ? "zoom" : "close") button", completion); return
            }
            completion(AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success)
            return
        }
        if type == .toggleFullscreenWindow {
            var state: CFTypeRef?
            let fullscreen = AXUIElementCopyAttributeValue(target.window, "AXFullScreen" as CFString, &state) == .success ? (state as? Bool ?? false) : false
            completion(AXUIElementSetAttributeValue(target.window, "AXFullScreen" as CFString, fullscreen ? kCFBooleanFalse : kCFBooleanTrue) == .success)
            return
        }
        // Never use an index from a second display enumeration: a display
        // may have connected or disconnected during a cross-screen drag.
        let snapshot = NSScreen.screens
        let displays = screens(from: snapshot)
        guard let index = WindowGeometry.screenIndex(for: type == .customSnapWindow ? (referenceFrame ?? current) : current, screens: displays.map(\.frame)) else {
            fail("No display available", completion); return
        }
        let chosenIndex: Int
        switch parameters.snapDisplay ?? "current" {
        case "primary": chosenIndex = 0
        case "pointer":
            let pointer = NSEvent.mouseLocation
            chosenIndex = snapshot.firstIndex { $0.frame.contains(pointer) } ?? index
        case "next": chosenIndex = (index + (displays.count > 1 ? 1 : 0)) % displays.count
        default: chosenIndex = index
        }
        let visible = (type == .customSnapWindow || type == .moveResizeWindow) ? displays[chosenIndex].visible : displays[index].visible
        let desired: CGRect
        switch type {
        case .customSnapWindow:
            guard let normalized = WindowGeometry.normalizedRect(x: parameters.snapX ?? 0,
                   y: parameters.snapY ?? 0, width: parameters.snapWidth ?? 0.5,
                   height: parameters.snapHeight ?? 1) else {
                fail("Invalid custom snap geometry", completion); return
            }
            desired = WindowGeometry.snapFrame(normalized: normalized, visible: visible)
        case .maximizeWindow: desired = visible
        case .snapWindowTopHalf: desired = WindowGeometry.topHalf(of: visible)
        case .snapWindowBottomHalf: desired = WindowGeometry.bottomHalf(of: visible)
        case .moveResizeWindow:
            guard let frame = WindowGeometry.customFrame(current: current, visible: visible,
                    unit: parameters.moveResizeUnit ?? "percent", anchor: parameters.moveResizeAnchor ?? "topLeft",
                    x: parameters.moveResizeX ?? 0, y: parameters.moveResizeY ?? 0,
                    width: parameters.moveResizeWidth, height: parameters.moveResizeHeight) else {
                fail("Invalid Move / Resize values", completion); return
            }
            desired = frame
        case .centerWindow: desired = WindowGeometry.moved(current, into: visible, maximize: false)
        case .moveWindowNextMonitor, .moveWindowPreviousMonitor, .moveWindowNextMonitorAndMaximize:
            guard displays.count > 1 else { fail("A second display is required", completion); return }
            let offset = type == .moveWindowPreviousMonitor ? displays.count - 1 : 1
            let next = (index + offset) % displays.count
            desired = WindowGeometry.moved(current, into: displays[next].visible,
                maximize: type == .moveWindowNextMonitorAndMaximize)
        case .restoreWindowSize:
            guard let item = saved.first(where: { CFEqual($0.target.window, target.window) && $0.target.pid == target.pid }) else {
                fail("No saved frame for this window", completion); return
            }
            desired = item.frame
        case .snapWindowLeft: desired = CGRect(x: visible.minX, y: visible.minY, width: visible.width/2, height: visible.height)
        case .snapWindowRight: desired = CGRect(x: visible.midX, y: visible.minY, width: visible.width/2, height: visible.height)
        case .snapWindowTopLeft: desired = CGRect(x: visible.minX, y: visible.minY, width: visible.width/2, height: visible.height/2)
        case .snapWindowTopRight: desired = CGRect(x: visible.midX, y: visible.minY, width: visible.width/2, height: visible.height/2)
        case .snapWindowBottomLeft: desired = CGRect(x: visible.minX, y: visible.midY, width: visible.width/2, height: visible.height/2)
        case .snapWindowBottomRight: desired = CGRect(x: visible.midX, y: visible.midY, width: visible.width/2, height: visible.height/2)
        case .snapWindowLeftThird:
            desired = CGRect(x: visible.minX, y: visible.minY, width: visible.width/3, height: visible.height)
        case .snapWindowCenterThird:
            desired = CGRect(x: visible.minX + visible.width/3, y: visible.minY, width: visible.width/3, height: visible.height)
        case .snapWindowRightThird:
            desired = CGRect(x: visible.minX + visible.width*2/3, y: visible.minY, width: visible.width/3, height: visible.height)
        case .snapWindowLeftTwoThirds:
            desired = CGRect(x: visible.minX, y: visible.minY, width: visible.width*2/3, height: visible.height)
        case .snapWindowRightTwoThirds:
            desired = CGRect(x: visible.minX + visible.width/3, y: visible.minY, width: visible.width*2/3, height: visible.height)
        case .snapWindowTopLeftSixth, .snapWindowTopCenterSixth, .snapWindowTopRightSixth,
             .snapWindowBottomLeftSixth, .snapWindowBottomCenterSixth, .snapWindowBottomRightSixth:
            // Three columns across, two rows down; the column comes from the
            // action name, the row from whether it is a top or bottom sixth.
            let column: CGFloat
            switch type {
            case .snapWindowTopLeftSixth, .snapWindowBottomLeftSixth: column = 0
            case .snapWindowTopCenterSixth, .snapWindowBottomCenterSixth: column = 1
            default: column = 2
            }
            let isTop = type == .snapWindowTopLeftSixth || type == .snapWindowTopCenterSixth || type == .snapWindowTopRightSixth
            desired = CGRect(x: visible.minX + visible.width * column / 3,
                             y: isTop ? visible.minY : visible.midY,
                             width: visible.width/3, height: visible.height/2)
        case .moveWindowLeft, .moveWindowRight, .moveWindowUp, .moveWindowDown:
            // Step by a tenth of the visible area, clamped so the window stays
            // fully on screen; BTT moves by a similar increment.
            let stepX = visible.width / 10, stepY = visible.height / 10
            var origin = current.origin
            switch type {
            case .moveWindowLeft: origin.x -= stepX
            case .moveWindowRight: origin.x += stepX
            case .moveWindowUp: origin.y -= stepY
            default: origin.y += stepY
            }
            let maxX = visible.maxX - current.width, maxY = visible.maxY - current.height
            origin.x = min(max(origin.x, visible.minX), max(visible.minX, maxX))
            origin.y = min(max(origin.y, visible.minY), max(visible.minY, maxY))
            desired = CGRect(origin: origin, size: current.size)
        case .bringWindowToFront:
            // AXRaise is the documented way to bring another process's window
            // forward. A true always-on-top level has no public API, so this
            // raises rather than pins.
            completion(AXUIElementPerformAction(target.window, kAXRaiseAction as CFString) == .success)
            return
        case .maximizeWindowUnderCursor, .minimizeWindowUnderCursor, .closeWindowUnderCursor:
            // These act on the window under the pointer, not the focused one.
            guard let under = captureTarget(atMousePoint: NSEvent.mouseLocation), under.pid == target.pid else {
                fail("No window under the cursor", completion); return
            }
            if type == .closeWindowUnderCursor {
                var closeButton: CFTypeRef?
                let copied = AXUIElementCopyAttributeValue(under.window, kAXCloseButtonAttribute as CFString, &closeButton)
                guard copied == .success, let button = closeButton else {
                    fail("No close button on the window under the cursor", completion); return
                }
                completion(AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString) == .success)
                return
            }
            if type == .minimizeWindowUnderCursor {
                // Minimize, as the action says — it used to centre the window instead.
                completion(AXUIElementSetAttributeValue(under.window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success)
                return
            }
            guard let underFrame = frame(of: under) else { fail("No frame for the window under the cursor", completion); return }
            let underVisible = displays[WindowGeometry.screenIndex(for: underFrame, screens: displays.map(\.frame)) ?? chosenIndex].visible
            desired = underVisible
            applyFrame(desired, target: under, anchorIn: underVisible) { success in
                completion(success)
            }
            return
        default: completion(false); return
        }
        if type != .restoreWindowSize && !saved.contains(where: { $0.target.pid == target.pid && CFEqual($0.target.window, target.window) }) {
            saved.append(Saved(target: target, frame: current))
            if saved.count > 100 { saved.removeFirst() }
        }
        let undoFrame = referenceFrame ?? current
        // Grid cells anchor inside the display they were computed for; a
        // maximize onto the next display anchors inside that display (its
        // `desired` is exactly that visible area).
        let anchor: CGRect? = Self.anchoredTypes.contains(type) ? visible
            : (type == .moveWindowNextMonitorAndMaximize ? desired : nil)
        applyFrame(desired, target: target, anchorIn: anchor) { success in
            if let actual = self.frame(of: target), !WindowGeometry.close(undoFrame, actual) {
                self.history.append([Saved(target: target, frame: undoFrame)],
                                    snap: SnapUndo(request: request, successful: success, interactiveSnap: anchor != nil,
                                                   before: undoFrame, landed: actual))
            }
            if success && type == .restoreWindowSize {
                self.saved.removeAll { CFEqual($0.target.window, target.window) && $0.target.pid == target.pid }
            }
            completion(success)
        }
    }
    private func applyFrame(_ desired: CGRect, target: Target, anchorIn anchor: CGRect? = nil, immediate: Bool = false,
                            completion: @escaping (Bool) -> Void) {
        let key = "\(target.pid):\(CFHash(target.window))"
        guard moving.insert(key).inserted else { completion(false); return }
        let finished = completion
        let operationCompletion: (Bool) -> Void = { success in self.moving.remove(key); finished(success) }
        // AppKit's enhanced accessibility mode can animate each AX frame write.
        // Suspend it only for this operation and restore the exact prior value
        // before notifying callers, so assistive tools retain their setting.
        let application = AXUIElementCreateApplication(target.pid)
        let enhancedKey = "AXEnhancedUserInterface" as CFString
        var enhanced: CFTypeRef?
        let hadEnhanced = AXUIElementCopyAttributeValue(application, enhancedKey, &enhanced) == .success
            && (enhanced as? Bool) == true
        let suspended = hadEnhanced && AXUIElementSetAttributeValue(application, enhancedKey, kCFBooleanFalse) == .success
        let originalCompletion = operationCompletion
        let completion: (Bool) -> Void = { success in
            if suspended, let enhanced { _ = AXUIElementSetAttributeValue(application, enhancedKey, enhanced) }
            originalCompletion(success)
        }
        var position = desired.origin; var size = desired.size
        guard let p = AXValueCreate(.cgPoint, &position), let s = AXValueCreate(.cgSize, &size) else { completion(false); return }
        // Some apps animate AX changes. A second write interrupts that animation
        // at an intermediate frame, so wait for each stage to finish first.
        // Destination constraints can reject the first size on the source screen;
        // resizing again after moving handles displays with different dimensions.
        func write(_ attribute: String, _ value: AXValue) -> Bool {
            AXUIElementSetAttributeValue(target.window, attribute as CFString, value) == .success
        }
        func settle(_ attribute: String, toward goal: CGRect, then next: @escaping () -> Void) {
            var last: CGRect?
            var stable = 0
            func poll(_ count: Int) {
                guard let actual = self.frame(of: target) else { self.fail("Window closed during move", completion); return }
                if let last, WindowGeometry.close(last, actual) { stable += 1 } else { stable = 0 }
                last = actual
                let reached = attribute == kAXSizeAttribute
                    ? abs(actual.width - goal.width) <= 3 && abs(actual.height - goal.height) <= 3
                    : abs(actual.minX - goal.minX) <= 3 && abs(actual.minY - goal.minY) <= 3
                if (reached && stable >= 1) || (count >= 7 && stable >= 3) || count >= 24 {
                    next()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { poll(count + 1) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { poll(0) }
        }
        /// Swish's last step for a size-limited app: keep the snapped edge
        /// (see `WindowGeometry.anchoredFrame`) instead of leaving the window
        /// wherever the size write put it, then accept the anchored frame.
        func anchorToSnappedEdge(_ actual: CGRect, in visible: CGRect) {
            let anchored = WindowGeometry.anchoredFrame(desired: desired, actualSize: actual.size, visible: visible)
            if abs(anchored.minX - actual.minX) <= 3 && abs(anchored.minY - actual.minY) <= 3 {
                completion(true); return
            }
            var origin = anchored.origin
            guard let value = AXValueCreate(.cgPoint, &origin), write(kAXPositionAttribute, value) else {
                self.fail("Window refused its anchored position", completion); return
            }
            settle(kAXPositionAttribute, toward: anchored) {
                guard let settled = self.frame(of: target),
                      abs(settled.minX - anchored.minX) <= 3, abs(settled.minY - anchored.minY) <= 3 else {
                    self.fail("Window did not reach its anchored frame", completion); return
                }
                completion(true)
            }
        }
        let stages: [(String, AXValue)] = [(kAXSizeAttribute, s), (kAXPositionAttribute, p),
                                          (kAXSizeAttribute, s), (kAXPositionAttribute, p)]
        func apply(_ index: Int) {
            if index == stages.count {
                guard let actual = self.frame(of: target) else {
                    self.fail("Window closed during move", completion); return
                }
                if WindowGeometry.close(actual, desired) { completion(true); return }
                if let anchor, abs(actual.width - desired.width) > 3 || abs(actual.height - desired.height) > 3 {
                    anchorToSnappedEdge(actual, in: anchor); return
                }
                self.fail("Window did not reach requested frame (app size limits or fullscreen)", completion)
                return
            }
            let (attribute, value) = stages[index]
            guard write(attribute, value) else { self.fail("Window refused size or position", completion); return }
            settle(attribute, toward: desired) { apply(index + 1) }
        }
        // Swish's own commit is immediate: size → position → size in one go,
        // read back at once (FUN_1000329c8). Most apps apply AX writes
        // synchronously, so the window lands in one run-loop turn instead of
        // after four 50 ms settle polls (3.3.2: the gesture felt slow). Only an
        // app whose frame does not read back as written (it animates, or is
        // still moving) falls through to the staged, polled path below.
        if immediate {
            _ = write(kAXSizeAttribute, s)
            _ = write(kAXPositionAttribute, p)
            _ = write(kAXSizeAttribute, s)
            if let actual = self.frame(of: target) {
                if WindowGeometry.close(actual, desired) { completion(true); return }
                if let anchor, abs(actual.width - desired.width) > 3 || abs(actual.height - desired.height) > 3 {
                    let anchored = WindowGeometry.anchoredFrame(desired: desired, actualSize: actual.size, visible: anchor)
                    var origin = anchored.origin
                    if let value = AXValueCreate(.cgPoint, &origin), write(kAXPositionAttribute, value),
                       let settled = self.frame(of: target),
                       abs(settled.minX - anchored.minX) <= 3, abs(settled.minY - anchored.minY) <= 3,
                       abs(settled.width - actual.width) <= 3, abs(settled.height - actual.height) <= 3 {
                        completion(true); return
                    }
                }
            }
        }
        apply(0)
    }

    /// Tiling actions whose destination is a cell of the current display's
    /// visible area. A size-limited app is anchored to that cell's snapped edge
    /// (Swish) rather than reported as a failed move.
    private static let anchoredTypes: Set<ActionType> = [
        .customSnapWindow, .maximizeWindow, .snapWindowTopHalf, .snapWindowBottomHalf,
        .snapWindowLeft, .snapWindowRight, .snapWindowTopLeft, .snapWindowTopRight,
        .snapWindowBottomLeft, .snapWindowBottomRight, .snapWindowLeftThird, .snapWindowCenterThird,
        .snapWindowRightThird, .snapWindowLeftTwoThirds, .snapWindowRightTwoThirds,
        .snapWindowTopLeftSixth, .snapWindowTopCenterSixth, .snapWindowTopRightSixth,
        .snapWindowBottomLeftSixth, .snapWindowBottomCenterSixth, .snapWindowBottomRightSixth
    ]

    /// Commit for the trackpad title-bar snap. It uses the same staged,
    /// AXEnhancedUserInterface-safe write as the tiling actions (Swish writes
    /// size → position → size and suspends that attribute too), anchors a
    /// size-limited app to the snapped edge when `visible` is given, and
    /// records the move for Undo Last Window Placement and Restore Window Size.
    /// The completion receives the frame the window really took, or nil.
    @MainActor
    func applySnap(_ desired: CGRect, target: Target, visible: CGRect?, interactiveSnap: Bool = false,
                   nativeRequest: UUID? = nil, completion: @escaping (CGRect?) -> Void) {
        let request = nativeRequest ?? history.begin()
        guard !layoutBusy, let current = frame(of: target),
              !moving.contains("\(target.pid):\(CFHash(target.window))") else { completion(nil); return }
        if visible != nil, !saved.contains(where: { $0.target.pid == target.pid && CFEqual($0.target.window, target.window) }) {
            saved.append(Saved(target: target, frame: current))
            if saved.count > 100 { saved.removeFirst() }
        }
        applyFrame(desired, target: target, anchorIn: visible, immediate: true) { success in
            let actual = self.frame(of: target)
            if let actual, !WindowGeometry.close(current, actual) {
                self.history.append([Saved(target: target, frame: current)],
                                    snap: SnapUndo(request: request, successful: success,
                                                   interactiveSnap: interactiveSnap && visible != nil,
                                                   before: current, landed: actual))
            }
            if visible == nil, success, let actual {
                // A restore that lands on Restore Window Size's saved frame
                // leaves it nothing to undo; a saved frame from an earlier,
                // different placement (Window menu) stays.
                self.saved.removeAll {
                    CFEqual($0.target.window, target.window) && $0.target.pid == target.pid
                        && WindowGeometry.close($0.frame, actual)
                }
            }
            completion(success ? actual : nil)
        }
    }

    private func fail(_ message: String, _ completion: (Bool) -> Void) {
        GestureLog.shared.logFromAnyThread("Window: \(message)", level: .error); completion(false)
    }
}
