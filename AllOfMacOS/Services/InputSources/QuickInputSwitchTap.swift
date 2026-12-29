import AOMCore
import AppKit
import Carbon

/// The tap behind `QuickInputSwitcher`: it takes the switch key (F19 since
/// `InputRemapService` gave it that code), and while macOS changes the input
/// source it keeps the keys typed meanwhile, then lets them go in their order.
/// Everything here runs on the input thread, like the other taps every app's
/// keys go through; `start` and `capsLock` say what the main thread is to do.
final class QuickInputSwitchTap {
    private var queue = QuickInputSwitch<CGEvent>()
    /// The switch key is down since this press, and nothing was typed with it.
    private var holding: Int?
    private var pressSerial = 0
    private var holds: Bool
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    private let start: (Int) -> Void
    private let capsLock: (Bool) -> Void

    /// A key no keyboard has, with AOM's tag: it comes through the tap after
    /// every key typed before it, so what waited goes on in order.
    static let barrierKey: Int64 = 0xFE

    // Test seams.
    var later: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) { AOMInputThread.shared.perform(work) }
    }
    var sendBarrier: () -> Void = {
        guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                                  virtualKey: CGKeyCode(QuickInputSwitchTap.barrierKey), keyDown: false) else { return }
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
        event.post(tap: .cghidEventTap)
    }
    var send: (CGEvent, CGEventTapProxy?) -> Void = { event, proxy in
        if let proxy { event.tapPostEvent(proxy) } else { event.post(tap: .cgSessionEventTap) }
    }

    /// Where keys go: the app in front, and whether a password field has them.
    struct Place: Equatable { var pid: pid_t?, isSecure = false, isLocked = false }
    var place: () -> Place = {
        Place(pid: NSWorkspace.shared.frontmostApplication?.processIdentifier, isSecure: IsSecureEventInputEnabled(), isLocked: ScreenLock.isLockedForPolling)
    }
    /// Where they went when the switch began.
    private var began: Place?

    /// `start` changes the source for the switch with this number, `capsLock`
    /// turns capitals on or off; both are called on the input thread.
    init(holds: Bool, start: @escaping (Int) -> Void, capsLock: @escaping (Bool) -> Void) {
        self.holds = holds
        self.start = start
        self.capsLock = capsLock
    }

    // MARK: From the main thread

    var isValid: Bool { port.map { CFMachPortIsValid($0) } ?? false }

    /// False when macOS refuses the tap.
    func open() -> Bool {
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | CGEventMask(1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { proxy, type, event, context in
            guard let context else { return .passUnretained(event) }
            // The thread never ends, so neither would its own pool.
            return autoreleasepool {
                Unmanaged<QuickInputSwitchTap>.fromOpaque(context).takeUnretainedValue().receive(type, event, proxy)
            }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { CFMachPortInvalidate(port); return false }
        self.port = port
        self.source = source
        AOMInputThread.shared.add(source)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    /// The tap stays until its thread is past the key on its way through, and
    /// what waited goes on.
    func close() {
        guard let port, let source else { return }
        AOMInputThread.shared.perform { [self] in
            withExtendedLifetime(self) {
                CGEvent.tapEnable(tap: port, enable: false)
                release()
                CFMachPortInvalidate(port)
                AOMInputThread.shared.remove(source)
            }
        }
    }

    func follow(holds: Bool) { AOMInputThread.shared.perform { [self] in self.holds = holds } }

    /// After a wake: a tap macOS turned off is turned on again.
    func enableIfOff() {
        guard let port, !CGEvent.tapIsEnabled(tap: port) else { return }
        AOMInputThread.shared.perform { [self] in
            release()
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    /// From any thread: the source has changed for this switch.
    func finished(_ number: Int) { AOMInputThread.shared.perform { [self] in settle(number) } }

    // MARK: On the input thread

    func settle(_ number: Int) {
        guard queue.settled(number), !queue.isIdle else { return }
        sendBarrier()
        // A password field took the keyboard meanwhile, and no tap sees the
        // barrier: what waits goes on without it.
        later(0.05) { [weak self] in
            guard let self, self.queue.running == nil, !self.queue.isIdle else { return }
            self.release()
        }
    }

    /// Everything that waits, at once. 9.6.2: only to where it was typed: with
    /// another app or a password field in front by now, letters are let go.
    /// Keys that went down before the wait still come up.
    private func release() {
        if !queue.isIdle, began != place() { return leavePlace(nil) }
        holding = nil
        queue.giveUp().forEach { send($0, nil) }
    }

    /// Cancel the whole old batch, including any queued switch. Preserve
    /// modifier transitions and releases for keys already sent before it.
    private func leavePlace(_ proxy: CGEventTapProxy?) {
        holding = nil
        var down = Set<Int64>()
        for event in queue.giveUp() {
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            switch event.type {
            case .keyDown:
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { down.insert(code) }
            case .keyUp: if down.remove(code) == nil { send(event, proxy) }
            default: send(event, proxy)
            }
        }
    }

    func receive(_ type: CGEventType, _ event: CGEvent, _ proxy: CGEventTapProxy?) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            release()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return .passUnretained(event)
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        // Check before both the barrier and the first real key in the new
        // app. Otherwise that key joins the old batch and is lost with it.
        if !queue.isIdle, began != place() { leavePlace(proxy) }
        if event.getIntegerValueField(.eventSourceUserData) == SyntheticInput.selfTag {
            guard code == Self.barrierKey else { return .passUnretained(event) }
            let next = queue.drain()
            next.keys.forEach { send($0, proxy) }
            if let number = next.start { begin(number) }
            return nil
        }
        if code == Int64(QuickInputSwitchPolicy.keyCode), type != .flagsChanged {
            type == .keyDown ? press(event) : (holding = nil)
            return nil
        }
        // Typed with the key still down: the next letter of someone fast, and no hold.
        if type == .keyDown { holding = nil }
        guard !queue.isIdle, let copy = event.copy(), queue.holds(copy) else { return .passUnretained(event) }
        return nil
    }

    private func press(_ event: CGEvent) {
        switch QuickInputSwitchPolicy.press(isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                            capsLockIsOn: event.flags.contains(.maskAlphaShift)) {
        case .nothing: return
        case .capsLockOff: capsLock(false)
        case .switchSource:
            if let number = queue.press() { begin(number) }
            guard holds else { return }
            pressSerial += 1
            let serial = pressSerial
            holding = serial
            later(QuickInputSwitchPolicy.holdForCapsLock) { [weak self] in
                guard let self, self.holding == serial else { return }
                self.holding = nil
                self.capsLock(true)
            }
        }
    }

    private func begin(_ number: Int) {
        began = place()
        start(number)
        later(QuickInputSwitchPolicy.patience) { [weak self] in self?.settle(number) }
    }
}
