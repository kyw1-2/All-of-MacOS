import AOMCore
import AppKit
import Combine

final class WindowManager: ObservableObject {
    static let shared = WindowManager()
    /// Never changes, and the accessibility calls take it on any thread.
    final class Target: @unchecked Sendable {
        let window: AXUIElement
        let pid: pid_t
        let process: AOMRunningProcessIdentity?
        init(window: AXUIElement, pid: pid_t, process: AOMRunningProcessIdentity? = nil) {
            self.window = window
            self.pid = pid
            self.process = process ?? AOMRunningProcessIdentity.capture(pid)
        }

        var isCurrent: Bool {
            guard process?.pid == pid, process?.isCurrent == true else { return false }
            var owner: pid_t = 0
            return AXUIElementGetPid(window, &owner) == .success && owner == pid
        }
    }
    struct Saved: Sendable { let target: Target; let frame: CGRect }
    /// For Restore Window Size: where a window was before AOM placed it, and
    /// the frame it took when AOM last did.
    private struct Original { let target: Target; var frame: CGRect; var placed: CGRect? }
    private var saved: [Original] = []
    @Published private var history = PlacementHistory<Saved>()
    @Published private var moving = Set<String>()
    var historyCount: Int { history.count }
    var lastPlacementID: UUID? { history.lastID }

    func undoPlacement(_ id: UUID, completion: @escaping (Bool) -> Void) {
        guard !layoutBusy, moving.isEmpty, history.lastID == id, let step = history.popLast() else { completion(false); return }
        applyBatch(step, recordUndo: false) { restored, failed in completion(restored > 0 && failed == 0) }
    }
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
            let id = UUID()
            let frames: [Frame]
            let receipt: SnapUndo?
        }
        private var steps: [Step] = []
        private var latest: UUID?
        var count: Int { steps.count }
        var lastID: UUID? { steps.last?.id }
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

    /// 9.4 (A2): a window that was carried is a placement to undo as well.
    func remember(_ target: Target, was frame: CGRect) { history.append([Saved(target: target, frame: frame)]) }

    /// The action dispatcher can reject a tile before reaching execute().
    func discardSnapOffer() { history.invalidate() }

    /// Native tiling runs outside the AX writer. Reserve its place *before*
    /// opening the menu. Only the AX fallback can produce a verified receipt.
    @MainActor func beginNativeSnap() -> UUID { history.begin() }
    @MainActor func endNativeSnap(_ request: UUID) { history.invalidate(request) }

    @Published private(set) var layouts: [SavedWindowLayout] = []
    private static let layoutsKey = "AOMWindowLayoutsV1"
    private let defaults: UserDefaults
    private var layoutData: Data?
    private var settingsChanges: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reloadLayouts()
        // Restore Backup replaces the defaults while this manager stays alive.
        settingsChanges = NotificationCenter.default.publisher(for: .aomSettingChanged).sink { [weak self] _ in
            if Thread.isMainThread { self?.reloadLayouts() }
            else { DispatchQueue.main.async { [weak self] in self?.reloadLayouts() } }
        }
    }

    private func reloadLayouts() {
        let data = defaults.data(forKey: Self.layoutsKey)
        guard data != layoutData else { return }
        layoutData = data
        guard let data else { layouts = []; return }
        // 9.6.2: what was saved is read, whatever its size. Data that can't be
        // is put aside, not written over by the next layout.
        guard let decoded = try? JSONDecoder().decode([SavedWindowLayout].self, from: data) else {
            if let previous = defaults.data(forKey: Self.unreadLayoutsKey), previous != data {
                StoredPreference.preserve(Self.unreadLayoutsKey, in: defaults)
            }
            defaults.set(data, forKey: Self.unreadLayoutsKey)
            layouts = []
            return
        }
        layouts = decoded
    }
    static let unreadLayoutsKey = "AOMWindowLayoutsV1.unread"
    /// More than this is no place for the preferences.
    nonisolated static let layoutBytes = 2_000_000
    @Published private(set) var layoutBusy = false
    @Published private(set) var lastLayoutResult = ""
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

    /// A window that can be placed, as its app told of it.
    struct OpenWindow {
        let target: Target
        let bundleID: String
        let title: String
        let identifier: String
        let frame: CGRect

        /// Pure: what a saved layout keeps of it; nil when it is on no display.
        func placement(screens: [(frame: CGRect, visible: CGRect)], displayIDs: [String]) -> SavedWindowPlacement? {
            guard let index = WindowGeometry.screenIndex(for: frame, screens: screens.map(\.frame)),
                  displayIDs.indices.contains(index), !displayIDs[index].isEmpty else { return nil }
            let visible = screens[index].visible
            let normalized = CGRect(x: (frame.minX - visible.minX) / visible.width, y: (frame.minY - visible.minY) / visible.height,
                                    width: frame.width / visible.width, height: frame.height / visible.height)
            return SavedWindowPlacement(bundleID: bundleID, title: title, identifier: identifier,
                                        displayID: displayIDs[index], normalizedFrame: normalized)
        }
    }

    /// The standard windows of visible apps, neither minimized nor in full
    /// screen, 100 at most, for layouts and the bulk window actions (gather,
    /// side by side); nil while windows are being placed.
    ///
    /// 9.2 (re-review 09-12): the apps answer at the same time and off the main
    /// thread, one request a window, and one that hangs is left out. They were
    /// asked one after another on the main thread, four requests a window.
    ///
    /// `holdsPlacing` false only looks: a window may be placed meanwhile.
    func readWindows(holdsPlacing: Bool = true, _ told: @escaping ([OpenWindow]?) -> Void) {
        guard !layoutBusy else { told(nil); return }
        if holdsPlacing { layoutBusy = true }
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> (process: AOMRunningProcessIdentity, bundleID: String)? in
            guard app.activationPolicy == .regular, !app.isHidden, !app.isTerminated, app.processIdentifier > 0,
                  let bundleID = app.bundleIdentifier, !AOMApp.isOwn(bundleID) else { return nil }
            return (AOMRunningProcessIdentity(app), bundleID)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let owners = Self.windowOwnerPIDs()
            let limit = AXDeadline(perRequest: Self.patience, budget: 1.5)
            let expected = apps.indices.filter { owners?.contains(apps[$0].process.pid) ?? true }
            let observed = AOMLocked([Int: [OpenWindow]]())
            DispatchQueue.concurrentPerform(iterations: expected.count) { offset in
                let index = expected[offset], app = apps[index], process = app.process
                guard process.isCurrent, !limit.isSpent else { return }
                let element = AOMAX.app(process.pid)
                guard limit.allow(element) else { return }
                defer { AXUIElementSetMessagingTimeout(element, 0) }
                var value: CFTypeRef?
                let listResult = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
                guard listResult == .success, let list = value as? [AXUIElement] else { return }
                var windows: [OpenWindow] = []
                for window in list {
                    guard limit.allow(window) else { break }
                    defer { AXUIElementSetMessagingTimeout(window, 0) }
                    guard let facts = AOMAX.windowFacts(window), facts.isStandard, !facts.isMinimized, !facts.isFullScreen else { continue }
                    guard let frame = facts.frame,
                          [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
                          frame.width > 0, frame.height > 0 else { continue }
                    windows.append(OpenWindow(target: Target(window: window, pid: process.pid, process: process),
                                              bundleID: app.bundleID, title: facts.title, identifier: facts.identifier, frame: frame))
                }
                guard process.isCurrent else { return }
                observed.withValue { $0[index] = windows }
            }
            let results = observed.value
            DispatchQueue.main.async {
                if holdsPlacing { self.layoutBusy = false }
                // 9.5: those of another workspace wait behind a corner, and that is no place to keep.
                let here = expected.flatMap { index in
                    results[index] ?? []
                }.filter { window in
                    window.target.isCurrent && MainActor.assumeIsolated { !Workspaces.shared.holds(window.target) }
                }
                told(Array(here.prefix(100)))
            }
        }
    }

    struct LayoutDisplay: Equatable {
        let id: String
        let frame: CGRect
        let visible: CGRect
    }

    func layoutDisplays() -> [LayoutDisplay] {
        let connected = NSScreen.screens
        return zip(connected, screens(from: connected)).map { screen, geometry in
            LayoutDisplay(id: DisplayTopology.identifier(screen) ?? "", frame: geometry.frame, visible: geometry.visible)
        }
    }

    /// What a layout would keep now, each with its window. No mapping guessed
    /// from a display list that changed during the AX walk.
    private func readPlacements(_ told: @escaping ([(target: Target, placement: SavedWindowPlacement)]?) -> Void) {
        guard !layoutBusy, moving.isEmpty else { lastLayoutResult = Self.stillMoving; told(nil); return }
        let before = layoutDisplays()
        let snapshot = layoutData
        readWindows { windows in
            guard let windows else { self.lastLayoutResult = Self.stillMoving; told(nil); return }
            guard snapshot == self.layoutData else {
                self.lastLayoutResult = "Saved layouts changed while the windows were read. Try again."
                told(nil); return
            }
            let after = self.layoutDisplays()
            guard before == after else {
                self.lastLayoutResult = "Displays changed while the windows were read. Try again."
                told(nil); return
            }
            let screens = after.map { (frame: $0.frame, visible: $0.visible) }
            let ids = after.map(\.id)
            told(windows.compactMap { window in
                window.placement(screens: screens, displayIDs: ids).map { (window.target, $0) }
            })
        }
    }

    /// Places several windows as one undo step, so Undo Last Window Placement
    /// puts all of them back. Reports (moved, failed).
    func applyPlacements(_ placements: [(Target, CGRect)], completion: @escaping (Int, Int) -> Void) {
        guard !layoutBusy, moving.isEmpty else { completion(0, placements.count); return }
        applyBatch(placements.map { Saved(target: $0.0, frame: $0.1) }, recordUndo: true, completion: completion)
    }
    /// 9.3.1: said when a save or a restore couldn't begin; the words of the
    /// one before stayed, as if they were about this one.
    static let stillMoving = "Windows are still being moved. Try again in a moment."

    static func windows(_ count: Int) -> String { "\(count) window\(count == 1 ? "" : "s")" }

    /// `asNew`: beside one of the same name, never in its place.
    func saveLayout(name: String, asNew: Bool = false, completion: @escaping (Bool) -> Void) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 128 else {
            lastLayoutResult = name.isEmpty ? "Give the layout a name first." : "Use a name of 128 characters or fewer."
            completion(false)
            return
        }
        readPlacements { found in
            guard let found else { completion(false); return }
            completion(self.keep(found.map(\.placement), as: asNew ? Self.freeName(name, among: self.layouts.map(\.name)) : name))
        }
    }

    static let layoutLimit = 20

    /// "Layout", "Layout (2)", "Layout (3)".
    nonisolated static func freeName(_ name: String, among taken: [String]) -> String {
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) (\($0))" }.first { !taken.contains($0) } ?? name
    }

    private var displayFrames: [String: CGRect] {
        var frames = [String: CGRect]()
        for screen in NSScreen.screens {
            if let id = DisplayTopology.identifier(screen) { frames[id] = screen.frame }
        }
        return frames
    }

    private func keep(_ windows: [SavedWindowPlacement], as name: String) -> Bool {
        guard !windows.isEmpty else { lastLayoutResult = "No accessible normal windows to save."; return false }
        let previousLayouts = layouts
        let existing = layouts.firstIndex { $0.name == name }
        if let existing { layouts[existing].windows = windows }
        else {
            guard layouts.count < Self.layoutLimit else { lastLayoutResult = "Up to \(Self.layoutLimit) layouts can be saved. Remove one first."; return false }
            layouts.append(SavedWindowLayout(name: name, windows: windows))
        }
        layouts[existing ?? (layouts.count - 1)].displayFrames = displayFrames
        guard persistLayouts() else { layouts = previousLayouts; lastLayoutResult = "Couldn't save the layout; previous layouts kept."; return false }
        // 7.62 (Ghidra report N17): a replaced layout says so.
        lastLayoutResult = existing == nil ? "Saved \(Self.windows(windows.count))." : "Replaced \u{201C}\(name)\u{201D} with \(Self.windows(windows.count))."
        return true
    }
    /// 7.62 (N17): a layout whose removal cannot be stored stays in the list.
    func removeLayout(_ id: UUID) {
        guard !layoutBusy else { return }
        let previousLayouts = layouts
        layouts.removeAll { $0.id == id }
        if !persistLayouts() { layouts = previousLayouts; lastLayoutResult = "Couldn't remove the layout; it is kept." }
    }
    /// 9.3.1: a removed layout comes back with Undo, to its place in the list.
    func bringBackLayout(_ layout: SavedWindowLayout, at index: Int) {
        guard layouts.count < Self.layoutLimit, !layouts.contains(where: { $0.id == layout.id || $0.name == layout.name }) else { return }
        let previousLayouts = layouts
        layouts.insert(layout, at: min(max(0, index), layouts.count))
        if !persistLayouts() { layouts = previousLayouts; lastLayoutResult = "Couldn't bring the layout back." }
    }
    @discardableResult
    private func persistLayouts() -> Bool {
        guard layoutData == defaults.data(forKey: Self.layoutsKey),
              let data = try? JSONEncoder().encode(layouts), data.count <= Self.layoutBytes || data.count <= (layoutData?.count ?? 0) else { return false }
        if defaults.object(forKey: Self.layoutsKey) != nil, layoutData == nil {
            StoredPreference.preserve(Self.layoutsKey, in: defaults)
        }
        layoutData = data
        defaults.set(data, forKey: Self.layoutsKey)
        return true
    }
    func restoreLayout(name: String, reviewed: SavedWindowRestorePlan? = nil, completion: @escaping (Bool) -> Void) {
        guard let layout = layouts.first(where: { $0.name == name }) else {
            lastLayoutResult = "There is no layout named \u{201C}\(name)\u{201D}."
            completion(false)
            return
        }
        guard moving.isEmpty else { lastLayoutResult = Self.stillMoving; completion(false); return }
        readPlacements { live in
            guard let live else { completion(false); return }
            guard self.moving.isEmpty else { self.lastLayoutResult = Self.stillMoving; completion(false); return }
            // Workbench 2 (D22): the same matching, as a plan the editor can show first.
            let plan = self.plan(for: layout, among: live.map(\.placement))
            if let reviewed, reviewed != plan {
                self.lastLayoutResult = "Windows changed. Check the layout again."
                completion(false)
                return
            }
            let skipped = plan.skipped.count
            let changes = plan.moves.map { Saved(target: live[$0.candidate].target, frame: $0.frame) }
            self.applyBatch(changes, recordUndo: true) { success, failed in
                self.lastLayoutResult = "Restored \(success) · skipped \(skipped) · failed \(failed)."
                completion(success > 0 && skipped == 0 && failed == 0)
            }
        }
    }

    private func plan(for layout: SavedWindowLayout, among live: [SavedWindowPlacement]) -> SavedWindowRestorePlan {
        var result = SavedWindowRestorePlan.make(layout.windows, candidates: live,
                                    displayIDs: NSScreen.screens.map { DisplayTopology.identifier($0) ?? "" },
                                    visibleFrames: screens().map { $0.visible })
        result.displaysChanged = layout.changedDisplays(displayFrames)
        return result
    }

    /// D22: what restoring `name` would do now — which windows move where,
    /// which are skipped and why — without moving anything. Nothing is told
    /// while windows are being placed.
    func restorePreview(name: String, _ told: @escaping (SavedWindowRestorePlan?) -> Void) {
        guard let layout = layouts.first(where: { $0.name == name }) else { told(nil); return }
        readPlacements { live in
            guard let live else { told(nil); return }
            told(self.plan(for: layout, among: live.map(\.placement)))
        }
    }

    func undoLastPlacement(completion: @escaping (Bool) -> Void) {
        guard !layoutBusy, moving.isEmpty else { completion(false); return }
        // 9.3.1: with the last placed window closed, Undo had nothing to put
        // back and did nothing. The placement before it is meant then.
        guard let first = history.popLast() else { completion(false); return }
        let previous = history.lastID
        layoutBusy = true
        Task { @MainActor in
            var changes = first
            var candidate = previous
            while let id = candidate, self.history.lastID == id {
                let windows = changes
                let gone = await Task.detached(priority: .userInitiated) {
                    windows.allSatisfy { Self.isGone($0.target) }
                }.value
                guard gone, self.history.lastID == id, let earlier = self.history.popLast() else { break }
                changes = earlier
                candidate = self.history.lastID
            }
            self.applyBatch(changes, recordUndo: false) { success, failed in
                self.lastLayoutResult = "Undo: \(success) restored · \(failed) unavailable."
                completion(success > 0 && failed == 0)
            }
        }
    }

    /// Its app has quit or it was closed. A window whose app only doesn't
    /// answer in time is still there.
    private static func isGone(_ target: Target) -> Bool {
        guard target.isCurrent else { return true }
        AXUIElementSetMessagingTimeout(target.window, patience)
        defer { AXUIElementSetMessagingTimeout(target.window, 0) }
        var role: CFTypeRef?
        return AXUIElementCopyAttributeValue(target.window, kAXRoleAttribute as CFString, &role) == .invalidUIElement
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
                TitleBarWindowSnap.shared.windowWasPutBack(item.target, at: item.frame)
                self.placed(item.target, at: item.frame)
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
              fields[2] as? Bool == false, fields[3] as? Bool == false, fields[4] as? String == kAXStandardWindowSubrole else { return nil }
        return AOMAX.frame(position: fields[0], size: fields[1])
    }

    /// 9.2: the windows of one app one after the other, and the apps side by
    /// side. One that places its windows slowly doesn't hold up the others.
    private func applyBatch(_ changes: [Saved], recordUndo: Bool, completion: @escaping (Int, Int) -> Void) {
        history.invalidate()
        layoutBusy = true
        var before: [Saved] = []; var successes = 0; var failures = 0
        let apps = Self.byApp(changes)
        var working = apps.count
        func finish() {
            if recordUndo { self.history.append(before) }
            self.layoutBusy = false; completion(successes, failures)
        }
        func step(_ items: ArraySlice<Saved>) {
            guard let item = items.first else {
                working -= 1
                if working == 0 { finish() }
                return
            }
            func next(ok: Bool) {
                if ok { successes += 1 } else { failures += 1 }
                DispatchQueue.main.async { step(items.dropFirst()) }
            }
            Task { @MainActor in
                guard let original = await Self.batchFrame(item.target) else { next(ok: false); return }
                let areas = self.screens().map(\.visible)
                guard areas.contains(where: { $0.intersects(item.frame) }) else { next(ok: false); return }
                // A deliberately spanning window is not a snap cell.
                let anchor = areas.first { $0.contains(item.frame) }
                let (ok, landed) = await Self.moveBatchWindow(item, anchor: anchor)
                if let actual = landed {
                    if !WindowGeometry.close(original, actual) { before.append(Saved(target: item.target, frame: original)) }
                    self.placed(item.target, at: actual)
                    // Undo: the title-bar snap still had the place that was undone.
                    if !recordUndo, ok, TitleBarWindowSnap.isOn() {
                        AOMMain.now { TitleBarWindowSnap.shared.windowWasPutBack(item.target, at: actual) }
                    }
                }
                next(ok: ok)
            }
        }
        guard working > 0 else { finish(); return }
        for app in apps { step(app[...]) }
    }

    private static func batchFrame(_ target: Target) async -> CGRect? {
        guard target.isCurrent, AXUIElementSetMessagingTimeout(target.window, patience) == .success else { return nil }
        defer { AXUIElementSetMessagingTimeout(target.window, 0) }
        guard let fields = AOMAX.values(target.window, [kAXPositionAttribute, kAXSizeAttribute, kAXMinimizedAttribute, "AXFullScreen"]),
              fields[2] as? Bool != true, fields[3] as? Bool != true else { return nil }
        return AOMAX.frame(position: fields[0], size: fields[1])
    }

    // layoutBusy excludes interactive moves, and byApp serializes siblings.
    // No shared lease or published state is touched on the worker.
    private static func moveBatchWindow(_ item: Saved, anchor: CGRect?) async -> (Bool, CGRect?) {
        guard let owner = item.target.process, item.target.isCurrent else { return (false, nil) }
        let lease = suspendMode(for: owner)
        defer { restoreMode(lease, for: owner) }
        let ok: Bool = await withCheckedContinuation { continuation in
            performFrame(item.frame, target: item.target, anchor: anchor, batch: true) {
                continuation.resume(returning: $0)
            }
        }
        return (ok, readFrame(item.target, within: patience))
    }

    /// The windows to place, each app's together and in their order.
    static func byApp(_ changes: [Saved]) -> [[Saved]] {
        var order: [pid_t] = [], windows: [pid_t: [Saved]] = [:]
        for change in changes {
            if windows[change.target.pid] == nil { order.append(change.target.pid) }
            windows[change.target.pid, default: []].append(change)
        }
        return order.compactMap { windows[$0] }
    }

    /// How long an app may take to say where its window is. 9.2: placing a
    /// window had macOS's own limit, seconds for each question to an app that
    /// hangs, and AOM stood still for all of them.
    static let patience: Float = 0.5

    func captureTarget(pid: pid_t? = nil) -> Target? {
        guard let pid = pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let process = AOMRunningProcessIdentity.capture(pid),
              let window = AOMAX.focusedWindow(pid: pid, timeout: Self.patience), process.isCurrent else { return nil }
        return Target(window: window, pid: pid, process: process)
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
        guard owner > 0, let process = AOMRunningProcessIdentity.capture(owner) else { return nil }
        let limit = AXDeadline(perRequest: min(timeout, 0.25), budget: budget)
        let top = AOMScreenCoords.primaryHeight
        let app = AOMAX.app(owner)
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
                guard limit.allow(element) else { return (nil, nil) }
                return (AOMAX.string(element, kAXRoleAttribute), nil)
            }
            func text(_ value: AnyObject) -> String? {
                CFGetTypeID(value) == CFStringGetTypeID() ? value as? String : nil
            }
            return (text(list[0]), text(list[1]))
        }
        func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
            guard limit.allow(element) else { return nil }
            return AOMAX.element(element, attribute)
        }
        let buttonSubroles: Set<String> = [kAXCloseButtonSubrole as String, kAXMinimizeButtonSubrole as String,
                                           kAXZoomButtonSubrole as String, kAXFullScreenButtonSubrole as String]
        var chain: [(role: String?, subrole: String?)] = []
        var elements: [AXUIElement] = []
        func found(_ window: AXUIElement, _ pid: pid_t, _ onTitleBar: Bool) -> TitleBarHit? {
            AXUIElementSetMessagingTimeout(window, 0)
            let tabIndex = SwishTabs.tabIndex(chain)
            let tab = tabIndex.map { elements[$0] }
            if let tab { AXUIElementSetMessagingTimeout(tab, 0) }
            let onTabBar = chain.contains { $0.role == "AXTabGroup" } || tab != nil
            guard process.isCurrent, pid == process.pid else { return nil }
            return TitleBarHit(target: Target(window: window, pid: pid, process: process), onTitleBar: onTitleBar, onTabBar: onTabBar, tab: tab)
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
              let process = AOMRunningProcessIdentity.capture(owner),
              bounds.width > 0, bounds.height > 0 else { return nil }
        let limit = AXDeadline(perRequest: 0.25, budget: budget)
        let app = AOMAX.app(owner)
        guard limit.allow(app) else { return nil }
        guard let windows = AOMAX.attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        func axFrame(_ window: AXUIElement) -> CGRect? {
            guard limit.allow(window) else { return nil }
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(window, attributes, [], &values) == .success,
                  let pair = values as? [AnyObject], pair.count == 2 else { return nil }
            return AOMAX.frame(position: pair[0], size: pair[1])
        }
        for window in windows.prefix(64) {
            guard !limit.isSpent else { return nil }
            guard let candidate = axFrame(window),
                  SwishSnap.sameWindow(accessibilityFrame: candidate, windowServerBounds: bounds,
                                       tolerance: tolerance) else { continue }
            // The snap's own size and position writes must not be cut short.
            AXUIElementSetMessagingTimeout(window, 0)
            guard process.isCurrent else { return nil }
            return (Target(window: window, pid: owner, process: process), candidate)
        }
        return nil
    }

    /// Continuous gesture path (window drag layer): writes position and
    /// optionally size in one AX round-trip. AX frames are top-left based.
    func setFrame(_ frame: CGRect, of target: Target) -> Bool {
        guard target.isCurrent else { return false }
        var position = frame.origin
        var size = frame.size
        guard let posValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return false }
        let setResult = AXUIElementSetAttributeValue(target.window, kAXPositionAttribute as CFString, posValue)
        guard target.isCurrent else { return false }
        let sizeResult = AXUIElementSetAttributeValue(target.window, kAXSizeAttribute as CFString, sizeValue)
        return setResult == .success && sizeResult == .success
    }
    /// Asked with whatever answer limit the window element has.
    func frame(of target: Target) -> CGRect? {
        guard target.isCurrent else { return nil }
        return AOMAX.frame(of: target.window)
    }
    /// Asked with a limit of its own. The element goes back to the default
    /// one, so the writes that follow are not cut short.
    func frame(of target: Target, within timeout: Float) -> CGRect? {
        Self.readFrame(target, within: timeout)
    }
    private static func readFrame(_ target: Target, within timeout: Float) -> CGRect? {
        guard target.isCurrent else { return nil }
        AXUIElementSetMessagingTimeout(target.window, timeout)
        defer { AXUIElementSetMessagingTimeout(target.window, 0) }
        return AOMAX.frame(of: target.window)
    }
    func screens() -> [(frame: CGRect, visible: CGRect)] {
        screens(from: NSScreen.screens)
    }
    func screens(from screens: [NSScreen]) -> [(frame: CGRect, visible: CGRect)] {
        let top = screens.first?.frame.maxY ?? 0
        return screens.map { (WindowGeometry.accessibilityFrame($0.frame, primaryTop: top),
                              WindowGeometry.accessibilityFrame($0.visibleFrame, primaryTop: top)) }
    }
    /// The actions on the window under the pointer, as what they do to it.
    static let underPointer: [ActionType: ActionType] = [
        .maximizeWindowUnderCursor: .maximizeWindow, .minimizeWindowUnderCursor: .minimizeWindow,
        .closeWindowUnderCursor: .closeWindow,
    ]

    func execute(_ requested: ActionType, target: Target?, parameters: ActionParameters = ActionParameters(), referenceFrame: CGRect? = nil, completion: @escaping (Bool) -> Void) {
        let type = Self.underPointer[requested] ?? requested
        if type == .undoWindowPlacement { undoLastPlacement(completion: completion); return }
        if type == .saveWindowLayout { saveLayout(name: parameters.windowLayoutName ?? "", completion: completion); return }
        if type == .restoreWindowLayout { restoreLayout(name: parameters.windowLayoutName ?? "", completion: completion); return }
        // 9.6: nothing moves, so there is nothing to undo.
        if let direction = WindowNeighborFocus.directions[type] {
            guard let target = target ?? captureTarget(), let current = frame(of: target, within: Self.patience) else {
                fail("No accessible focused window", completion); return
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { WindowNeighborFocus.focus(direction, from: target, frame: current, completion: completion) }
            }
            return
        }
        let request = history.begin()
        guard !layoutBusy else { completion(false); return }
        // Pointer-follow moves and resizes pick their own window under the cursor.
        if WindowDragMath.verb(for: type) != nil {
            completion(WindowDragController.shared.perform(type, timeout: parameters.windowDragTimeoutSeconds, target: target))
            return
        }
        var chosen = target
        // 9.2: a window of any app. The three that name the window under the
        // cursor took only one of the app in front, which is what they are not for.
        if type != requested || parameters.windowTarget == "underCursor"
            && [.moveResizeWindow, .zoomWindow, .closeWindow, .toggleFullscreenWindow].contains(type) {
            guard let under = captureTarget(atMousePoint: NSEvent.mouseLocation),
                  under.pid != ProcessInfo.processInfo.processIdentifier || NSApp.isActive,
                  !TriggerSuppression.shared.isPaused(forApp: NSRunningApplication(processIdentifier: under.pid)?.bundleIdentifier) else {
                fail("No window under the cursor", completion); return
            }
            chosen = under
        }
        guard let target = chosen ?? captureTarget(), target.isCurrent, let current = frame(of: target, within: Self.patience) else {
            fail("No accessible focused window", completion); return
        }
        guard !moving.contains("\(target.pid):\(CFHash(target.window))") else { completion(false); return }
        if type == .minimizeWindow {
            completion(AXUIElementSetAttributeValue(target.window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success)
            return
        }
        if type == .zoomWindow || type == .closeWindow {
            let attribute = type == .zoomWindow ? kAXZoomButtonAttribute : kAXCloseButtonAttribute
            guard let button = AOMAX.element(target.window, attribute) else {
                fail("The window has no \(type == .zoomWindow ? "zoom" : "close") button", completion); return
            }
            completion(AXUIElementPerformAction(button, kAXPressAction as CFString) == .success)
            return
        }
        if type == .toggleFullscreenWindow {
            let fullscreen = AOMAX.attribute(target.window, "AXFullScreen") as? Bool ?? false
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
            // 9.3.1: at the top edge of a display the pointer has its `maxY`,
            // which `contains` gives to the display above.
            chosenIndex = snapshot.firstIndex { NSMouseInRect(pointer, $0.frame, false) } ?? index
        case "next": chosenIndex = (index + (displays.count > 1 ? 1 : 0)) % displays.count
        default: chosenIndex = index
        }
        let visible = (type == .customSnapWindow || type == .moveResizeWindow) ? displays[chosenIndex].visible : displays[index].visible
        var desired: CGRect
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
            guard let index = savedIndex(target) else {
                fail("No saved frame for this window", completion); return
            }
            desired = saved[index].frame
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
        default: completion(false); return
        }
        // 9.4.1: the Margin of Window Tiling was kept by swipes on a title bar only.
        if Self.keepsMargin(type) { desired = WindowGeometry.inset(desired, margin: TitleBarWindowSnap.margin()) }
        if type != .restoreWindowSize { keepOriginal(of: target, at: current) }
        let undoFrame = referenceFrame ?? current
        // Grid cells anchor inside the display they were computed for; a
        // maximize onto the next display anchors inside that display (its
        // `desired` is exactly that visible area).
        let anchor: CGRect? = Self.anchoredTypes.contains(type) ? visible
            : (type == .moveWindowNextMonitorAndMaximize ? desired : nil)
        applyFrame(desired, target: target, anchorIn: anchor) { success in
            let actual = self.frame(of: target, within: Self.patience)
            if let actual, !WindowGeometry.close(undoFrame, actual) {
                self.history.append([Saved(target: target, frame: undoFrame)],
                                    snap: SnapUndo(request: request, successful: success, interactiveSnap: anchor != nil,
                                                   before: undoFrame, landed: actual))
            }
            self.placed(target, at: actual)
            if success && type == .restoreWindowSize {
                self.saved.removeAll { CFEqual($0.target.window, target.window) && $0.target.pid == target.pid }
            }
            completion(success)
            // 9.4: what may go beside it (Settings › Windows).
            if success, anchor != nil, EverydaySettings.snapAssist, let actual = self.frame(of: target, within: Self.patience) {
                MainActor.assumeIsolated { SnapAssist.shared.landed(target, at: actual) }
            }
        }
    }
    private func savedIndex(_ target: Target) -> Int? {
        saved.firstIndex { $0.target.pid == target.pid && CFEqual($0.target.window, target.window) }
    }

    /// Pure: whether the person gave a window a size of their own since AOM
    /// placed it: neither the one AOM gave it (it was only moved) nor the one
    /// from before (Drag to unsnap gives that back).
    static func hasNewSize(_ current: CGRect, original: CGRect, placed: CGRect?) -> Bool {
        guard let placed else { return false }
        return [original, placed].allSatisfy { abs($0.width - current.width) > 3 || abs($0.height - current.height) > 3 }
    }

    /// Notes where a window is before AOM places it. 9.3.1: the note was made
    /// once and kept, so Restore Window Size gave a window resized since then
    /// the size from hours before. `byHand`: the person asked for this
    /// placement, it doesn't follow a display or a neighbour.
    private func keepOriginal(of target: Target, at current: CGRect, byHand: Bool = true) {
        if let index = savedIndex(target) {
            guard byHand, Self.hasNewSize(current, original: saved[index].frame, placed: saved[index].placed) else { return }
            saved[index].frame = current
            saved[index].placed = nil
            return
        }
        saved.append(Original(target: target, frame: current, placed: nil))
        if saved.count > 100 { saved.removeFirst() }
    }

    private func placed(_ target: Target, at frame: CGRect?) {
        guard let frame, let index = savedIndex(target) else { return }
        saved[index].placed = frame
    }

    struct PlacementLease<Owner: Equatable> {
        let owner: Owner
        private(set) var users = 1
        init(owner: Owner) { self.owner = owner }

        mutating func join(_ other: Owner) -> Bool {
            guard owner == other, users > 0 else { return false }
            users += 1
            return true
        }

        /// nil: stale callback; false: another move still owns the mode;
        /// true: the final owner releases it.
        mutating func leave(_ other: Owner) -> Bool? {
            guard owner == other, users > 0 else { return nil }
            users -= 1
            return users == 0
        }
    }

    private struct EnhancedLease {
        var lease: PlacementLease<AOMRunningProcessIdentity>
        let element: AXUIElement
        let suspended: Bool
    }

    private var enhancedLeases: [pid_t: EnhancedLease] = [:]

    private func suspendEnhanced(for owner: AOMRunningProcessIdentity) {
        if var existing = enhancedLeases[owner.pid], existing.lease.join(owner) {
            enhancedLeases[owner.pid] = existing
            return
        }
        enhancedLeases[owner.pid] = Self.suspendMode(for: owner)
    }

    private static func suspendMode(for owner: AOMRunningProcessIdentity) -> EnhancedLease? {
        guard owner.isCurrent else { return nil }
        let element = AOMAX.app(owner.pid)
        AXUIElementSetMessagingTimeout(element, 1)
        defer { AXUIElementSetMessagingTimeout(element, 0) }
        let key = "AXEnhancedUserInterface" as CFString
        var original: CFTypeRef?
        let enhanced = AXUIElementCopyAttributeValue(element, key, &original) == .success && (original as? Bool) == true
        let suspended = enhanced && owner.isCurrent
            && AXUIElementSetAttributeValue(element, key, kCFBooleanFalse) == .success
        return EnhancedLease(lease: .init(owner: owner), element: element, suspended: suspended)
    }

    private func releaseEnhanced(for owner: AOMRunningProcessIdentity) {
        guard var held = enhancedLeases[owner.pid], let last = held.lease.leave(owner) else { return }
        guard last else { enhancedLeases[owner.pid] = held; return }
        enhancedLeases.removeValue(forKey: owner.pid)
        Self.restoreMode(held, for: owner)
    }

    private static func restoreMode(_ held: EnhancedLease?, for owner: AOMRunningProcessIdentity) {
        guard let held, held.suspended, owner.isCurrent, AXIsProcessTrusted() else { return }
        AXUIElementSetMessagingTimeout(held.element, 1)
        defer { AXUIElementSetMessagingTimeout(held.element, 0) }
        _ = AXUIElementSetAttributeValue(held.element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    private func applyFrame(_ desired: CGRect, target: Target, anchorIn anchor: CGRect? = nil,
                            completion: @escaping (Bool) -> Void) {
        let key = "\(target.pid):\(CFHash(target.window))"
        guard target.isCurrent else { completion(false); return }
        guard moving.insert(key).inserted else { completion(false); return }
        guard let owner = target.process else { moving.remove(key); completion(false); return }
        suspendEnhanced(for: owner)
        let finished = completion
        let completion: (Bool) -> Void = { success in
            self.releaseEnhanced(for: owner)
            self.moving.remove(key)
            finished(success)
        }
        Self.performFrame(desired, target: target, anchor: anchor, batch: false, completion: completion)
    }

    private static func performFrame(_ desired: CGRect, target: Target, anchor: CGRect?, batch: Bool,
                                     completion: @escaping (Bool) -> Void) {
        func fail(_ message: String) {
            GestureLog.shared.logFromAnyThread("Window: \(message)", level: .error); completion(false)
        }
        var position = desired.origin; var size = desired.size
        guard let p = AXValueCreate(.cgPoint, &position), let s = AXValueCreate(.cgSize, &size) else { completion(false); return }
        // Some apps animate AX changes. A second write interrupts that animation
        // at an intermediate frame, so wait for each stage to finish first.
        // Destination constraints can reject the first size on the source screen;
        // resizing again after moving handles displays with different dimensions.
        func mayContinue() -> Bool { target.isCurrent }
        func write(_ attribute: String, _ value: AXValue) -> Bool {
            guard mayContinue() else { return false }
            if batch { AXUIElementSetMessagingTimeout(target.window, 1) }
            defer { if batch { AXUIElementSetMessagingTimeout(target.window, 0) } }
            return AXUIElementSetAttributeValue(target.window, attribute as CFString, value) == .success
        }
        func settle(_ attribute: String, toward goal: CGRect, then next: @escaping () -> Void) {
            var last: CGRect?
            var stable = 0
            var misses = 0
            func poll(_ count: Int) {
                guard mayContinue() else { completion(false); return }
                guard let actual = readFrame(target, within: patience) else {
                    // An app laying out its new size may be late to answer; a
                    // window that is gone stays gone.
                    misses += 1
                    guard misses < 4 else { fail("Window closed during move"); return }
                    schedule(count + 1)
                    return
                }
                if let last, WindowGeometry.close(last, actual) { stable += 1 } else { stable = 0 }
                last = actual
                let reached = attribute == kAXSizeAttribute
                    ? abs(actual.width - goal.width) <= 3 && abs(actual.height - goal.height) <= 3
                    : abs(actual.minX - goal.minX) <= 3 && abs(actual.minY - goal.minY) <= 3
                if (reached && stable >= 1) || (count >= 7 && stable >= 3) || count >= 24 {
                    next()
                } else {
                    schedule(count + 1)
                }
            }
            func schedule(_ count: Int) {
                let queue: DispatchQueue = batch ? .global(qos: .userInitiated) : .main
                queue.asyncAfter(deadline: .now() + 0.05, execute: DispatchWorkItem { poll(count) })
            }
            schedule(0)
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
                fail("Window refused its anchored position"); return
            }
            settle(kAXPositionAttribute, toward: anchored) {
                guard let settled = readFrame(target, within: patience),
                      abs(settled.minX - anchored.minX) <= 3, abs(settled.minY - anchored.minY) <= 3 else {
                    fail("Window did not reach its anchored frame"); return
                }
                completion(true)
            }
        }
        let stages: [(String, AXValue)] = [(kAXSizeAttribute, s), (kAXPositionAttribute, p),
                                          (kAXSizeAttribute, s), (kAXPositionAttribute, p)]
        func apply(_ index: Int) {
            guard mayContinue() else { completion(false); return }
            if index == stages.count {
                guard let actual = readFrame(target, within: patience) else {
                    fail("Window closed during move"); return
                }
                if WindowGeometry.close(actual, desired) { completion(true); return }
                if let anchor, abs(actual.width - desired.width) > 3 || abs(actual.height - desired.height) > 3 {
                    anchorToSnappedEdge(actual, in: anchor); return
                }
                fail("Window did not reach requested frame (app size limits or fullscreen)")
                return
            }
            let (attribute, value) = stages[index]
            guard write(attribute, value) else { fail("Window refused size or position"); return }
            settle(attribute, toward: desired) { apply(index + 1) }
        }
        // Swish's own commit is immediate: size → position → size in one go,
        // read back at once (FUN_1000329c8). Most apps apply AX writes
        // synchronously, so the window lands in one run-loop turn instead of
        // after four 50 ms settle polls (3.3.2: the gesture felt slow; 9.2: so
        // did every shortcut, menu command, drop on a zone and saved layout,
        // 0.4 s for each window). Only an app whose frame does not read back
        // as written (it animates, or is still moving) falls through to the
        // staged, polled path.
        _ = write(kAXSizeAttribute, s)
        _ = write(kAXPositionAttribute, p)
        let acceptedSize = write(kAXSizeAttribute, s)
        if let actual = readFrame(target, within: patience) {
            if WindowGeometry.close(actual, desired) { completion(true); return }
            // In a batch, allow an animated resize to settle before assuming a size limit.
            if !batch || !acceptedSize, let anchor, abs(actual.width - desired.width) > 3 || abs(actual.height - desired.height) > 3 {
                let anchored = WindowGeometry.anchoredFrame(desired: desired, actualSize: actual.size, visible: anchor)
                var origin = anchored.origin
                if let value = AXValueCreate(.cgPoint, &origin), write(kAXPositionAttribute, value),
                   let settled = readFrame(target, within: patience),
                   abs(settled.minX - anchored.minX) <= 3, abs(settled.minY - anchored.minY) <= 3,
                   abs(settled.width - actual.width) <= 3, abs(settled.height - actual.height) <= 3 {
                    completion(true); return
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

    /// Pure: whether a command puts the window into a cell with the Margin kept
    /// round it. A zone somebody drew is taken as it was drawn.
    nonisolated static func keepsMargin(_ type: ActionType) -> Bool {
        type == .moveWindowNextMonitorAndMaximize || type != .customSnapWindow && anchoredTypes.contains(type)
    }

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
        guard !layoutBusy, let current = frame(of: target, within: Self.patience),
              !moving.contains("\(target.pid):\(CFHash(target.window))") else { completion(nil); return }
        if visible != nil { keepOriginal(of: target, at: current, byHand: interactiveSnap) }
        applyFrame(desired, target: target, anchorIn: visible) { success in
            let actual = self.frame(of: target, within: Self.patience)
            self.placed(target, at: actual)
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
