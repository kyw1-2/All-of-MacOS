import AOMCore
import AppKit
import Combine
import ScreenCaptureKit

/// Live pinning inspired by Topit's public behavior, implemented for AOM's
/// window targets, permissions, menus and automation lifecycle. See docs/window-pinning.md.
@MainActor
final class WindowPinningService: NSObject, ObservableObject {
    static let shared = WindowPinningService()
    @Published private(set) var pins: [LivePinnedWindow] = []
    @Published private(set) var isChoosingWindow = false
    @Published private(set) var lastError: String?
    @Published var options: WindowPinningOptions {
        didSet {
            if let data = try? JSONEncoder().encode(options) { defaults.set(data, forKey: WindowPinningOptions.defaultsKey) }
            for pin in pins where options.excludedBundleIDs.contains(pin.bundleID) { unpin(pin.id) }
            snapshotPoller.invalidate()
            tick()
        }
    }
    private let defaults: UserDefaults
    private var timer: Timer?
    /// When the windows were last looked at, and whether another look is due.
    private var lastLook: TimeInterval = 0
    private var lookIsDue = false
    private let snapshotPoller = WindowPinSnapshotPoller<WindowPinSnapshot>()
    private var observers: [NSObjectProtocol] = []
    private var activePinID: CGWindowID?
    /// 7.42.3: the app in front before the cursor's hover brought a pin's app
    /// forward, and when; given back when the cursor leaves without a click
    /// or a key inside the pin.
    private var hoverReturn: (app: NSRunningApplication, pinID: CGWindowID, since: TimeInterval)?
    /// Monotonic (`systemUptime`): a wall-clock change must not move these deadlines.
    private var activationDeadline: TimeInterval = 0
    private var pendingIDs = Set<CGWindowID>()
    private var epoch = 0
    private var sleeping = false
    private var trustedWhileWaiting: Bool?
    private var screenUse: AnyCancellable?
    private var spaceTransitionUntil: TimeInterval = 0
    private var selection: SelectionOverlayController?

    nonisolated static let actionTypes: Set<ActionType> = [.showPinnedWindowPicker, .selectWindowToPin,
                                              .togglePinFrontWindow, .togglePinWindowUnderCursor, .unpinAllWindows]

    override private init() {
        defaults = (PresetManager.isRunningTests || PresetManager.isUIPreview)
            ? UserDefaults(suiteName: "AOMWindowPinning-Isolated-\(UUID().uuidString)")! : .standard
        if let data = defaults.data(forKey: WindowPinningOptions.defaultsKey),
           let saved = try? JSONDecoder().decode(WindowPinningOptions.self, from: data) { options = saved }
        else { options = WindowPinningOptions() }
        super.init()
    }

    func perform(_ type: ActionType, target: WindowManager.Target? = nil,
                 isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void = { _ in }) {
        guard !isCancelled() else { completion(false); return }
        if type == .unpinAllWindows { unpinAll(); completion(true); return }
        if type == .showPinnedWindowPicker { chooseWindow(isCancelled: isCancelled, completion: completion); return }
        if type == .selectWindowToPin { selectWindow(isCancelled: isCancelled, completion: completion); return }
        lastError = nil
        let captured: WindowManager.Target?
        if type == .togglePinWindowUnderCursor {
            // The overlay belongs to AOM; resolve it before AX hit testing.
            if let pin = pins.reversed().first(where: { $0.frame.contains(NSEvent.mouseLocation) && ($0.panel.isVisible || $0.controls.isVisible) }) {
                unpin(pin.id); completion(true); return
            }
            captured = WindowManager.shared.captureTarget(atMousePoint: NSEvent.mouseLocation)
        } else { captured = target ?? WindowManager.shared.captureTarget() }
        guard let captured, captured.pid != ProcessInfo.processInfo.processIdentifier else {
            report("Choose another application's window to pin."); completion(false); return
        }
        if let existing = pins.first(where: { $0.target.pid == captured.pid && CFEqual($0.target.window, captured.window) }) {
            unpin(existing.id); completion(true); return
        }
        let requestEpoch = epoch
        Task {
            do {
                let windows = try await availableWindows()
                guard epoch == requestEpoch, !isCancelled() else { completion(false); return }
                let matched = await Self.readForPin { Self.matchingWindow(for: captured, in: windows, limit: $0) }
                guard epoch == requestEpoch, !isCancelled() else { completion(false); return }
                guard let window = matched else {
                    throw PinError.message("The window is unavailable or excluded. Try Choose Window instead.")
                }
                let result = try await pin(window, target: captured, isCancelled: isCancelled)
                completion(result)
            } catch { report(error); completion(false) }
        }
    }

    func availableWindows() async throws -> [SCWindow] {
        try requirePermissions()
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        return content.windows.filter {
            options.allows(bundleID: $0.owningApplication?.bundleIdentifier ?? "", title: $0.title ?? "",
                           ownPID: ProcessInfo.processInfo.processIdentifier, pid: $0.owningApplication?.processID ?? 0,
                           layer: $0.windowLayer, frame: $0.frame)
        }.sorted {
            let a = "\($0.owningApplication?.applicationName ?? "") \($0.title ?? "")"
            let b = "\($1.owningApplication?.applicationName ?? "") \($1.title ?? "")"
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    func chooseWindow(isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void = { _ in }) {
        guard !isChoosingWindow else { completion(false); return }
        isChoosingWindow = true
        // 9.3.1: why the try before failed stayed under the buttons, also when
        // this one was only cancelled.
        lastError = nil
        let requestEpoch = epoch
        Task {
            defer { isChoosingWindow = false }
            do {
                let windows = try await availableWindows().filter { window in !pins.contains { $0.id == window.windowID } }
                guard epoch == requestEpoch, !isCancelled() else { completion(false); return }
                guard !windows.isEmpty else { throw PinError.message("No unpinned windows are available. Check the app filter or open a window.") }
                guard let selected = await WindowPickerController.present(windows: windows, title: "Pin Window", actionLabel: "Pin", showsThumbnails: true),
                      epoch == requestEpoch, !isCancelled() else { completion(false); return }
                completion(try await pin(selected, isCancelled: isCancelled))
            } catch { report(error); completion(false) }
        }
    }

    func selectWindow(isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void = { _ in }) {
        guard !SelectionOverlayController.isActive, !isChoosingWindow else { completion(false); return }
        lastError = nil
        do { try requirePermissions() } catch { report(error); completion(false); return }
        isChoosingWindow = true
        let requestEpoch = epoch
        let overlay = SelectionOverlayController(startInWindowMode: true, picksParts: false) { [weak self] rect in
            guard let self else { completion(false); return }
            let selected = self.selection?.selectedMode == .window ? self.selection?.selectedWindow : nil
            self.selection = nil
            self.isChoosingWindow = false
            guard rect != nil, let selected, self.epoch == requestEpoch, !isCancelled() else { completion(false); return }
            if self.pins.contains(where: { selected.matches(windowID: $0.id, ownerPID: $0.target.pid) }) {
                self.unpin(selected.windowID); completion(true); return
            }
            Task {
                do {
                    let windows = try await self.availableWindows()
                    guard self.epoch == requestEpoch, !isCancelled() else { completion(false); return }
                    guard let window = windows.first(where: {
                        selected.matches(windowID: $0.windowID, ownerPID: $0.owningApplication?.processID)
                    }) else {
                        throw PinError.message("That window is unavailable or excluded.")
                    }
                    completion(try await self.pin(window, isCancelled: isCancelled))
                } catch { self.report(error); completion(false) }
            }
        }
        selection = overlay
        overlay.present()
    }

    @discardableResult
    func pin(_ window: SCWindow, target: WindowManager.Target? = nil,
             isCancelled: @escaping () -> Bool = { false }) async throws -> Bool {
        try requirePermissions()
        guard options.allows(bundleID: window.owningApplication?.bundleIdentifier ?? "", title: window.title ?? "",
                             ownPID: ProcessInfo.processInfo.processIdentifier, pid: window.owningApplication?.processID ?? 0,
                             layer: window.windowLayer, frame: window.frame) else { return false }
        guard !isCancelled(), !pins.contains(where: { $0.id == window.windowID }),
              pendingIDs.insert(window.windowID).inserted else { return false }
        defer { pendingIDs.remove(window.windowID) }
        let requestEpoch = epoch
        var resolvedTarget = target
        // AX can lag ScreenCaptureKit when an app has just opened a window.
        for attempt in 0...3 where resolvedTarget == nil {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(80)) }
            guard epoch == requestEpoch, !isCancelled() else { return false }
            resolvedTarget = await Self.readForPin { Self.accessibilityTarget(for: window, limit: $0) }
            guard epoch == requestEpoch, !isCancelled(), !ScreenLock.isLocked else { return false }
        }
        guard let target = resolvedTarget,
              target.pid != ProcessInfo.processInfo.processIdentifier else {
            throw PinError.message("This window does not expose an unambiguous Accessibility window for interaction.")
        }
        guard AOMScreenUse.shared.isInUse, !ScreenLock.isLocked else { return false }
        AXUIElementSetMessagingTimeout(target.window, 0.05)
        let pin = LivePinnedWindow(window: window, target: target)
        pin.capture.onFailure = { [weak self, weak pin] error in
            guard let self, let pin else { return }
            self.unpin(pin.id)
            self.report(error)
        }
        snapshotPoller.invalidate()
        pin.news = WindowNews(of: target.window, pid: target.pid) { [weak self] in self?.look() }
        pins.append(pin)
        lastError = nil
        startMonitoring()
        let frame = pin.frame
        // Start without activating another app or changing the source window.
        pin.update(frame: frame, options: options, visible: true, interacting: false, ducked: false)
        do { try await pin.capture.waitForStart() }
        catch { unpin(pin.id); throw error }
        guard !isCancelled(), !pin.isClosed else { unpin(pin.id); return false }
        return true
    }

    func unpin(_ id: CGWindowID) {
        guard let pin = pins.first(where: { $0.id == id }) else { return }
        if !pin.restoreSource(defaults: defaults), NSRunningApplication(processIdentifier: pin.target.pid)?.isTerminated == false {
            report("The source window could not be restored. AOM will retry recovery on its next launch.")
        }
        snapshotPoller.invalidate()
        pin.close()
        pins.removeAll { $0.id == id }
        if activePinID == id { activePinID = nil }
        if pins.isEmpty { stopMonitoring() }
    }

    func unpinAll() {
        epoch += 1
        for pin in pins { unpin(pin.id) }
        activePinID = nil
        stopMonitoring()
        if let selection, SelectionOverlayController.activeController === selection { SelectionOverlayController.cancelActive() }
    }

    /// 7.42.3: an AOM overlay that takes typing is on screen.
    static var overlayHoldsKeys: Bool { AOMOverlayCoordinator.shared.activeSurface != nil }

    func activate(_ pin: LivePinnedWindow, byHover: Bool = false) {
        guard !pin.isClosed, !pin.isPaused, AXIsProcessTrusted(), !ScreenLock.isLocked else { return }
        let before = NSWorkspace.shared.frontmostApplication
        guard let app = NSRunningApplication(processIdentifier: pin.target.pid), !app.isTerminated else { unpin(pin.id); return }
        snapshotPoller.invalidate()
        guard pin.restoreSource(defaults: defaults) else { report("The source window could not be restored."); return }
        // Deliver subsequent input to the real window; never synthesize clicks.
        _ = AXUIElementSetAttributeValue(pin.target.window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        // ignoringOtherApps has no effect since macOS 14 (deprecated).
        let activated = app.activate(options: [])
        _ = AXUIElementSetAttributeValue(pin.target.window, kAXMainAttribute as CFString, kCFBooleanTrue)
        let raised = AXUIElementPerformAction(pin.target.window, kAXRaiseAction as CFString) == .success
        guard raised, activated else {
            report("The source window could not be activated."); return
        }
        activePinID = pin.id
        setPace()
        activationDeadline = ProcessInfo.processInfo.systemUptime + 0.5
        if byHover, let before, before.processIdentifier != pin.target.pid,
           before.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            hoverReturn = (before, pin.id, ProcessInfo.processInfo.systemUptime)
        } else { hoverReturn = nil }
        pin.wasMouseInside = true
        pin.update(frame: pin.frame, options: options, visible: true, interacting: true, ducked: false)
        tick()
    }

    /// Pure: a hover that brought a pin's app forward is given back when no
    /// click or key came since — the cursor only passed over the pin.
    nonisolated static func returnsFocus(secondsSinceHover: TimeInterval, secondsSinceClick: TimeInterval,
                                         secondsSinceKey: TimeInterval) -> Bool {
        secondsSinceClick > secondsSinceHover && secondsSinceKey > secondsSinceHover
    }

    /// 7.42.3: the cursor crossed the pinned KakaoTalk on its way to the
    /// browser, KakaoTalk stayed in front, and the mouse's Back (⌘[) and the
    /// launcher's typing went to it.
    private func returnFocusAfterHover(from pin: LivePinnedWindow) {
        guard let hover = hoverReturn, hover.pinID == pin.id else { return }
        hoverReturn = nil
        // The launcher has the keys now: another app coming forward would close it.
        guard !Self.overlayHoldsKeys else { return }
        let since = ProcessInfo.processInfo.systemUptime - hover.since
        func idle(_ type: CGEventType) -> TimeInterval { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) }
        guard Self.returnsFocus(secondsSinceHover: since,
                                secondsSinceClick: min(idle(.leftMouseDown), idle(.rightMouseDown), idle(.otherMouseDown)),
                                secondsSinceKey: idle(.keyDown)),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pin.target.pid,
              !hover.app.isTerminated else { return }
        _ = hover.app.activate(options: [])
    }

    func togglePause(_ pin: LivePinnedWindow) {
        snapshotPoller.invalidate()
        pin.isPaused.toggle()
        if activePinID == pin.id { activePinID = nil }
        if pin.isPaused {
            _ = pin.restoreSource(defaults: defaults)
            pin.update(frame: pin.frame, options: options, visible: pin.controls.isVisible, interacting: false, ducked: false)
        }
        tick()
    }

    func setOpacity(_ value: Double, for pin: LivePinnedWindow) {
        guard value.isFinite else { return }
        snapshotPoller.invalidate()
        pin.opacity = min(1, max(0.2, value))
        tick()
    }

    func closeSource(_ pin: LivePinnedWindow) {
        snapshotPoller.invalidate()
        guard pin.restoreSource(defaults: defaults) else { report("The source window could not be restored."); return }
        _ = NSRunningApplication(processIdentifier: pin.target.pid)?.activate(options: [])
        _ = AXUIElementPerformAction(pin.target.window, kAXRaiseAction as CFString)
        guard let close = AOMAX.element(pin.target.window, kAXCloseButtonAttribute),
              AXUIElementPerformAction(close, kAXPressAction as CFString) == .success else {
            report("The source window could not be closed."); return
        }
        unpin(pin.id)
    }

    private func requirePermissions() throws {
        guard !ScreenLock.isLocked else { throw PinError.message("Unlock your Mac before pinning a window.") }
        guard AXIsProcessTrusted() else {
            throw PinError.message("Enable Accessibility for All of MacOS in System Settings → Privacy & Security.")
        }
        // Recovers a previous interrupted translucent session after permission
        // was granted late. Active pins are not recovery candidates.
        if pins.isEmpty { WindowPinRestoration.recover(defaults: defaults) }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw PinError.message("Enable Screen Recording for All of MacOS in System Settings → Privacy & Security.")
        }
    }

    /// The app can stall after listing its windows. Bound the whole walk,
    /// not just each reply, and never block the main thread waiting for it.
    static func readForPin<T>(_ read: @escaping @Sendable (AXDeadline) -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: read(AXDeadline(budget: 0.75)))
            }
        }
    }

    /// Public AX has no universal window-ID attribute. Require a unique frame /
    /// title match; identical overlapping windows are rejected rather than guessed.
    private nonisolated static func accessibilityTarget(for window: SCWindow, limit: AXDeadline) -> WindowManager.Target? {
        guard let pid = window.owningApplication?.processID else { return nil }
        let app = AOMAX.app(pid)
        guard limit.allow(app), let windows = AOMAX.attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        let found = matchForPin(windows, frame: window.frame, title: window.title, limit: limit) { element in
            guard limit.allow(element) else { return nil }
            return AOMAX.windowFacts(element)
        }
        return found.map { WindowManager.Target(window: $0, pid: pid) }
    }

    nonisolated static func matchForPin<T>(_ windows: [T], frame: CGRect, title: String?, limit: AXDeadline,
                                           read: (T) -> AOMAX.WindowFacts?) -> T? {
        var matches: [T] = [], titled: [T] = []
        for element in windows {
            guard !limit.isSpent else { return nil } // a partial list cannot prove uniqueness
            guard let facts = read(element), !facts.isMinimized else { continue }
            if let actual = facts.frame, WindowGeometry.close(actual, frame) { matches.append(element) }
            if !facts.title.isEmpty, facts.title == title { titled.append(element) }
        }
        // A freshly shown or moved window may have changed frame since the SC
        // snapshot. A unique nonempty title in the same PID is also a valid match.
        let candidates = matches.count == 1 ? matches : titled
        guard candidates.count == 1, !limit.isSpent else { return nil }
        return candidates[0]
    }

    private nonisolated static func matchingWindow(for target: WindowManager.Target, in windows: [SCWindow], limit: AXDeadline) -> SCWindow? {
        guard limit.allow(target.window) else { return nil }
        defer { AXUIElementSetMessagingTimeout(target.window, 0) }
        guard let facts = AOMAX.windowFacts(target.window), !facts.isMinimized, let frame = facts.frame else { return nil }
        let matches = windows.filter { $0.owningApplication?.processID == target.pid && WindowGeometry.close($0.frame, frame) }
        if matches.count == 1 { return matches[0] }
        guard !facts.title.isEmpty else { return nil }
        let titled = matches.filter { $0.title == facts.title }
        return titled.count == 1 ? titled[0] : nil
    }

    /// How often the pinned windows are looked at without anything having been
    /// said. 9.2 (re-review 09-7): that was 6.7 times a second for as long as
    /// there was a pin. Now each window's app tells of its changes and the
    /// pin's own panel of the pointer; the pointer leaving a window that is
    /// worked in is all that needs a quick look.
    nonisolated static func pace(isWorkedIn: Bool, appsTell: Bool, waitingForPermission: Bool = false) -> TimeInterval {
        if waitingForPermission { return 2 }
        return isWorkedIn ? 0.15 : appsTell ? 1 : 0.4
    }

    private func setPace() {
        guard !pins.isEmpty, !sleeping else { return }
        let pace = Self.pace(isWorkedIn: activePinID != nil, appsTell: pins.allSatisfy { $0.news?.tellsOfMoves == true },
                             waitingForPermission: trustedWhileWaiting != nil)
        guard timer?.timeInterval != pace else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: pace, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
        timer.tolerance = pace / 5
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func beat() {
        // Opt-in Points of Interest show timer wakes separately from AX/window
        // reads. Keep the pointer-exit latency until measurements justify a change.
        let trace = AOMPerformance.begin("WindowPin.beat")
        defer { AOMPerformance.end("WindowPin.beat", trace) }
        if let active = pins.first(where: { $0.id == activePinID }), active.news?.tellsOfMoves == true,
           active.frame.contains(NSEvent.mouseLocation),
           ProcessInfo.processInfo.systemUptime - lastLook < Self.pace(isWorkedIn: false, appsTell: true) { return }
        tick()
    }

    /// Something was said to have changed: much of it at once is one look.
    private func look(after delay: TimeInterval = 0.05) {
        guard !sleeping, !lookIsDue, !pins.isEmpty else { return }
        lookIsDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                self?.lookIsDue = false
                self?.tick()
            }
        }
    }

    /// A pointer that only crosses the pin is gone again a moment later.
    func pointerCame(_ inside: Bool, to pin: LivePinnedWindow) {
        if inside {
            if options.activation == .hover { look(after: 0.1) }
        } else if !pin.frame.contains(NSEvent.mouseLocation) { pin.wasMouseInside = false }
    }

    private func startMonitoring() {
        setPace()
        look()
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        screenUse = AOMScreenUse.shared.$isInUse.sink { [weak self] inUse in
            guard let self, self.sleeping == inUse else { return }
            self.sleeping = !inUse
            if inUse { self.setPace(); self.tick(); return }
            self.activePinID = nil
            self.hoverReturn = nil
            self.timer?.invalidate(); self.timer = nil
            self.snapshotPoller.invalidate()
            self.hidePins()
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated {
                    guard let self, self.activePinID != nil || self.pins.contains(where: { $0.target.pid == app }) else { return }
                    self.look()
                }
            })
        }
        for (source, name) in [(center, NSWorkspace.activeSpaceDidChangeNotification),
                               (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)] {
            observers.append(source.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.activePinID = nil
                    self.hoverReturn = nil
                    self.spaceTransitionUntil = ProcessInfo.processInfo.systemUptime + 0.5
                    self.tick()
                    self.look(after: 0.52)
                }
            })
        }
    }

    private func stopMonitoring() {
        screenUse = nil
        snapshotPoller.invalidate()
        timer?.invalidate(); timer = nil
        observers.forEach {
            NSWorkspace.shared.notificationCenter.removeObserver($0)
            NotificationCenter.default.removeObserver($0)
        }
        observers.removeAll()
        sleeping = false
        trustedWhileWaiting = nil
    }

    private func tick() {
        let trace = AOMPerformance.begin("WindowPin.tick")
        defer { AOMPerformance.end("WindowPin.tick", trace) }
        guard !pins.isEmpty, !sleeping else { return }
        guard ProcessInfo.processInfo.systemUptime >= spaceTransitionUntil else {
            snapshotPoller.invalidate()
            hidePins()
            return
        }
        let ids = Set(pins.map(\.id))
        // 7.27: the minimized and full-screen states are read with the window
        // list, off main (two Accessibility calls per pin, 6.7 times a second,
        // stalled the UI behind a slow app).
        let elements = Dictionary(pins.map { ($0.id, $0.target.window) }, uniquingKeysWith: { first, _ in first })
        // So is the window that has the keys, while a pin is worked in (9.2).
        let app = pins.first(where: { $0.id == activePinID })?.target.pid
        let isAsked = snapshotPoller.request(read: {
            let trace = AOMPerformance.begin("WindowPin.snapshot")
            defer { AOMPerformance.end("WindowPin.snapshot", trace) }
            return WindowPinSnapshot.read(ids, elements: elements, focusIn: app)
        }) { [weak self] snapshot in
            guard let self, !self.pins.isEmpty, !self.sleeping, ProcessInfo.processInfo.systemUptime >= self.spaceTransitionUntil else { return }
            self.apply(snapshot)
        }
        // The answer on its way can be from before this change.
        if !isAsked { look() }
    }

    private func hidePins() {
        let trusted = AXIsProcessTrusted()
        for pin in pins {
            if trusted { _ = pin.restoreSource(defaults: defaults) }
            pin.update(frame: pin.frame, options: options, visible: false, interacting: false, ducked: false)
        }
    }

    private func apply(_ snapshot: WindowPinSnapshot) {
        lastLook = ProcessInfo.processInfo.systemUptime
        defer { setPace() }
        let trusted = AXIsProcessTrusted()
        guard !snapshot.denied, trusted else {
            if trustedWhileWaiting != trusted {
                trustedWhileWaiting = trusted
                activePinID = nil
                hoverReturn = nil
                hidePins()
            }
            return
        }
        trustedWhileWaiting = nil
        guard snapshot.available else { hidePins(); return }
        let byID = snapshot.windows
        let mouse = NSEvent.mouseLocation
        if let active = pins.first(where: { $0.id == activePinID }) {
            let pointerInside = active.frame.contains(mouse)
            let expired = ProcessInfo.processInfo.systemUptime > activationDeadline
            let lostFocus = pointerInside && expired && (
                NSWorkspace.shared.frontmostApplication?.processIdentifier != active.target.pid ||
                (snapshot.focused.map { !CFEqual($0, active.target.window) } ?? false))
            if !pointerInside || lostFocus {
                activePinID = nil
                if !pointerInside { returnFocusAfterHover(from: active) }
            }
        }
        let activeFrame = pins.first(where: { $0.id == activePinID })?.frame
        let overlayHoldsKeys = Self.overlayHoldsKeys
        for pin in pins {
            guard let item = byID[pin.id], item.pid == pin.target.pid,
                  let app = NSRunningApplication(processIdentifier: pin.target.pid), !app.isTerminated else { unpin(pin.id); continue }
            let cgFrame = item.frame
            if let parked = pin.parkedFrame, !WindowGeometry.close(parked, cgFrame) { pin.sourceMoved(defaults: defaults) }
            let frame = pin.parkedFrame == nil
                ? WindowPinningGeometry.appKitFrame(cgFrame, primaryTop: NSScreen.screens.first?.frame.maxY ?? 0) : pin.frame
            let visible = !app.isHidden && !item.minimized && !item.fullscreen &&
                (item.onScreen || pin.parkedFrame != nil) &&
                NSScreen.screens.contains { $0.frame.intersects(frame) } && frame.width > 0 && frame.height > 0
            let inside = frame.contains(mouse)
            let ducked = pin.id != activePinID && WindowPinningGeometry.shouldDuck(frame, activeFrame: activeFrame, enabled: options.duckOverlappingWindows)
            // 7.42.3: while the launcher, the menu bar panel or another AOM
            // overlay holds the keyboard, passing over a pin doesn't bring
            // its app forward — the typing went to the pinned KakaoTalk
            // instead of the launcher above it.
            let shouldActivate = visible && !overlayHoldsKeys && !pin.isPaused && !ducked && !isChoosingWindow && !SelectionOverlayController.isActive &&
                options.activation == .hover && inside && !pin.wasMouseInside && !pin.controls.frame.contains(mouse) &&
                NSEvent.pressedMouseButtons == 0
            pin.wasMouseInside = inside
            if pin.opacity < 1, visible, !pin.isPaused, pin.id != activePinID, !ducked {
                if !pin.parkSource(defaults: defaults) {
                    pin.opacity = 1
                    report("This app cannot move its window off screen for transparency. The pin remains opaque.")
                }
            } else { _ = pin.restoreSource(defaults: defaults) }
            pin.update(frame: frame, options: options, visible: visible, interacting: pin.id == activePinID, ducked: ducked)
            if shouldActivate { activate(pin, byHover: true); return }
        }
    }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        report(error.localizedDescription)
    }
    private func report(_ message: String) {
        lastError = message
        GestureHUD.shared.show(title: "Window Pinning", detail: message)
    }

    enum PinError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
    }
}

extension WindowPinningService {
    func statusMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Always on Top", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "pin", accessibilityDescription: nil)
        let menu = NSMenu(title: item.title)
        for (title, selector) in [("Choose Window…", #selector(chooseFromMenu)),
                                  ("Select Window on Screen…", #selector(selectFromMenu)),
                                  ("Pin / Unpin Front Window", #selector(toggleFrontFromMenu))] {
            let entry = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
        }
        if !pins.isEmpty {
            menu.addItem(.separator())
            for pin in pins {
                let entry = NSMenuItem(title: "\(pin.appName) — \(pin.title)", action: nil, keyEquivalent: "")
                entry.submenu = self.menu(for: pin)
                menu.addItem(entry)
            }
            menu.addItem(.separator())
            let all = NSMenuItem(title: "Unpin All Windows", action: #selector(unpinAllFromMenu), keyEquivalent: "")
            all.target = self; menu.addItem(all)
        }
        item.submenu = menu
        return item
    }

    func menu(for pin: LivePinnedWindow) -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ selector: Selector, tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self; item.representedObject = NSNumber(value: pin.id); item.tag = tag
            return item
        }
        menu.addItem(item("Unpin", #selector(unpinFromMenu(_:))))
        menu.addItem(item(pin.isPaused ? "Resume" : "Pause", #selector(pauseFromMenu(_:))))
        let opacity = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for percent in [100, 80, 60, 40, 20] {
            let value = item("\(percent)%", #selector(opacityFromMenu(_:)), tag: percent)
            value.state = Int((pin.opacity * 100).rounded()) == percent ? .on : .off
            submenu.addItem(value)
        }
        opacity.submenu = submenu; menu.addItem(opacity)
        menu.addItem(.separator())
        menu.addItem(item("Close Source Window", #selector(closeFromMenu(_:))))
        return menu
    }
    private func pin(from item: NSMenuItem) -> LivePinnedWindow? {
        guard let id = (item.representedObject as? NSNumber)?.uint32Value else { return nil }
        return pins.first { $0.id == id }
    }
    @objc private func chooseFromMenu() { chooseWindow() }
    @objc private func selectFromMenu() { selectWindow() }
    @objc private func toggleFrontFromMenu() { perform(.togglePinFrontWindow) }
    @objc private func unpinAllFromMenu() { unpinAll() }
    @objc private func unpinFromMenu(_ item: NSMenuItem) { if let pin = pin(from: item) { unpin(pin.id) } }
    @objc private func pauseFromMenu(_ item: NSMenuItem) { if let pin = pin(from: item) { togglePause(pin) } }
    @objc private func opacityFromMenu(_ item: NSMenuItem) { if let pin = pin(from: item) { setOpacity(Double(item.tag) / 100, for: pin) } }
    @objc private func closeFromMenu(_ item: NSMenuItem) { if let pin = pin(from: item) { closeSource(pin) } }
}

/// One blocking WindowServer read at a time, away from event delivery.
/// Invalidating keeps the in-flight slot occupied until its read finishes, but
/// prevents a late result from reviving a removed, paused or repositioned pin.
@MainActor
final class WindowPinSnapshotPoller<Value: Sendable> {
    private(set) var inFlight = false
    private var generation: UInt64 = 0

    func invalidate() { generation &+= 1 }

    @discardableResult
    func request(read: @escaping @Sendable () -> Value,
                 apply: @escaping (Value) -> Void) -> Bool {
        guard !inFlight else { return false }
        inFlight = true
        let requestedGeneration = generation
        Task { [weak self] in
            let value = await Task.detached(priority: .utility, operation: read).value
            guard let self else { return }
            self.inFlight = false
            guard self.generation == requestedGeneration else { return }
            apply(value)
        }
        return true
    }
}

private struct WindowPinSnapshot: @unchecked Sendable {
    struct Window: @unchecked Sendable {
        let pid: pid_t
        let frame: CGRect
        let onScreen: Bool
        var minimized = false
        var fullscreen = false
    }
    let available: Bool
    let windows: [CGWindowID: Window]
    var denied = false
    /// The window with the keys in the app asked about; nil when the app didn't say.
    var focused: AXUIElement?

    static func read(_ ids: Set<CGWindowID>, elements: [CGWindowID: AXUIElement] = [:], focusIn app: pid_t? = nil) -> Self {
        let interval = AOMPerformance.begin("WindowPin.snapshot")
        defer { AOMPerformance.end("WindowPin.snapshot", interval) }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            return Self(available: false, windows: [:], denied: true)
        }
        guard !ScreenLock.isLockedForPolling,
              let info = WindowInfoQuery.descriptions(for: ids)
        else { return Self(available: false, windows: [:]) }
        var windows: [CGWindowID: Window] = [:]
        for item in info {
            guard let id = item[kCGWindowNumber as String] as? UInt32, ids.contains(id),
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            var window = Window(pid: pid, frame: frame, onScreen: item[kCGWindowIsOnscreen as String] as? Bool == true)
            if let element = elements[id] {
                AXUIElementSetMessagingTimeout(element, 0.05)
                window.minimized = AOMAX.attribute(element, kAXMinimizedAttribute) as? Bool == true
                window.fullscreen = AOMAX.attribute(element, "AXFullScreen") as? Bool == true
            }
            windows[id] = window
        }
        return Self(available: true, windows: windows, focused: app.flatMap { AOMAX.focusedWindow(pid: $0, timeout: 0.05) })
    }
}
