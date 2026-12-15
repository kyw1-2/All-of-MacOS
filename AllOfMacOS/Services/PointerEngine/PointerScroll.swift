import AOMCore
import AppKit

/// Shares one event tap for scroll direction and discrete-wheel smoothing.
final class ScrollWheelReverser {
    static let shared = ScrollWheelReverser()
    fileprivate var reverseEnabled = false
    fileprivate var smoothEnabled = false
    fileprivate var reverseTouch = false
    /// 8.0.2: the wheel's horizontal axis no longer has to follow the vertical one.
    fileprivate var horizontalMode = HorizontalScrollMode.matchVertical
    /// 8.0.2: reverse and smoothing keep separate per-app exception lists.
    fileprivate var policy = ScrollAppPolicy()
    private var smoothing = WheelSmoothing()
    private var animation: Timer?
    private var template: CGEvent?
    private var remainderX = 0.0
    private var remainderY = 0.0
    private var observing = false
    /// Only an active tap that needs app identity observes activation.
    private var foregroundObserver: NSObjectProtocol?
    private var foregroundObservationID: UUID?
    private var foreground = ScrollSmoothingFence()
    fileprivate var frontmostBundleID: String? { foreground.foreground?.bundleID }
    private var burstDisplay: WheelFrameInterval.Display?
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    var isRunning: Bool { tap != nil }
    private var needsTap: Bool { reverseEnabled || reverseTouch || smoothEnabled || horizontalMode == .reversed }

    func setEnabled(_ enabled: Bool) {
        let smooth = InputRemapSettings.smoothMouseWheel
        let touch = InputRemapSettings.reverseTouchScroll
        let horizontal = InputRemapSettings.horizontalScrollMode
        policy = ScrollAppPolicy(reverseExceptions: Set(InputRemapSettings.scrollExceptions),
                                 smoothExceptions: Set(InputRemapSettings.smoothScrollExceptions))
        if animation != nil, !foreground.canEmit(policy: policy) { cancelAnimation() }
        if enabled == reverseEnabled, smooth == smoothEnabled, touch == reverseTouch, horizontal == horizontalMode,
           isRunning {
            updateForegroundObservation()
            return
        }
        stop()
        reverseEnabled = enabled
        horizontalMode = horizontal
        reverseTouch = touch
        smoothEnabled = smooth
        if !observing {
            observing = true
            for name in [PermissionWatchdog.accessibilityRecovered, NSApplication.didBecomeActiveNotification] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    guard let self, self.needsTap else { return }
                    self.start()
                }
            }
            NotificationCenter.default.addObserver(forName: PermissionWatchdog.accessibilityLost, object: nil, queue: .main) { [weak self] _ in
                self?.stop()
            }
        }
        if needsTap { start() }
    }

    func stopAll() {
        reverseEnabled = false
        reverseTouch = false
        smoothEnabled = false
        horizontalMode = .matchVertical
        stop()
    }

    fileprivate func cancelAnimation() {
        animation?.invalidate()
        animation = nil
        template = nil
        smoothing = WheelSmoothing()
        foreground.end()
        burstDisplay = nil
        remainderX = 0
        remainderY = 0
    }

    fileprivate func smooth(_ event: CGEvent) -> Bool {
        // Modified wheel events often zoom or navigate horizontally.
        guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else {
            cancelAnimation()
            return false
        }
        let x = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
        let y = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let dx = x != 0 ? Double(x) : Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) * 10
        let dy = y != 0 ? Double(y) : Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)) * 10
        guard dx != 0 || dy != 0, let copied = event.copy() else { return false }
        let location = event.location
        if let burstDisplay, !burstDisplay.bounds.contains(location) { cancelAnimation() }
        if animation == nil {
            // No known active process means raw input, not an unowned tail.
            guard foreground.begin(policy: policy) else { return false }
            burstDisplay = Self.display(at: location)
        }
        if dx * smoothing.remainingX < 0 { remainderX = 0 }
        if dy * smoothing.remainingY < 0 { remainderY = 0 }
        smoothing.add(x: dx, y: dy, at: ProcessInfo.processInfo.systemUptime)
        template = copied
        if animation == nil {
            // Resolve the CGEvent's real display once per burst. The timer
            // is not phase-locked to that display's frames.
            let fps = burstDisplay?.maximumFramesPerSecond ?? 0
            let timer = Timer(timeInterval: WheelFrameInterval.seconds(maximumFramesPerSecond: fps), repeats: true) { [weak self] _ in
                self?.animate()
            }
            animation = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        return true
    }

    private func animate() {
        guard AutomationGate.allows(.mouse), foreground.canEmit(policy: policy), let template else {
            cancelAnimation()
            return
        }
        let delta = smoothing.step(at: ProcessInfo.processInfo.systemUptime)
        remainderX += delta.x
        remainderY += delta.y
        let rounding: FloatingPointRoundingRule = smoothing.active ? .towardZero : .toNearestOrAwayFromZero
        let x = Int32(remainderX.rounded(rounding))
        let y = Int32(remainderY.rounded(rounding))
        remainderX -= Double(x)
        remainderY -= Double(y)
        if x != 0 || y != 0, let output = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                                wheel1: y, wheel2: x, wheel3: 0) {
            output.location = template.location
            output.flags = template.flags
            output.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
            output.post(tap: .cgSessionEventTap)
        }
        if !smoothing.active { cancelAnimation() }
    }

    private func start() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: scrollReverseCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            GestureLog.shared.logFromAnyThread("Reversing the mouse wheel needs Accessibility permission", level: .error)
            return
        }
        tap = port
        updateForegroundObservation()
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func stop() {
        cancelAnimation()
        if let port = tap { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        updateForegroundObservation()
    }

    private static func display(at location: CGPoint) -> WheelFrameInterval.Display? {
        let displays = NSScreen.screens.compactMap { screen -> WheelFrameInterval.Display? in
            let id = screen.displayID
            guard id != 0 else { return nil }
            return .init(bounds: CGDisplayBounds(id), maximumFramesPerSecond: screen.maximumFramesPerSecond)
        }
        return WheelFrameInterval.display(at: location, in: displays)
    }

    private func updateForegroundObservation() {
        if isRunning && (smoothEnabled || policy.needsFrontmostApp) {
            guard foregroundObserver == nil else { return }
            let workspace = NSWorkspace.shared
            let id = UUID()
            foregroundObservationID = id
            foregroundObserver = workspace.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let self, self.foregroundObservationID == id else { return }
                self.observeForeground(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            }
            observeForeground(workspace.frontmostApplication)
        } else {
            if let foregroundObserver { NSWorkspace.shared.notificationCenter.removeObserver(foregroundObserver) }
            foregroundObservationID = nil
            foregroundObserver = nil
            foreground.observe(nil)
        }
    }

    private func observeForeground(_ app: NSRunningApplication?) {
        let next = app.map { ScrollSmoothingFence.Foreground(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier) }
        if foreground.observe(next), animation != nil { cancelAnimation() }
    }

    /// Reverse only discrete physical wheel ticks. Phase/momentum scrolls
    /// belong to touch surfaces even on drivers that omit isContinuous.
    static func shouldReverse(isContinuous: Int64, isSynthetic: Bool,
                              scrollPhase: Int64 = 0, momentumPhase: Int64 = 0) -> Bool {
        isContinuous == 0 && !isSynthetic && scrollPhase == 0 && momentumPhase == 0
    }

    /// Axis 1 is vertical, axis 2 horizontal; `flip` picks which to negate.
    static func reverse(_ event: CGEvent, flip: ScrollAxisFlip = ScrollAxisFlip(vertical: true, horizontal: true)) {
        let axes: [(CGEventField, CGEventField, CGEventField, Bool)] = [
            (.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, flip.vertical),
            (.scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, flip.horizontal),
        ]
        for (line, point, fixed, enabled) in axes where enabled {
            let lines = event.getIntegerValueField(line)
            let points = event.getIntegerValueField(point)
            let fraction = event.getDoubleValueField(fixed)
            event.setIntegerValueField(line, value: -lines)
            event.setIntegerValueField(point, value: -points)
            event.setDoubleValueField(fixed, value: -fraction)
        }
    }
}

private func scrollReverseCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                   refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let refcon {
        let engine = Unmanaged<ScrollWheelReverser>.fromOpaque(refcon).takeUnretainedValue()
        engine.cancelAnimation()
        if let port = engine.tap { CGEvent.tapEnable(tap: port, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    guard type == .scrollWheel, let refcon else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<ScrollWheelReverser>.fromOpaque(refcon).takeUnretainedValue()
    guard event.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return Unmanaged.passUnretained(event) }
    guard AutomationGate.allows(.mouse) else {
        engine.cancelAnimation()
        return Unmanaged.passUnretained(event)
    }
    let bundleID = engine.policy.needsFrontmostApp ? engine.frontmostBundleID : nil
    let reverseAllowed = engine.policy.allowsReverse(in: bundleID)
    let isWheel = ScrollWheelReverser.shouldReverse(
        isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous), isSynthetic: false,
        scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
        momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase))
    if !isWheel {
        engine.cancelAnimation()
        if reverseAllowed, engine.reverseTouch { ScrollWheelReverser.reverse(event) }
        return Unmanaged.passUnretained(event)
    }
    let flip = ScrollAxisFlip.wheel(reverseVertical: engine.reverseEnabled, horizontal: engine.horizontalMode)
    if reverseAllowed, flip.any { ScrollWheelReverser.reverse(event, flip: flip) }
    if engine.smoothEnabled {
        guard engine.policy.allowsSmoothing(in: bundleID) else {
            engine.cancelAnimation()
            return Unmanaged.passUnretained(event)
        }
        if engine.smooth(event) { return nil }
    }
    return Unmanaged.passUnretained(event)
}
