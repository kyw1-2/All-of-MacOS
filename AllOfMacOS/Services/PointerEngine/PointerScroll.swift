import AOMCore
import AppKit

/// What the scroll tap does, from the settings.
struct ScrollTapPlan: Equatable {
    var reverse = false
    var reverseTouch = false
    /// 8.0.2: the wheel's horizontal axis no longer has to follow the vertical one.
    var horizontal = HorizontalScrollMode.matchVertical
    var smooth = false
    /// 8.0.2: reverse and smoothing keep separate per-app exception lists.
    var policy = ScrollAppPolicy()

    var needsTap: Bool { reverse || reverseTouch || smooth || horizontal == .reversed }
    /// Whether the app in front matters to it.
    var needsForeground: Bool { needsTap && (smooth || policy.needsFrontmostApp) }
}

/// Scroll direction and discrete-wheel smoothing: the settings, the app in
/// front and the displays, on the main thread. `ScrollTap` does the scrolling.
final class ScrollWheelReverser {
    static let shared = ScrollWheelReverser()
    private var plan = ScrollTapPlan()
    private var tap: ScrollTap?
    private var observing = false
    /// Only an active tap that needs app identity observes activation.
    private var foregroundObserver: NSObjectProtocol?
    private var foregroundObservationID: UUID?
    var isRunning: Bool { tap != nil }

    func setEnabled(_ enabled: Bool) {
        plan = ScrollTapPlan(reverse: enabled, reverseTouch: InputRemapSettings.reverseTouchScroll,
                             horizontal: InputRemapSettings.horizontalScrollMode, smooth: InputRemapSettings.smoothMouseWheel,
                             policy: ScrollAppPolicy(reverseExceptions: Set(InputRemapSettings.scrollExceptions),
                                                     smoothExceptions: Set(InputRemapSettings.smoothScrollExceptions)))
        if !observing {
            observing = true
            for name in [PermissionWatchdog.accessibilityRecovered, NSApplication.didBecomeActiveNotification] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    guard let self, self.plan.needsTap else { return }
                    self.start()
                }
            }
            NotificationCenter.default.addObserver(forName: PermissionWatchdog.accessibilityLost, object: nil, queue: .main) { [weak self] _ in
                self?.stop()
            }
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                self?.tap?.show(on: Self.displays)
            }
        }
        guard plan.needsTap else { stop(); return }
        guard let tap else { start(); return }
        tap.follow(plan)
        updateForegroundObservation()
    }

    func stopAll() {
        plan = ScrollTapPlan()
        stop()
    }

    private func start() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let opened = ScrollTap(plan: plan, displays: Self.displays)
        guard opened.open() else {
            GestureLog.shared.logFromAnyThread("Reversing the mouse wheel needs Accessibility permission", level: .error)
            return
        }
        tap = opened
        updateForegroundObservation()
    }

    private func stop() {
        tap?.close()
        tap = nil
        updateForegroundObservation()
    }

    private static var displays: [WheelFrameInterval.Display] {
        NSScreen.screens.compactMap { screen in
            let id = screen.displayID
            guard id != 0 else { return nil }
            return .init(bounds: CGDisplayBounds(id), maximumFramesPerSecond: screen.maximumFramesPerSecond)
        }
    }

    private func updateForegroundObservation() {
        if isRunning && plan.needsForeground {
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
            tap?.observe(nil)
        }
    }

    private func observeForeground(_ app: NSRunningApplication?) {
        tap?.observe(app.map { .init(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier) })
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

/// The tap, and what it counts from one tick of a wheel to the next. 9.2: on
/// the input thread. It was on the main one, and a busy AOM held up the
/// scrolling of every app. Main hands it its news; nothing else is shared.
final class ScrollTap {
    private var plan: ScrollTapPlan
    private var displays: [WheelFrameInterval.Display]
    private var foreground = ScrollSmoothingFence()
    private var smoothing = WheelSmoothing()
    private var animation: CFRunLoopTimer?
    private var template: CGEvent?
    private var remainderX = 0.0
    private var remainderY = 0.0
    private var burstDisplay: WheelFrameInterval.Display?
    /// Set once, while the tap is made.
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    // Test seams.
    var isAllowed: () -> Bool = { AutomationGate.allows(.mouse) }
    var post: (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }

    init(plan: ScrollTapPlan, displays: [WheelFrameInterval.Display] = []) {
        self.plan = plan
        self.displays = displays
    }

    // MARK: From the main thread

    /// False when macOS refuses the tap.
    func open() -> Bool {
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            // The thread never ends, so neither would its own pool.
            return autoreleasepool { Unmanaged<ScrollTap>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { CFMachPortInvalidate(port); return false }
        self.port = port
        self.source = source
        AOMInputThread.shared.add(source)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    /// A tick may be on its way through, so the tap stays until its thread is
    /// past it.
    func close() {
        guard let port, let source else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        AOMInputThread.shared.perform { [self] in
            cancelAnimation()
            CFMachPortInvalidate(port)
            AOMInputThread.shared.remove(source)
        }
    }

    func follow(_ next: ScrollTapPlan) {
        AOMInputThread.shared.perform { [self] in
            guard next != plan else { return }
            plan = next
            cancelAnimation()
        }
    }

    func observe(_ app: ScrollSmoothingFence.Foreground?) {
        AOMInputThread.shared.perform { [self] in
            if foreground.observe(app), animation != nil { cancelAnimation() }
        }
    }

    func show(on displays: [WheelFrameInterval.Display]) {
        AOMInputThread.shared.perform { [self] in self.displays = displays }
    }

    // MARK: On the input thread

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelAnimation()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return .passUnretained(event)
        }
        guard type == .scrollWheel, event.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else {
            return .passUnretained(event)
        }
        return takes(event) ? nil : .passUnretained(event)
    }

    /// Turns the scroll over as set, and says whether AOM sends it on itself,
    /// in smaller steps.
    func takes(_ event: CGEvent) -> Bool {
        guard isAllowed() else { cancelAnimation(); return false }
        let bundleID = plan.policy.needsFrontmostApp ? foreground.foreground?.bundleID : nil
        let reverses = plan.policy.allowsReverse(in: bundleID)
        guard ScrollWheelReverser.shouldReverse(
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous), isSynthetic: false,
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase)) else {
            cancelAnimation()
            if reverses, plan.reverseTouch { ScrollWheelReverser.reverse(event) }
            return false
        }
        let flip = ScrollAxisFlip.wheel(reverseVertical: plan.reverse, horizontal: plan.horizontal)
        if reverses, flip.any { ScrollWheelReverser.reverse(event, flip: flip) }
        guard plan.smooth else { return false }
        guard plan.policy.allowsSmoothing(in: bundleID) else { cancelAnimation(); return false }
        return smooth(event)
    }

    private func cancelAnimation() {
        if let animation { CFRunLoopTimerInvalidate(animation) }
        animation = nil
        template = nil
        smoothing = WheelSmoothing()
        foreground.end()
        burstDisplay = nil
        remainderX = 0
        remainderY = 0
    }

    private func smooth(_ event: CGEvent) -> Bool {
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
            guard foreground.begin(policy: plan.policy) else { return false }
            burstDisplay = WheelFrameInterval.display(at: location, in: displays)
        }
        if dx * smoothing.remainingX < 0 { remainderX = 0 }
        if dy * smoothing.remainingY < 0 { remainderY = 0 }
        smoothing.add(x: dx, y: dy, at: ProcessInfo.processInfo.systemUptime)
        template = copied
        if animation == nil {
            // Resolve the CGEvent's real display once per burst. The timer
            // is not phase-locked to that display's frames.
            let interval = WheelFrameInterval.seconds(maximumFramesPerSecond: burstDisplay?.maximumFramesPerSecond ?? 0)
            let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + interval, interval, 0, 0) { [weak self] _ in
                autoreleasepool { self?.animate() }
            }
            animation = timer
            CFRunLoopAddTimer(AOMInputThread.shared.runLoop, timer, .commonModes)
        }
        return true
    }

    /// One step of a burst. Whether AOM is paused was asked for the tick that
    /// began it, a third of a second ago at most.
    private func animate() {
        guard foreground.canEmit(policy: plan.policy), let template else {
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
            post(output)
        }
        if !smoothing.active { cancelAnimation() }
    }
}
