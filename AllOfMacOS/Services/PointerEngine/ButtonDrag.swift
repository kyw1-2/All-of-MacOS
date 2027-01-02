import AOMCore
import AppKit

/// 9.5: holding the middle or a side button and moving. The tap sees those
/// buttons only, and exists only while one of them has something to do.
@MainActor
final class ButtonDrag {
    static let shared = ButtonDrag()
    /// The buttons it can be set for: middle, back and forward.
    static let buttons: [(number: Int, title: String, key: String)] = [
        (2, "Middle button", "AOMButtonDragMiddle"), (3, "Back button", "AOMButtonDragBack"), (4, "Forward button", "AOMButtonDragForward"),
    ]
    static let exceptionsKey = "AOMButtonDragExceptions"

    private var tap: ButtonDragTap?
    private var observers: [NSObjectProtocol] = []
    private var front: NSObjectProtocol?

    static var uses: [Int: ButtonDragTracker.Use] {
        let defaults = UserDefaults.standard
        return Dictionary(uniqueKeysWithValues: buttons.map { ($0.number, ButtonDragTracker.Use(rawValue: defaults.integer(forKey: $0.key)) ?? .none) })
    }

    /// At launch, after a setting changed, and when automations were
    /// registered: a button they use stays theirs.
    func apply() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let uses = Self.uses.filter { $0.value != .none && !MouseButtonMonitor.isTaken($0.key) }
        guard !uses.isEmpty, AXIsProcessTrusted() else {
            stop()
            if !Self.uses.values.allSatisfy({ $0 == .none }) { observe() }
            return
        }
        observe()
        if tap == nil {
            let made = ButtonDragTap()
            guard made.open() else { return }
            tap = made
        }
        let exceptions = Set(UserDefaults.standard.stringArray(forKey: Self.exceptionsKey) ?? [])
        tap?.follow(uses)
        if exceptions.isEmpty {
            if let front { NSWorkspace.shared.notificationCenter.removeObserver(front) }
            front = nil
            tap?.rest(false)
        } else {
            if front == nil {
                front = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { ButtonDrag.shared.lookAtFront() }
                }
            }
            lookAtFront()
        }
    }

    private func lookAtFront() {
        let exceptions = UserDefaults.standard.stringArray(forKey: Self.exceptionsKey) ?? []
        tap?.rest(NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(exceptions.contains) ?? false)
    }

    private func observe() {
        guard observers.isEmpty else { return }
        for name in [PermissionWatchdog.accessibilityRecovered, PermissionWatchdog.accessibilityLost] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { ButtonDrag.shared.apply() }
            })
        }
    }

    func stop() {
        tap?.close()
        tap = nil
        if let front { NSWorkspace.shared.notificationCenter.removeObserver(front) }
        front = nil
    }

    nonisolated static func go(_ way: ButtonDragTracker.Way, button: Int, stillCurrent: @escaping () -> Bool) {
        let type: ActionType = switch way {
        case .nextDesktop: .switchSpaceRight
        case .previousDesktop: .switchSpaceLeft
        case .missionControl: .missionControl
        case .appWindows: .appExpose
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // The input tap's decision may have been queued before
                // settings, pause, the front application's exception or
                // a competing automation changed.
                let exceptions = Set(UserDefaults.standard.stringArray(forKey: exceptionsKey) ?? [])
                let excluded = NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(exceptions.contains) ?? false
                guard stillCurrent(), AutomationGate.allows(.mouse), uses[button] == .desktops,
                      !MouseButtonMonitor.isTaken(button), !excluded, AXIsProcessTrusted(), !ScreenLock.isLocked else { return }
                ExtendedActions.perform(TriggerAction(actionType: type)) { _ in }
            }
        }
    }
}

/// On the input thread, as the wheel's (`ScrollTap`).
final class ButtonDragTap {
    /// The click that is given back: AOM's automations and other apps take it
    /// as any other, this tap doesn't.
    static let clickTag: Int64 = SyntheticInput.selfTag &+ 95

    private var uses: [Int: ButtonDragTracker.Use] = [:]
    private var rests = false
    private var tracker = ButtonDragTracker()
    private var pressed: CGEvent?
    private var glide: ScrollGlide?
    private var timer: CFRunLoopTimer?
    private var glidedAt: TimeInterval = 0
    private var place = CGPoint.zero
    private var restX = 0.0, restY = 0.0
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    /// Invalidates an effect already enqueued to the main thread. Mutable
    /// tracker state itself stays on the input thread.
    private let effectGeneration = AOMLocked<UInt64>(0)

    // Test seams.
    var isAllowed: () -> Bool = { AutomationGate.allows(.mouse) }
    var post: (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }
    var go: (ButtonDragTracker.Way, Int, @escaping () -> Bool) -> Void = ButtonDrag.go

    // MARK: From the main thread

    func open() -> Bool {
        let mask = [CGEventType.otherMouseDown, .otherMouseUp, .otherMouseDragged].reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            return autoreleasepool { Unmanaged<ButtonDragTap>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { CFMachPortInvalidate(port); return false }
        (self.port, self.source) = (port, source)
        AOMInputThread.shared.add(source)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func close() {
        guard let port, let source else { return }
        effectGeneration.withValue { $0 &+= 1 }
        CGEvent.tapEnable(tap: port, enable: false)
        AOMInputThread.shared.perform { [self] in
            cancelEffects()
            tracker.reset()
            CFMachPortInvalidate(port)
            AOMInputThread.shared.remove(source)
        }
    }

    func follow(_ uses: [Int: ButtonDragTracker.Use]) { AOMInputThread.shared.perform { [self] in updateUses(uses) } }
    func rest(_ rests: Bool) { AOMInputThread.shared.perform { [self] in updateRest(rests) } }

    /// Also driven by the synthetic input tests, without installing a tap.
    func updateUses(_ next: [Int: ButtonDragTracker.Use]) {
        guard uses != next else { return }
        uses = next
        cancelEffects()
    }

    func updateRest(_ next: Bool) {
        guard rests != next else { return }
        rests = next
        if next { cancelEffects() }
    }

    private func cancelEffects() {
        effectGeneration.withValue { $0 &+= 1 }
        tracker.cancelCurrent()
        pressed = nil
        endGlide()
    }

    // MARK: On the input thread

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelEffects()
            tracker.reset()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return .passUnretained(event)
        }
        return takes(type, event, at: ProcessInfo.processInfo.systemUptime) ? nil : .passUnretained(event)
    }

    /// Whether the event is kept from the app.
    func takes(_ type: CGEventType, _ event: CGEvent, at time: TimeInterval) -> Bool {
        let tag = event.getIntegerValueField(.eventSourceUserData)
        guard tag != SyntheticInput.selfTag, tag != Self.clickTag else { return false }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        if tracker.button != nil, !tracker.isCancelled, rests || !isAllowed() { cancelEffects() }
        let output: ButtonDragTracker.Output
        switch type {
        case .otherMouseDown:
            endGlide()
            // With a key held it is another click.
            let plain = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty
            output = tracker.down(button, use: plain && !rests && isAllowed() ? uses[button] ?? .none : .none, at: event.location)
            if output == .take {
                pressed = event.copy()
                place = event.location
                (restX, restY) = (0, 0)
            }
        case .otherMouseDragged: output = tracker.moved(button, to: event.location, time: time)
        case .otherMouseUp: output = tracker.up(button, time: time)
        default: return false
        }
        switch output {
        case .pass: return false
        case .take: break
        case .scroll(let dx, let dy): scroll(dx, dy)
        case .go(let way):
            let generation = effectGeneration.value
            go(way, button, { [weak self] in self?.effectGeneration.value == generation })
        case .glide(let dx, let dy): begin(ScrollGlide(dx: dx, dy: dy), at: time)
        case .click:
            for half in [pressed, event.copy()].compactMap({ $0 }) {
                half.setIntegerValueField(.eventSourceUserData, value: Self.clickTag)
                post(half)
            }
        }
        if type == .otherMouseUp { pressed = nil }
        return true
    }

    /// The page goes with the pointer, as under a hand.
    private func scroll(_ dx: Double, _ dy: Double) {
        restX += dx
        restY += dy
        let x = Int32(restX.rounded(.towardZero)), y = Int32(restY.rounded(.towardZero))
        guard x != 0 || y != 0 else { return }
        restX -= Double(x)
        restY -= Double(y)
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) else { return }
        event.location = place
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
        post(event)
    }

    private func begin(_ glide: ScrollGlide, at time: TimeInterval) {
        self.glide = glide
        glidedAt = time
        let made = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1.0 / 60, 1.0 / 60, 0, 0) { [weak self] _ in
            autoreleasepool { self?.glideOn(at: ProcessInfo.processInfo.systemUptime) }
        }
        timer = made
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), made, .commonModes)
    }

    func glideOn(at time: TimeInterval) {
        guard !rests, isAllowed() else { cancelEffects(); return }
        guard let way = glide?.step(max(0, time - glidedAt)) else { return endGlide() }
        glidedAt = time
        scroll(way.dx, way.dy)
    }

    private func endGlide() {
        if let timer { CFRunLoopTimerInvalidate(timer) }
        timer = nil
        glide = nil
    }
}
