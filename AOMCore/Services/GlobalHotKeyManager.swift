import AppKit
import Carbon.HIToolbox
import Combine

/// The shortcut that opens ⌘K from any app (6.5, Raycast's launcher key).
/// ⌥Space by default. ⌘Space is opt-in when Spotlight has released it.
/// ⌃Space and ⌃⌥Space stay available for switching input sources.
public enum AOMLauncherShortcut: String, CaseIterable, Identifiable {
    case optionSpace, commandSpace, commandShiftSpace, optionCommandSpace, off

    public static let defaultsKey = "AOMLauncherShortcut"

    public static var current: AOMLauncherShortcut {
        get { AOMLauncherShortcut(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .optionSpace }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    /// Carbon modifier mask, or nil when off.
    public var carbonModifiers: UInt32? {
        switch self {
        case .optionSpace: return UInt32(optionKey)
        case .commandSpace: return UInt32(cmdKey)
        case .commandShiftSpace: return UInt32(cmdKey | shiftKey)
        case .optionCommandSpace: return UInt32(optionKey | cmdKey)
        case .off: return nil
        }
    }

    public var keyCode: UInt32 { UInt32(kVK_Space) }

    public var displayString: String {
        switch self {
        case .optionSpace: return "⌥Space"
        case .commandSpace: return "⌘Space"
        case .commandShiftSpace: return "⇧⌘Space"
        case .optionCommandSpace: return "⌥⌘Space"
        case .off: return "Off"
        }
    }

    /// Carbon can accept a nonexclusive registration even when the system
    /// will consume the key. Check the live symbolic shortcuts, not a saved
    /// preference ID: Spotlight can be reassigned or turned off.
    static func systemUsesCommandSpace(_ keys: [[String: Any]]) -> Bool {
        keys.contains { key in
            (key[kHISymbolicHotKeyEnabled] as? Bool) == true
                && (key[kHISymbolicHotKeyCode] as? Int) == Int(kVK_Space)
                && (key[kHISymbolicHotKeyModifiers] as? Int) == Int(cmdKey)
        }
    }

    /// A read-only check for Settings and Welcome. A negative answer says
    /// nothing about another app's Carbon registration; never name an owner
    /// based solely on a key combination. nil means the query failed.
    @MainActor public static var systemReservesCommandSpace: Bool? {
        let result = checkCommandSpace()
        if result == noErr { return false }
        if result == OSStatus(eventHotKeyExistsErr) { return true }
        return nil
    }

    @MainActor static func checkCommandSpace() -> OSStatus {
        var records: Unmanaged<CFArray>?
        let result = CopySymbolicHotKeys(&records)
        guard result == noErr else { return result }
        guard let keys = records?.takeRetainedValue() as? [[String: Any]] else { return OSStatus(paramErr) }
        return systemUsesCommandSpace(keys) ? OSStatus(eventHotKeyExistsErr) : noErr
    }
}

/// Acquire the replacement before releasing a working key. Tests use plain
/// tokens to exercise the same transaction without registering live shortcuts.
struct LauncherHotKeyBinding<Token> {
    private var active: (shortcut: AOMLauncherShortcut, token: Token)?
    var registeredShortcut: AOMLauncherShortcut? { active?.shortcut }
    var registeredToken: Token? { active?.token }

    init() {}

    mutating func apply(_ shortcut: AOMLauncherShortcut,
                        checkCommandSpace: () -> OSStatus,
                        register: (UInt32, UInt32, OptionBits) -> (OSStatus, Token?),
                        unregister: (Token) -> Void,
                        remember: (AOMLauncherShortcut) -> Void) -> GlobalHotKeyManager.Status {
        guard let modifiers = shortcut.carbonModifiers else {
            stop(unregister: unregister)
            remember(.off)
            return .off
        }
        if active?.shortcut == shortcut { return .active }
        if shortcut == .commandSpace {
            let result = checkCommandSpace()
            guard result == noErr else { return .failed(result) }
        }
        let options = shortcut == .commandSpace ? OptionBits(kEventHotKeyExclusive) : 0
        let (result, token) = register(shortcut.keyCode, modifiers, options)
        guard result == noErr, let token else { return .failed(result == noErr ? OSStatus(paramErr) : result) }
        stop(unregister: unregister)
        active = (shortcut, token)
        remember(shortcut)
        return .active
    }

    mutating func stop(unregister: (Token) -> Void) {
        if let active { unregister(active.token) }
        active = nil
    }
}

/// Carbon queues the registration's identifier in each key event. Never
/// reuse an identifier after dropping its binding: the old event may still
/// be waiting to execute on main.
struct HotKeyEventIdentity {
    enum Route: Equatable { case launcher, quickEntry }
    private var last: UInt32 = 0

    mutating func issue() -> UInt32? {
        guard last < UInt32.max else { return nil }
        last += 1
        return last
    }

    static func route(_ number: UInt32, launcher: UInt32?, quickEntry: UInt32?) -> Route? {
        if launcher == number { return .launcher }
        if quickEntry == number { return .quickEntry }
        return nil
    }
}

/// A system-wide hot key through Carbon's `RegisterEventHotKey`: it needs no
/// Accessibility or Input Monitoring permission, works while AOM is in the
/// background or another app is full screen, and the key press is consumed,
/// so ⌥Space never types a non-breaking space into the front app.
@MainActor
public final class GlobalHotKeyManager: ObservableObject {
    public static let shared = GlobalHotKeyManager()

    /// The status of the saved key. A rejected replacement returns its own
    /// failure to Settings without hiding a key that's still working.
    public enum Status: Equatable { case off, active, failed(OSStatus) }
    public private(set) var status: Status = .off

    /// Registration can succeed at startup or on Retry without changing
    /// defaults. Hints must follow the token, not the last requested key.
    @Published public private(set) var registeredLauncher: AOMLauncherShortcut?

    private let signature: OSType = 0x414F_4D4C // 'AOML'
    private struct Registration {
        let reference: EventHotKeyRef
        let number: UInt32
    }
    private var identities = HotKeyEventIdentity()
    private var launcher = LauncherHotKeyBinding<Registration>()
    private var handlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?

    private init() {}

    public func start(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
        installHandler()
        apply(AOMLauncherShortcut.current)
    }

    /// Only persist a working key or an explicit opt-out.
    @discardableResult
    public func apply(_ shortcut: AOMLauncherShortcut) -> Status {
        if handlerRef == nil, onTrigger != nil { installHandler() }
        let ready = handlerRef != nil && onTrigger != nil
        let number = identities.issue()
        let signature = signature
        let attempt = launcher.apply(
            shortcut, checkCommandSpace: { AOMLauncherShortcut.checkCommandSpace() },
            register: { code, flags, options in
                guard ready, let number else { return (OSStatus(eventNotHandledErr), nil) }
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: signature, id: number)
                let result = RegisterEventHotKey(code, flags, id, GetApplicationEventTarget(), options, &ref)
                return (result, ref.map { Registration(reference: $0, number: number) })
            },
            unregister: { _ = UnregisterEventHotKey($0.reference) },
            remember: { AOMLauncherShortcut.current = $0 }
        )
        if case .failed(let code) = attempt {
            if shortcut == .current { status = attempt }
            GestureLog.shared.logFromAnyThread("Launcher shortcut \(shortcut.displayString) not registered (\(code))", level: .error)
        } else {
            status = attempt
        }
        if registeredLauncher != launcher.registeredShortcut {
            registeredLauncher = launcher.registeredShortcut
        }
        return attempt
    }

    // MARK: 7.23 Quick Entry (a second Carbon hot key)

    private var quickEntry = QuickEntryHotKeyBinding<Registration>()
    private var onQuickEntry: (() -> Void)?
    public private(set) var quickEntryStatus: Status = .off
    @Published public private(set) var registeredQuickEntry: QuickEntryShortcut?

    public func startQuickEntry(onTrigger: @escaping () -> Void) {
        onQuickEntry = onTrigger
        installHandler()
        applyQuickEntry(QuickEntryShortcut.current)
    }

    @discardableResult
    public func applyQuickEntry(_ shortcut: QuickEntryShortcut) -> Status {
        if handlerRef == nil, onQuickEntry != nil { installHandler() }
        let ready = handlerRef != nil && onQuickEntry != nil
        let number = identities.issue()
        let signature = signature
        let launcherKey = registeredLauncher
        let attempt = quickEntry.apply(
            shortcut,
            register: { code, flags in
                guard ready, let number else { return (OSStatus(eventNotHandledErr), nil) }
                if let launcherKey, launcherKey.keyCode == code, launcherKey.carbonModifiers == flags {
                    return (OSStatus(eventHotKeyExistsErr), nil)
                }
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: signature, id: number)
                let result = RegisterEventHotKey(code, flags, id, GetApplicationEventTarget(), 0, &ref)
                return (result, ref.map { Registration(reference: $0, number: number) })
            },
            unregister: { _ = UnregisterEventHotKey($0.reference) },
            remember: { QuickEntryShortcut.current = $0 }
        )
        if case .failed(let code) = attempt {
            if shortcut == .current { quickEntryStatus = attempt }
            GestureLog.shared.logFromAnyThread("Quick Entry shortcut \(shortcut.displayString) not registered (\(code))", level: .error)
        } else {
            quickEntryStatus = attempt
        }
        if registeredQuickEntry != quickEntry.registeredShortcut {
            registeredQuickEntry = quickEntry.registeredShortcut
        }
        return attempt
    }

    public func stop() {
        launcher.stop { _ = UnregisterEventHotKey($0.reference) }
        quickEntry.stop { _ = UnregisterEventHotKey($0.reference) }
        onTrigger = nil
        onQuickEntry = nil
        quickEntryStatus = .off
        registeredQuickEntry = nil
        if let handlerRef { RemoveEventHandler(handlerRef); self.handlerRef = nil }
        status = .off
        registeredLauncher = nil
    }

    /// A diagnostic pins the actual registration number; replacing a key
    /// cannot redirect an explanation to its new binding.
    public var launcherDiagnosticTarget: ShortcutDiagnosticSession.Target { .launcher(launcher.registeredToken?.number) }
    public var quickEntryDiagnosticTarget: ShortcutDiagnosticSession.Target { .quickEntry(quickEntry.registeredToken?.number) }

    private func deliver(_ number: UInt32, diagnostic: ShortcutDiagnosticSession.Ticket?) {
        let recorder = ShortcutDiagnosticSession.shared
        recorder.note(diagnostic, .matched)
        switch HotKeyEventIdentity.route(number, launcher: launcher.registeredToken?.number,
                                         quickEntry: quickEntry.registeredToken?.number) {
        case .launcher:
            recorder.note(diagnostic, .dispatched)
            onTrigger?()
        case .quickEntry:
            recorder.note(diagnostic, .dispatched)
            onQuickEntry?()
        case nil: recorder.note(diagnostic, .changed)
        }
    }

    private func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context -> OSStatus in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            guard let id = EventHotKeyID.read(from: event), id.signature == 0x414F_4D4C else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(context).takeUnretainedValue()
            let number = id.id
            let diagnostic = ShortcutDiagnosticSession.shared.forCarbon(number)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { manager.deliver(number, diagnostic: diagnostic) }
            }
            return noErr
        }, 1, &spec, context, &handlerRef)
        if result != noErr {
            GestureLog.shared.logFromAnyThread("Launcher hot key handler not installed (\(result))", level: .error)
        }
    }
}

extension AOMLauncherShortcut {
    /// 6.7 (report L5): the launcher's key is shown (empty launcher, menu bar
    /// panel) only while the registration really holds; a key another app
    /// took is not advertised as the way in.
    @MainActor public static var isRegistered: Bool {
        GlobalHotKeyManager.shared.registeredLauncher == current
    }
}

/// 7.23: the Quick Entry key. ⌃⌥Space (the report's pick) is not offered:
/// macOS uses it to switch input sources, which Korean typing depends on.
public enum QuickEntryShortcut: String, CaseIterable, Identifiable {
    case controlOptionN, optionShiftSpace, controlOptionJ, off

    public static let defaultsKey = "AOMQuickEntryShortcut"

    public static var current: QuickEntryShortcut {
        get { QuickEntryShortcut(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .controlOptionN }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    public var carbonModifiers: UInt32? {
        switch self {
        case .controlOptionN, .controlOptionJ: return UInt32(controlKey | optionKey)
        case .optionShiftSpace: return UInt32(optionKey | shiftKey)
        case .off: return nil
        }
    }

    public var keyCode: UInt32 {
        switch self {
        case .controlOptionN: return UInt32(kVK_ANSI_N)
        case .controlOptionJ: return UInt32(kVK_ANSI_J)
        case .optionShiftSpace, .off: return UInt32(kVK_Space)
        }
    }

    public var displayString: String {
        switch self {
        case .controlOptionN: return "⌃⌥N"
        case .optionShiftSpace: return "⌥⇧Space"
        case .controlOptionJ: return "⌃⌥J"
        case .off: return "Off"
        }
    }
}

/// Keep the existing shortcut alive until the replacement has a real
/// registration. A failed attempt is not a preference change.
struct QuickEntryHotKeyBinding<Token> {
    private var active: (shortcut: QuickEntryShortcut, token: Token)?
    var registeredShortcut: QuickEntryShortcut? { active?.shortcut }
    var registeredToken: Token? { active?.token }

    init() {}

    mutating func apply(_ shortcut: QuickEntryShortcut,
                        register: (UInt32, UInt32) -> (OSStatus, Token?),
                        unregister: (Token) -> Void,
                        remember: (QuickEntryShortcut) -> Void) -> GlobalHotKeyManager.Status {
        guard let modifiers = shortcut.carbonModifiers else {
            stop(unregister: unregister)
            remember(.off)
            return .off
        }
        if registeredShortcut == shortcut { return .active }
        let (result, token) = register(shortcut.keyCode, modifiers)
        guard result == noErr, let token else { return .failed(result == noErr ? OSStatus(paramErr) : result) }
        stop(unregister: unregister)
        active = (shortcut, token)
        remember(shortcut)
        return .active
    }

    mutating func stop(unregister: (Token) -> Void) {
        if let active { unregister(active.token) }
        active = nil
    }
}

/// 7.23 (DeepSeek design reference §2.1, Things' three shortcut messages):
/// a shortcut that can't be used says what, why and what to do, in that order.
public struct ShortcutClashMessage: Equatable {
    public let title: String
    public let why: String
    public let fix: String

    public static func make(_ shortcut: String, status: GlobalHotKeyManager.Status, launcher: String? = nil) -> ShortcutClashMessage? {
        guard case .failed(let code) = status else { return nil }
        let why: String
        if let launcher, code == OSStatus(eventHotKeyExistsErr) {
            why = "AOM's \(launcher) already uses it."
        } else if shortcut == AOMLauncherShortcut.commandSpace.displayString, code == OSStatus(eventHotKeyExistsErr) {
            return ShortcutClashMessage(title: "\(shortcut) is in use",
                                        why: "Check System Settings › Keyboard › Keyboard Shortcuts › Spotlight.",
                                        fix: "Change \(shortcut) there or in the app using it, then retry")
        } else if code == OSStatus(eventHotKeyExistsErr) {
            why = "Another app already registered it (Raycast, Alfred and ChatGPT often do)."
        } else {
            why = "macOS refused it (error \(code))."
        }
        return ShortcutClashMessage(title: "\(shortcut) can't be used", why: why, fix: "Pick another shortcut, or change it in the other app")
    }
}

extension EventHotKeyID {
    public static func read(from event: EventRef) -> EventHotKeyID? {
        var id = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        return status == noErr ? id : nil
    }
}
