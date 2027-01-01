import AOMCore
import AppKit
import ApplicationServices

/// 9.4 (A2): with ⌃⌘ held, any part of a window drags it, and the right button
/// (or ⇧) resizes it. The idea is Easy Move+Resize's (MIT); the window follows
/// by AOM's own way (`WindowPlaceSender`).
///
/// The mouse is heard only while the keys are held: until then there is one
/// monitor for modifiers and no tap, so clicks and drags anywhere go their way
/// as if this weren't there. The tap is on AOM's input thread.
@MainActor
final class WindowGrab: AOMExtraService {
    static let modifiersKey = "AOMWindowGrab.modifiers"
    static let resizesKey = "AOMWindowGrab.resizes"
    static let raisesKey = "AOMWindowGrab.raises"
    static let spared = AOMAppList(key: "AOMWindowGrab.spared")

    /// The keys to hold. None of them types a letter or means something with a
    /// plain click in most apps.
    enum Keys: String, CaseIterable {
        case controlCommand, optionCommand, controlOptionCommand, function

        var flags: NSEvent.ModifierFlags {
            switch self {
            case .controlCommand: [.control, .command]
            case .optionCommand: [.option, .command]
            case .controlOptionCommand: [.control, .option, .command]
            case .function: [.function]
            }
        }
        var title: String {
            switch self {
            case .controlCommand: "⌃⌘"
            case .optionCommand: "⌥⌘"
            case .controlOptionCommand: "⌃⌥⌘"
            case .function: "fn"
            }
        }

        static func read(_ defaults: UserDefaults = .standard) -> Keys {
            defaults.string(forKey: WindowGrab.modifiersKey).flatMap(Keys.init(rawValue:)) ?? .controlCommand
        }

        /// Held exactly, or with ⇧ added, which resizes.
        func held(_ now: NSEvent.ModifierFlags) -> Bool {
            let counted = now.intersection([.control, .option, .command, .shift, .function])
            return counted == flags || counted == flags.union(.shift)
        }
    }

    private struct Carried {
        let target: WindowManager.Target
        let start: CGRect
        let verb: WindowGrabMachine.Verb
        let pointer: CGPoint
        let sender: WindowPlaceSender

        func frame(at now: CGPoint) -> CGRect {
            verb == .move ? WindowDragMath.moved(start: start, pointerStart: pointer, pointer: now)
                : WindowDragMath.resized(start: start, pointerStart: pointer, pointer: now)
        }
    }

    private let monitors = EventMonitorBag()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var valid = AOMLocked(true)
    private var pendingDrop = false
    private var tap: WindowGrabTap?
    /// Found by the last press; carried once it moves.
    private var found: (target: WindowManager.Target, frame: CGRect)?
    private var carried: Carried?
    private var options = (keys: Keys.controlCommand, resizes: true, raises: true)

    func start() {
        settingsChanged()
        guard observers.isEmpty else { return }
        for (center, name) in [(NotificationCenter.default, PermissionWatchdog.accessibilityLost),
                               (.default, PermissionWatchdog.accessibilityRecovered),
                               (.default, NSApplication.didChangeScreenParametersNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resetInput() }
            }
            observers.append((center, token))
        }
        resetInput()
    }

    private func resetInput() {
        interrupt()
        guard !observers.isEmpty, AXIsProcessTrusted() else { return }
        let hear: (NSEvent) -> Void = { [weak self] event in
            let flags = event.modifierFlags
            MainActor.assumeIsolated { self?.modifiersChanged(flags) }
        }
        monitors.addGlobal(.flagsChanged, handler: hear)
        monitors.addLocal(.flagsChanged) { hear($0); return $0 }
    }

    func settingsChanged() {
        let defaults = UserDefaults.standard
        options = (.read(), defaults.object(forKey: Self.resizesKey) as? Bool ?? true, defaults.object(forKey: Self.raisesKey) as? Bool ?? true)
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        interrupt()
    }

    private func interrupt() {
        valid.value = false
        valid = AOMLocked(true)
        monitors.removeAll()
        endTap()
        if pendingDrop { AppState.current?.snapZoneMonitor.letGoOfCarried(); pendingDrop = false }
        letGo()
    }

    private func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        if options.keys.held(flags), AutomationGate.isOn {
            guard tap == nil, AXIsProcessTrusted() else { return }
            tap = WindowGrabTap(keys: options.keys, resizes: options.resizes) { [weak self] source, effect, press in
                AOMMain.async {
                    guard let self, self.tap === source else { return }
                    self.follow(effect, press)
                }
            }
        } else {
            // A drag that began goes on without the keys; the tap ends with it.
            endTapWhenIdle()
        }
    }

    private func endTap() {
        tap?.invalidate()
        tap = nil
    }

    private func endTapWhenIdle() {
        guard let tap else { return }
        tap.whenIdle { [weak self, weak tap] in
            AOMMain.async {
                guard let self, let tap, self.tap === tap, !self.options.keys.held(NSEvent.modifierFlags) else { return }
                self.endTap()
            }
        }
    }

    // MARK: What the tap tells

    private func follow(_ effect: WindowGrabMachine.Effect, _ press: Int) {
        switch effect {
        case .look(let point): tap?.looked(found: look(at: point), press: press)
        case .begin(let verb, let point): begin(verb, at: point)
        case .follow(let point): carry(to: point)
        case .drop(let point): drop(at: point)
        case .cancel: letGo(); endTapWhenIdle()
        case .giveBackPress, .giveBackClick: found = nil
        }
    }

    /// The window under the press, if it is one that can be moved.
    private func look(at point: CGPoint) -> Bool {
        found = nil
        let mouse = CGPoint(x: point.x, y: AOMScreenCoords.primaryHeight - point.y)
        guard let target = WindowManager.shared.captureTarget(atMousePoint: mouse),
              target.pid != ProcessInfo.processInfo.processIdentifier,
              !Self.spared.contains(NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier) else { return false }
        AXUIElementSetMessagingTimeout(target.window, 0.25)
        guard let facts = AOMAX.windowFacts(target.window), let frame = facts.frame, !facts.isFullScreen, !facts.isMinimized,
              Self.isSettable(target.window, kAXPositionAttribute) else { return false }
        found = (target, frame)
        return true
    }

    private static func isSettable(_ window: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(window, attribute as CFString, &settable) == .success && settable.boolValue
    }

    private func begin(_ verb: WindowGrabMachine.Verb, at point: CGPoint) {
        guard let found else { return }
        let window = found.target.window, start = found.frame, resizes = verb == .resize
        // A window of one size only still moves.
        let verb = resizes && !Self.isSettable(window, kAXSizeAttribute) ? .move : verb
        carried = Carried(target: found.target, start: start, verb: verb, pointer: point,
                          sender: WindowPlaceSender { [valid] frame in
                              guard valid.value else { return }
                              WindowDragController.put(window, at: frame, from: start, resizes: verb == .resize)
                          })
        self.found = nil
        if options.raises, NSWorkspace.shared.frontmostApplication?.processIdentifier != found.target.pid {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            NSRunningApplication(processIdentifier: found.target.pid)?.activate()
        } else if options.raises {
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }

    private func carry(to point: CGPoint) {
        guard let carried else { return }
        let frame = carried.frame(at: point)
        carried.sender.send(frame)
        if carried.verb == .move {
            AppState.current?.snapZoneMonitor.carry(carried.target, from: carried.start, now: frame, optionHeld: NSEvent.modifierFlags.contains(.option))
        }
    }

    private func drop(at point: CGPoint) {
        guard let carried else { return }
        self.carried = nil
        carried.sender.send(carried.frame(at: point))
        let moved = carried.verb == .move
        // The last place is on its way; the zones ask where the window is.
        pendingDrop = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self, valid] in
            MainActor.assumeIsolated {
                AXUIElementSetMessagingTimeout(carried.target.window, 0)
                guard let self, valid.value else { return }
                self.pendingDrop = false
                let zones = AppState.current?.snapZoneMonitor
                if moved, zones?.dropCarried(optionHeld: NSEvent.modifierFlags.contains(.option)) == true { return }
                zones?.letGoOfCarried()
                WindowManager.shared.remember(carried.target, was: carried.start)
            }
        }
        endTapWhenIdle()
    }

    private func letGo() {
        found = nil
        guard carried != nil else { return }
        carried = nil
        AppState.current?.snapZoneMonitor.letGoOfCarried()
    }
}

/// The mouse of every app while the keys are held, on the input thread. The
/// machine and what waits for it are used there only.
final class WindowGrabTap: @unchecked Sendable {
    private var machine = WindowGrabMachine()
    private let keys: WindowGrab.Keys
    private let resizes: Bool
    private let told: (WindowGrabTap, WindowGrabMachine.Effect, Int) -> Void
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var idle: (() -> Void)?
    /// Told apart by number: an answer that comes late is about an older press.
    private var look = 0
    /// How long an app and a busy AOM may keep a click waiting.
    private static let patience: TimeInterval = 0.4

    init?(keys: WindowGrab.Keys, resizes: Bool, told: @escaping (WindowGrabTap, WindowGrabMachine.Effect, Int) -> Void) {
        self.keys = keys
        self.resizes = resizes
        self.told = told
        let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let (port, source) = AOMInputThread.makeTap(at: .cgSessionEventTap, mask: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            return autoreleasepool { Unmanaged<WindowGrabTap>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        self.port = port
        self.source = source
        AOMInputThread.shared.startTap(port, source: source)
    }

    /// Ends it once its thread is past any event under way.
    func invalidate() {
        guard let port, let source else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        AOMInputThread.shared.perform { [self] in
            withExtendedLifetime(self) {
                idle = nil
                look += 1
                CFMachPortInvalidate(port)
                AOMInputThread.shared.remove(source)
            }
        }
    }

    /// On main: whether the window under the press can be carried.
    func looked(found: Bool, press: Int) {
        AOMInputThread.shared.perform { [self] in answer(found, to: press) }
    }

    /// `work` once nothing is held.
    func whenIdle(_ work: @escaping () -> Void) {
        AOMInputThread.shared.perform { [self] in
            if machine.isIdle { work() } else { idle = work }
        }
    }

    private func answer(_ found: Bool, to number: Int) {
        guard number == look else { return }
        run(machine.looked(found: found))
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type.disablesEventTap {
            look += 1
            idle = nil
            told(self, machine.lost(), look)
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return .passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return .passUnretained(event) }
        let point = event.location
        let result: (passes: Bool, effects: [WindowGrabMachine.Effect])
        switch type {
        case .leftMouseDown, .rightMouseDown:
            guard keys.held(NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))) else { return .passUnretained(event) }
            let button: WindowGrabMachine.Button = type == .leftMouseDown ? .left : .right
            guard let verb = WindowGrabMachine.verb(button, shift: event.flags.contains(.maskShift), resizes: resizes) else { return .passUnretained(event) }
            result = machine.pressed(button, at: point, verb: verb)
        case .leftMouseDragged: result = machine.dragged(.left, to: point)
        case .rightMouseDragged: result = machine.dragged(.right, to: point)
        case .leftMouseUp: result = machine.released(.left, at: point)
        case .rightMouseUp: result = machine.released(.right, at: point)
        default: return .passUnretained(event)
        }
        flags = event.flags
        run(result.effects)
        if machine.isIdle, let idle {
            self.idle = nil
            idle()
        }
        return result.passes ? .passUnretained(event) : nil
    }

    private var flags: CGEventFlags = []

    private func run(_ effects: [WindowGrabMachine.Effect]) {
        for effect in effects {
            switch effect {
            case .look:
                look += 1
                let number = look
                DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + Self.patience) { [weak self] in
                    AOMInputThread.shared.perform { self?.answer(false, to: number) }
                }
            case .giveBackPress(let button, let point): post(button, point, down: true)
            case .giveBackClick(let button, let point):
                look += 1
                post(button, point, down: true)
                post(button, point, down: false)
            case .begin, .follow, .drop, .cancel: break
            }
            told(self, effect, look)
        }
    }

    /// The click as it was, marked as AOM's so this tap lets it by.
    private func post(_ button: WindowGrabMachine.Button, _ point: CGPoint, down: Bool) {
        let type: CGEventType = button == .left ? (down ? .leftMouseDown : .leftMouseUp) : (down ? .rightMouseDown : .rightMouseUp)
        guard let event = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type, mouseCursorPosition: point,
                                  mouseButton: button == .left ? .left : .right) else { return }
        event.flags = flags
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
        event.post(tap: .cgSessionEventTap)
    }
}
