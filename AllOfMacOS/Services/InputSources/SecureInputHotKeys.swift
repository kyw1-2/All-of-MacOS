import AOMCore
import AppKit
import Carbon
import Combine

/// The login session's lock state. While the lock screen is up it owns Secure
/// Event Input and every keystroke lands in its password field, so nothing
/// that types — least of all a stored password — may run then.
enum ScreenLock {
    /// `CGSSessionScreenIsLocked` is present (and true) only while locked.
    /// A synchronous WindowServer round trip: anything that types or acts on
    /// input must ask this, never the polling cache.
    static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// For pollers only (window pins at ~7 Hz, the Mission Control probe at
    /// 2 Hz). 3.4.43: a sample of 3.4.42 showed those two spending more time
    /// in `CGSessionCopyCurrentDictionary` than in their own work. The lock
    /// and unlock notifications update the cache at once; the TTL re-asks
    /// WindowServer in case a notification is missed.
    static var isLockedForPolling: Bool { pollingCache.value() }

    private static let pollingCache: ScreenLockPollingCache = {
        let cache = ScreenLockPollingCache(ttl: 3, query: { isLocked })
        let center = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            _ = center.addObserver(forName: Notification.Name(name), object: nil, queue: nil) { _ in
                cache.store(locked)
            }
        }
        return cache
    }()
}

/// Thread-safe lock state with a short lifetime; pure apart from `query`.
final class ScreenLockPollingCache: @unchecked Sendable {
    private let lock = NSLock()
    private let ttl: TimeInterval
    private let query: () -> Bool
    private let now: () -> TimeInterval
    private var cached: (locked: Bool, at: TimeInterval)?

    init(ttl: TimeInterval, query: @escaping () -> Bool,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.ttl = ttl
        self.query = query
        self.now = now
    }

    func value() -> Bool {
        let time = now()
        lock.lock()
        if let cached, time - cached.at < ttl { lock.unlock(); return cached.locked }
        lock.unlock()
        let locked = query()
        store(locked, at: time)
        return locked
    }

    func store(_ locked: Bool) { store(locked, at: now()) }

    private func store(_ locked: Bool, at time: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        // A notification that landed while a query was in flight is newer.
        if let cached, cached.at > time { return }
        cached = (locked, time)
    }
}

/// Carbon hot-key registration keeps explicit shortcuts available while a
/// password field suppresses CGEventTap. It does not read password characters,
/// change Secure Input, or register unmodified printable keys.
///
/// macOS withholds hot keys whose only modifiers are Option or Option-Shift
/// while Secure Event Input is on, because those chords type characters
/// (⌥P is "π") and a password field must keep them. Verified on macOS 27.2
/// against the SecurityAgent authorization dialog: ⌥ and ⌥⇧ chords never
/// arrive, while ⌃, ⌃⌥, ⌃⇧, ⌘⌥, ⌘⇧ and ⌃⌥⌘ do. Such a shortcut therefore
/// also answers to a *secure alias* — the same key with Control added
/// (⌥P → ⌃⌥P) — but only while Secure Input is active, and never when the
/// alias is itself bound to another trigger. Nothing is registered while the
/// screen is locked: the lock screen is a Secure Input owner too, and a
/// shortcut must never type into the lock-screen password field.
final class SecureInputHotKeys {
    private struct Registration {
        let physical: KeyboardShortcut
        let target: KeyboardShortcut
        let reference: EventHotKeyRef
    }

    private let shortcuts: () -> Set<KeyboardShortcut>
    private let handle: (KeyboardShortcut, Bool) -> Void
    private let cancel: () -> Void
    /// Says when the first hot key is registered and when the last one goes.
    private let registered: (Bool) -> Void
    private var timer: Timer?
    private var screenUse: AnyCancellable?
    private var activation: NSObjectProtocol?
    private var handler: EventHandlerRef?
    static let pollInterval: TimeInterval = 0.5
    private var registrations: [UInt32: Registration] = [:] {
        didSet { if registrations.isEmpty != oldValue.isEmpty { registered(!registrations.isEmpty) } }
    }
    private var requested = Set<KeyboardShortcut>()
    private var held = Set<UInt32>()
    private var frontPID: pid_t?
    private var nextID: UInt32 = 1
    private static let signature: OSType = 0x414F4D53 // AOMS

    // MARK: Pure rules (unit-tested)

    /// True for chords macOS withholds from hot keys during Secure Event Input.
    static func isWithheldDuringSecureInput(_ shortcut: KeyboardShortcut) -> Bool {
        let modifiers = shortcut.modifiers.intersection([.command, .control, .option, .shift, .function])
        return modifiers == [.option] || modifiers == [.option, .shift]
    }

    /// The chord that stands in for a withheld shortcut inside password fields.
    static func secureAlias(for shortcut: KeyboardShortcut) -> KeyboardShortcut? {
        guard isWithheldDuringSecureInput(shortcut) else { return nil }
        return KeyboardShortcut(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers.union(.control))
    }

    /// Physical chord → trigger shortcut. Every requested shortcut keeps its own
    /// chord; withheld ones add an alias unless an explicit binding owns it.
    static func registrationPlan(for shortcuts: Set<KeyboardShortcut>) -> [KeyboardShortcut: KeyboardShortcut] {
        var plan: [KeyboardShortcut: KeyboardShortcut] = [:]
        for shortcut in shortcuts { plan[shortcut] = shortcut }
        for shortcut in shortcuts.sorted(by: { ($0.keyCode, $0.modifiers.rawValue) < ($1.keyCode, $1.modifiers.rawValue) }) {
            guard let alias = secureAlias(for: shortcut), plan[alias] == nil else { continue }
            plan[alias] = shortcut
        }
        return plan
    }

    /// Whether a hot key can stand in for this chord at all: not a plain key,
    /// and not one with fn. 9.2: without one there is nothing to watch for.
    static func canHold(_ shortcut: KeyboardShortcut) -> Bool {
        !shortcut.modifiers.intersection([.command, .control, .option]).isEmpty && !shortcut.modifiers.contains(.function)
    }

    /// Shortcuts to hold as hot keys right now: the ones it can hold during
    /// Secure Input, and none at all outside it or while the screen is locked.
    /// `shortcuts` is only evaluated when something may be registered.
    static func wantedShortcuts(secureInput: Bool, screenLocked: Bool,
                                shortcuts: () -> Set<KeyboardShortcut>) -> Set<KeyboardShortcut> {
        guard secureInput, !screenLocked else { return [] }
        return shortcuts().filter(canHold)
    }

    // MARK: Lifecycle

    init(shortcuts: @escaping () -> Set<KeyboardShortcut>,
         handle: @escaping (KeyboardShortcut, Bool) -> Void,
         cancel: @escaping () -> Void,
         registered: @escaping (Bool) -> Void = { _ in }) {
        self.shortcuts = shortcuts
        self.handle = handle
        self.cancel = cancel
        self.registered = registered
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<SecureInputHotKeys>.fromOpaque(context).takeUnretainedValue()
            guard let hotKey = EventHotKeyID.read(from: event),
                  hotKey.signature == SecureInputHotKeys.signature else { return OSStatus(eventNotHandledErr) }
            return owner.receive(hotKey.id, isDown: GetEventKind(event) == UInt32(kEventHotKeyPressed))
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return }
        // 9.2: and not while the screen is off or locked, where a hot key may
        // never act.
        MainActor.assumeIsolated { screenUse = AOMScreenUse.shared.$isInUse.sink { [weak self] in self?.watch($0) } }
    }

    private func watch(_ inUse: Bool) {
        timer?.invalidate()
        timer = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation); self.activation = nil }
        guard inUse else {
            if !held.isEmpty { cancel(); held.removeAll() }
            unregister()
            steadySince = nil
            return
        }
        // An app switch refreshes at once; the timer now only notices
        // secure input turning on inside the same app (a password field
        // taking focus), so it runs at 2 Hz instead of 4 Hz. The timer
        // keeps the front PID the notification gave: reading
        // `frontmostApplication.processIdentifier` twice a second was a
        // synchronous LaunchServices round trip each time.
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, self.timer != nil else { return }
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self.refresh(front: app?.processIdentifier ?? NSWorkspace.shared.frontmostApplication?.processIdentifier)
            }
        refresh(front: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.refresh(front: self.frontPID)
        }
        // 8.19 perf: a quarter second of slack lets the 2 Hz check share
        // wakeups with the rest of the system.
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 8.19 perf: while Secure Input stays on in the same app (Terminal's
    /// Secure Keyboard Entry can hold it all day) the resolved set is reused
    /// for a few seconds instead of resolving every shortcut twice a second.
    static let steadyReuse: TimeInterval = 5
    private var steadySince: (pid: pid_t?, at: TimeInterval)?

    private func refresh(front pid: pid_t?) {
        if pid != frontPID {
            cancel()
            held.removeAll()
            frontPID = pid
            steadySince = nil
        }
        // Retain registrations through key-up if the action changes secure state.
        guard held.isEmpty else { return }
        let secureInput = IsSecureEventInputEnabled()
        let now = ProcessInfo.processInfo.systemUptime
        if secureInput, let steady = steadySince, steady.pid == pid,
           now - steady.at < Self.steadyReuse { return }
        // The lock cache is enough to decide what to register; `receive`
        // asks the precise probe before acting on a key.
        let wanted = Self.wantedShortcuts(secureInput: secureInput, screenLocked: secureInput && ScreenLock.isLockedForPolling,
                                          shortcuts: shortcuts)
        steadySince = secureInput ? (pid, now) : nil
        guard wanted != requested else { return }
        unregister()
        requested = wanted
        for (physical, target) in Self.registrationPlan(for: wanted) {
            var flags: UInt32 = 0
            if physical.modifiers.contains(.command) { flags |= UInt32(cmdKey) }
            if physical.modifiers.contains(.option) { flags |= UInt32(optionKey) }
            if physical.modifiers.contains(.control) { flags |= UInt32(controlKey) }
            if physical.modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
            let id = nextID
            nextID &+= 1
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(physical.keyCode), flags,
                EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                registrations[id] = Registration(physical: physical, target: target, reference: reference)
            }
        }
    }

    private func receive(_ id: UInt32, isDown: Bool) -> OSStatus {
        guard let registration = registrations[id] else { return OSStatus(eventNotHandledErr) }
        if isDown {
            // The lock can engage between refreshes; never act for it.
            guard IsSecureEventInputEnabled(), !ScreenLock.isLocked, ActionExecutor.activeTextTypingSessions == 0,
                  shortcuts().contains(registration.target), held.insert(id).inserted else { return noErr }
        } else {
            guard held.remove(id) != nil else { return noErr }
        }
        handle(registration.target, isDown)
        return noErr
    }

    func owns(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        registrations.contains { id, registration in
            registration.physical.keyCode == keyCode && (held.contains(id) ||
                registration.physical.modifiers == flags.intersection([.command, .control, .option, .shift, .function]))
        }
    }

    private func unregister() {
        for registration in registrations.values { UnregisterEventHotKey(registration.reference) }
        registrations.removeAll()
        requested.removeAll()
    }

    func stop() {
        screenUse = nil
        timer?.invalidate()
        timer = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation); self.activation = nil }
        unregister()
        held.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }

    deinit { stop() }
}
