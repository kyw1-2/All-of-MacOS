import AOMCore
import AppKit
import Carbon

enum QuickInputSwitchSettings {
    static let enabledKey = "AOMQuickInputSwitch"
    static let holdKey = "AOMQuickInputSwitchHold"
    static let sourceKey = "AOMQuickInputSwitchKey"

    @StoredFlag(QuickInputSwitchSettings.enabledKey) static var isOn: Bool
    /// Held, the key turns Caps Lock on.
    @StoredFlag(QuickInputSwitchSettings.holdKey, fallback: true) static var holdsForCapsLock: Bool

    /// Only Caps Lock itself is held for capitals.
    static var holds: Bool { holdsForCapsLock && source == 0x39 }

    /// The keys that can switch: Caps Lock, right ⌘ and ⌥, and 한/영 of a Korean keyboard.
    static let keys: [HIDKey] = [0x39, 0xE7, 0xE6, 0x90].compactMap { usage in HIDKey.catalog.first { $0.usage == usage } }

    static var source: UInt32 {
        get {
            let stored = (UserDefaults.standard.object(forKey: sourceKey) as? NSNumber)?.uint32Value
            return keys.contains { $0.usage == stored } ? stored! : 0x39
        }
        set { UserDefaults.standard.set(NSNumber(value: newValue), forKey: sourceKey) }
    }
}

/// 9.4: "Switch at once". The key changes the input source as it goes down,
/// and what is typed during the change waits for it, so no letter lands in the
/// language just left. `InputRemapService` gives the key a code macOS has no
/// use for; `QuickInputSwitchTap` takes it from there; the change itself is
/// macOS's own shortcut, which reaches the app in front the way ⌃Space does.
/// The key is macOS's again whenever AOM can't answer it: without
/// Accessibility, on the lock screen, in another account and after AOM.
@MainActor
final class QuickInputSwitcher: ObservableObject {
    static let shared = QuickInputSwitcher()

    /// The key `InputRemapService` gives to the tap, nil while it is macOS's.
    nonisolated static let mappedKey = AOMLocked<UInt32?>(nil)

    /// Why the switch can't work, for Settings.
    @Published private(set) var trouble: QuickInputSwitchPolicy.Trouble?

    private var tap: QuickInputSwitchTap?
    private let activeTap = AOMLocked<UUID?>(nil)
    private var hotKey: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var sourceNews: UUID?
    /// The screen is locked or another account is in front: the key is macOS's there.
    private var away = false

    /// The source in use, and the one before it.
    private var current: String?
    private var last: String?
    private var watch: (number: Int, from: String?, until: TimeInterval)?
    private var watchTimer: Timer?

    /// "Select the previous input source" of System Settings › Keyboard Shortcuts,
    /// read at the start; nil where it is off. The input thread presses it
    /// itself, so a busy AOM doesn't hold up the change.
    private nonisolated static let shortcut = AOMLocked<SymbolicHotKey?>(nil)

    // MARK: On and off

    /// Launch, and every change of a setting it depends on.
    func apply() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let settings = QuickInputSwitchSettings.self
        guard settings.isOn else {
            trouble = nil
            stop()
            observers.forEach { $0.removeObserver($1) }
            observers = []
            return
        }
        observe()
        trouble = Self.troubleNow()
        guard trouble == nil, !away else { stop(); return }
        if tap?.isValid == false { closeTap() }
        if let tap { tap.follow(holds: settings.holds); tap.enableIfOff() } else { openTap() }
        guard tap != nil else { trouble = .accessibility; stop(); return }
        let shortcut = SymbolicHotKeys.hotKey(id: Self.previousSourceID, in: SymbolicHotKeys.load())
            ?? SymbolicHotKey(id: Self.previousSourceID, keyCode: UInt16(kVK_Space), flags: .maskControl, isEnabled: true, isConfigured: false)
        Self.shortcut.value = shortcut.isEnabled ? shortcut : nil
        if sourceNews == nil {
            current = InputSources.currentID()
            sourceNews = InputSourceChangeHub.shared.subscribe { [weak self] in self?.sourceChanged() }
        }
        registerHotKey()
        give(settings.source)
    }

    static func troubleNow() -> QuickInputSwitchPolicy.Trouble? {
        QuickInputSwitchPolicy.trouble(sources: InputSources.enabled().count, source: QuickInputSwitchSettings.source,
                                       hyperSource: InputRemapSettings.hyperEnabled ? InputRemapSettings.hyperSource : nil,
                                       trusted: AXIsProcessTrusted())
    }

    /// Quit: `InputRemapService` gives the keys back itself.
    func stopForQuit() {
        Self.mappedKey.value = nil
        closeTap()
    }

    private func stop() {
        give(nil)
        closeTap()
        unregisterHotKey()
        if let sourceNews { InputSourceChangeHub.shared.unsubscribe(sourceNews); self.sourceNews = nil }
    }

    private func give(_ key: UInt32?) {
        guard Self.mappedKey.value != key else { return }
        // Caps Lock left on would stay on: its key no longer turns it off.
        if key == 0x39, NSEvent.modifierFlags.contains(.capsLock) { SyntheticInput.toggleCapsLock() }
        Self.mappedKey.value = key
        InputRemapService.shared.apply()
    }

    private func openTap() {
        let ticket = UUID(), active = activeTap
        active.value = ticket
        let next = QuickInputSwitchTap(holds: QuickInputSwitchSettings.holds, start: { number in
            guard active.value == ticket else { return }
            let pressed = QuickInputSwitcher.pressShortcut()
            DispatchQueue.main.async {
                guard active.value == ticket else { return }
                MainActor.assumeIsolated { QuickInputSwitcher.shared.change(number, pressed: pressed) }
            }
        }, capsLock: { on in
            DispatchQueue.main.async {
                guard active.value == ticket else { return }
                MainActor.assumeIsolated { QuickInputSwitcher.shared.setCapsLock(on) }
            }
        })
        guard next.open() else { active.value = nil; return }
        tap = next
    }

    private func closeTap() {
        activeTap.value = nil
        endWatch()
        tap?.close()
        tap = nil
    }

    /// Like the Hyper key's: a tap that macOS ended is made again, and while
    /// there is none the key goes back.
    private func observe() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter, session = DistributedNotificationCenter.default()
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (QuickInputSwitcher) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    change(self)
                    self.apply()
                }
            }))
        }
        on(.default, PermissionWatchdog.accessibilityLost) { _ in }
        on(.default, PermissionWatchdog.accessibilityRecovered) { _ in }
        on(workspace, NSWorkspace.didWakeNotification) { _ in }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.away = true }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.away = false }
        on(session, Notification.Name("com.apple.screenIsLocked")) { $0.away = true }
        on(session, Notification.Name("com.apple.screenIsUnlocked")) { $0.away = false }
    }

    // MARK: Changing the source

    static let previousSourceID = 60

    /// The change the tap waits for has begun (or begins here, without macOS's
    /// shortcut); the tap hears when it is done.
    private func change(_ number: Int, pressed: Bool) {
        // Not read again: it may have changed on the way here.
        let from = current
        watch = (number, from, ProcessInfo.processInfo.systemUptime + QuickInputSwitchPolicy.patience)
        if !pressed { selectOther(than: from) }
        guard watchTimer == nil else { return }
        let timer = Timer(timeInterval: QuickInputSwitchPolicy.lookInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    /// False where the shortcut is off. From any thread.
    private nonisolated static func pressShortcut() -> Bool {
        guard let shortcut = shortcut.value else { return false }
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: down) else { return false }
            event.flags = shortcut.flags
            event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
            event.post(tap: .cghidEventTap)
        }
        return true
    }

    private func selectOther(than id: String?) {
        guard let next = QuickInputSwitchPolicy.other(than: id, last: last, in: InputSources.enabled().map(\.id)) else { return }
        _ = InputSources.select(next)
    }

    private func switchNow() {
        if !Self.pressShortcut() { selectOther(than: InputSources.currentID() ?? current) }
    }

    private func look() {
        guard let watch else { endWatch(); return }
        let now = InputSources.currentID()
        if now != watch.from {
            remember(now)
            let tap = tap, number = watch.number
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + QuickInputSwitchPolicy.grace) { tap?.finished(number) }
            endWatch()
        } else if ProcessInfo.processInfo.systemUptime > watch.until {
            endWatch()
        }
    }

    private func endWatch() {
        watch = nil
        watchTimer?.invalidate()
        watchTimer = nil
    }

    private func sourceChanged() {
        if watch != nil { look() }
        remember(InputSources.currentID())
    }

    private func remember(_ now: String?) {
        guard now != current else { return }
        last = current
        current = now
    }

    // MARK: Caps Lock

    /// Held for capitals: the press had already changed the source, and capitals are Latin.
    private func setCapsLock(_ on: Bool) {
        if on, QuickInputSwitchPolicy.returnsToLatin(currentIsLatin: InputSources.currentIsLatin) {
            switchNow()
        }
        guard NSEvent.modifierFlags.contains(.capsLock) != on else { return }
        SyntheticInput.toggleCapsLock()
    }

    // MARK: Password fields

    /// While a password field or a terminal keeps its keys to itself no tap
    /// sees them. A hot key still arrives: the source changes, and nothing waits.
    private func registerHotKey() {
        guard hotKey == nil else { return }
        if hotKeyHandler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                guard let event, let id = EventHotKeyID.read(from: event),
                      id.signature == QuickInputSwitcher.hotKeySignature else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated { QuickInputSwitcher.shared.switchNow() }
                return noErr
            }, 1, &spec, nil, &hotKeyHandler)
        }
        RegisterEventHotKey(UInt32(QuickInputSwitchPolicy.keyCode), 0, EventHotKeyID(signature: Self.hotKeySignature, id: 1),
                            GetApplicationEventTarget(), 0, &hotKey)
    }

    private nonisolated static let hotKeySignature: OSType = 0x414F_4D51 // AOMQ

    private func unregisterHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler); self.hotKeyHandler = nil }
    }
}

extension InputSources {
    /// The source in use types Latin letters, as ABC does.
    static var currentIsLatin: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else { return true }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
    }
}
