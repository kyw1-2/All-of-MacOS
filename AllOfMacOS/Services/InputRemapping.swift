import AOMCore
import AppKit
import Carbon
import os

private let remapLog = AOMApp.log("key-remap")

// BetterTouchTool-style keyboard remapping, a Hyper key and wheel-only scroll
// reversal. Remaps go through `hidutil` (Apple TN2450): they work at the HID
// level, so Caps Lock stops toggling and secure text fields see them too. AOM
// only ever adds and removes the pairs it owns, and removes them when it quits.

/// A key on the HID keyboard page (usage page 7) that AOM offers for remapping.
struct HIDKey: Identifiable, Hashable {
    let usage: UInt32
    let title: String
    var id: UInt32 { usage }

    static let catalog: [HIDKey] = [
        HIDKey(usage: 0x39, title: "Caps Lock"), HIDKey(usage: 0x29, title: "Escape"),
        HIDKey(usage: 0x2B, title: "Tab"), HIDKey(usage: 0x28, title: "Return"),
        HIDKey(usage: 0x2A, title: "Delete"), HIDKey(usage: 0x4C, title: "Forward Delete"),
        HIDKey(usage: 0x35, title: "` Grave Accent"), HIDKey(usage: 0x64, title: "§ ISO Section"),
        HIDKey(usage: 0xE0, title: "Left Control"), HIDKey(usage: 0xE1, title: "Left Shift"),
        HIDKey(usage: 0xE2, title: "Left Option"), HIDKey(usage: 0xE3, title: "Left Command"),
        HIDKey(usage: 0xE4, title: "Right Control"), HIDKey(usage: 0xE5, title: "Right Shift"),
        HIDKey(usage: 0xE6, title: "Right Option"), HIDKey(usage: 0xE7, title: "Right Command"),
        HIDKey(usage: 0x90, title: "한/영 (Lang 1)"), HIDKey(usage: 0x91, title: "한자 (Lang 2)"),
        HIDKey(usage: 0x65, title: "Menu"),
        HIDKey(usage: 0x4A, title: "Home"), HIDKey(usage: 0x4D, title: "End"),
        HIDKey(usage: 0x4B, title: "Page Up"), HIDKey(usage: 0x4E, title: "Page Down"),
        HIDKey(usage: 0x68, title: "F13"), HIDKey(usage: 0x69, title: "F14"), HIDKey(usage: 0x6A, title: "F15"),
        HIDKey(usage: 0x6B, title: "F16"), HIDKey(usage: 0x6C, title: "F17"), HIDKey(usage: 0x6D, title: "F18"),
        HIDKey(usage: 0x6E, title: "F19"), HIDKey(usage: 0x6F, title: "F20")
    ]

    /// Keys that make sense as the physical Hyper key.
    static let hyperSources: [HIDKey] = catalog.filter { [0x39, 0xE4, 0xE6, 0xE7, 0x35, 0x64, 0x90].contains($0.usage) }

    static func title(_ usage: UInt32) -> String {
        catalog.first { $0.usage == usage }?.title ?? String(format: "Key 0x%02X", usage)
    }
}

struct KeyRemap: Codable, Hashable, Identifiable {
    var id = UUID()
    var from: UInt32
    var to: UInt32
}

/// One UserKeyMapping entry; both values are 0x7_0000_0000 | usage.
struct HIDMappingPair: Codable, Hashable {
    var src: UInt64
    var dst: UInt64
}

enum HIDKeyMapping {
    static let keyboardPage: UInt64 = 0x7_0000_0000
    static let f18: UInt32 = 0x6D

    static func pair(_ from: UInt32, _ to: UInt32) -> HIDMappingPair {
        HIDMappingPair(src: keyboardPage | UInt64(from), dst: keyboardPage | UInt64(to))
    }

    /// The pairs AOM wants: the user's table plus source → F18 for the Hyper
    /// key. The Hyper key wins its source, the last remap wins any other
    /// source, and identity mappings are dropped. 9.4: the key that switches
    /// input sources at once goes to its tap, unless it is the Hyper key.
    static func desired(remaps: [KeyRemap], hyperSource: UInt32?, inputSwitch: UInt32? = nil) -> [HIDMappingPair] {
        var bySource: [UInt32: UInt32] = [:]
        var order: [UInt32] = []
        for remap in remaps where remap.from != remap.to {
            if bySource[remap.from] == nil { order.append(remap.from) }
            bySource[remap.from] = remap.to
        }
        for (source, key) in [(inputSwitch, QuickInputSwitchPolicy.hidUsage), (hyperSource, f18)] {
            guard let source else { continue }
            if bySource[source] == nil { order.append(source) }
            bySource[source] = key
        }
        return order.compactMap { from in bySource[from].map { pair(from, $0) } }
    }

    /// Everything already mapped, minus what AOM applied earlier and any
    /// other entry for a source AOM now maps, plus AOM's pairs. Entries other
    /// tools made for other keys are kept.
    ///
    /// 7.2.2 (audit B24): it also remembers what AOM's pairs
    /// replaced. Someone's Caps Lock → Escape displaced by the Hyper key
    /// (Caps Lock → F18) used to be gone for good once AOM let the key go.
    /// Now it comes back when AOM stops mapping that key — but only while the
    /// key still holds AOM's own pair (a mapping someone set since wins).
    static func plan(current: [HIDMappingPair], previouslyOwned: [HIDMappingPair], displaced: [HIDMappingPair],
                     desired: [HIDMappingPair]) -> (pairs: [HIDMappingPair], displaced: [HIDMappingPair]) {
        let owned = Set(previouslyOwned)
        let sources = Set(desired.map(\.src))
        var seen = Set<HIDMappingPair>()
        let kept = current.filter { !owned.contains($0) && !sources.contains($0.src) && seen.insert($0).inserted }
        // Still replaced: what was displaced before (unless someone mapped the
        // key again since — then that newer pair is what AOM replaces now).
        var stillDisplaced: [UInt64: HIDMappingPair] = [:]
        for pair in displaced where sources.contains(pair.src) { stillDisplaced[pair.src] = pair }
        // A matching pair that predates AOM must also survive giving the
        // key back. Only a pair we already owned is ours to forget.
        for pair in current where !owned.contains(pair) && sources.contains(pair.src) {
            stillDisplaced[pair.src] = pair
        }
        let ownedSources = Set(current.filter { owned.contains($0) }.map(\.src))
        let foreignSources = Set(current.filter { !owned.contains($0) }.map(\.src))
        let restored = displaced.filter { !sources.contains($0.src) && ownedSources.contains($0.src) && !foreignSources.contains($0.src) }
        let remembered = desired.compactMap { stillDisplaced[$0.src] }
        return (kept + restored + desired, remembered)
    }

    /// Distinct pairs in `hidutil property --get UserKeyMapping` output, which
    /// lists one plist-style array per HID service.
    static func parse(_ output: String) -> [HIDMappingPair] {
        var result: [HIDMappingPair] = []
        var seen = Set<HIDMappingPair>()
        for block in output.components(separatedBy: "{").dropFirst() {
            let body = block.components(separatedBy: "}").first ?? ""
            func value(_ key: String) -> UInt64? {
                guard let range = body.range(of: key) else { return nil }
                let digits = body[range.upperBound...].drop { !$0.isNumber }.prefix { $0.isNumber }
                return UInt64(digits)
            }
            guard let src = value("HIDKeyboardModifierMappingSrc"), let dst = value("HIDKeyboardModifierMappingDst") else { continue }
            let pair = HIDMappingPair(src: src, dst: dst)
            if seen.insert(pair).inserted { result.append(pair) }
        }
        return result
    }

    static func json(_ pairs: [HIDMappingPair]) -> String {
        let entries = pairs.map { "{\"HIDKeyboardModifierMappingSrc\":\($0.src),\"HIDKeyboardModifierMappingDst\":\($0.dst)}" }
        return "{\"UserKeyMapping\":[\(entries.joined(separator: ","))]}"
    }
}

enum InputRemapSettings {
    private static let d = UserDefaults.standard

    static var remaps: [KeyRemap] {
        get {
            guard let data = d.data(forKey: "AOMKeyRemaps"), let list = try? JSONDecoder().decode([KeyRemap].self, from: data) else { return [] }
            return Array(list.prefix(32))
        }
        set { d.set(try? JSONEncoder().encode(Array(newValue.prefix(32))), forKey: "AOMKeyRemaps") }
    }
    @StoredFlag("AOMHyperKeyEnabled") static var hyperEnabled: Bool
    static var hyperSource: UInt32 {
        get { (d.object(forKey: "AOMHyperKeySource") as? NSNumber)?.uint32Value ?? 0x39 }
        set { d.set(NSNumber(value: newValue), forKey: "AOMHyperKeySource") }
    }
    /// Tapping the Hyper key alone sends Escape.
    @StoredFlag("AOMHyperKeyTapEscape", fallback: true) static var hyperTapEscape: Bool
    @StoredFlag("AOMReverseMouseWheel") static var reverseMouseWheel: Bool
    @StoredFlag("AOMReverseTouchScroll") static var reverseTouchScroll: Bool
    /// 8.0.2: what the mouse wheel's horizontal axis does (Scroll Reverser's HorizontalMode).
    static var horizontalScrollMode: HorizontalScrollMode {
        get { HorizontalScrollMode(rawValue: d.integer(forKey: "AOMHorizontalScrollMode")) ?? .matchVertical }
        set { d.set(newValue.rawValue, forKey: "AOMHorizontalScrollMode") }
    }

    static var scrollExceptions: [String] {
        get { d.stringArray(forKey: "AOMScrollExceptions") ?? [] }
        set { d.set(newValue, forKey: "AOMScrollExceptions") }
    }

    /// Restore the known UGREEN 2B89:0912 relative AC Pan thumb wheel.
    /// Enabled by default only on that exact receiver; other mice are ignored.
    @StoredFlag("AOMUGREENThumbWheel", fallback: true) static var ugreenThumbWheel: Bool
    /// Prefer actual UGREEN thumb-wheel volume on this known receiver.
    /// Disable to restore the previous horizontal-scroll fallback.
    @StoredFlag("AOMUGREENThumbWheelVolume", fallback: true) static var ugreenThumbWheelVolume: Bool
    /// Default inverted for the 2B89:0912 side wheel; user can switch it back.
    @StoredFlag("AOMUGREENThumbWheelReversed", fallback: true) static var ugreenThumbWheelReversed: Bool
    @StoredFlag("AOMSmoothMouseWheel") static var smoothMouseWheel: Bool
    /// 8.0.2: apps where the wheel is passed through unsmoothed (games, DAWs).
    static var smoothScrollExceptions: [String] {
        get { d.stringArray(forKey: "AOMSmoothScrollExceptions") ?? [] }
        set { d.set(newValue, forKey: "AOMSmoothScrollExceptions") }
    }
    @StoredFlag("AOMLinearMouse") static var linearMouse: Bool
    /// 9.5: the speed each mouse and trackpad was given, by `PointerAcceleration.Device.id`.
    static let pointerSpeedsKey = "AOMPointerSpeeds"
    static var pointerSpeeds: [String: Double] {
        get { d.dictionary(forKey: pointerSpeedsKey) as? [String: Double] ?? [:] }
        set { d.set(newValue, forKey: pointerSpeedsKey) }
    }
    /// Exactly what AOM last applied, so it can take only its own pairs back.
    static var ownedPairs: [HIDMappingPair] {
        get {
            guard let data = d.data(forKey: "AOMKeyRemapOwnedPairs") else { return [] }
            return (try? JSONDecoder().decode([HIDMappingPair].self, from: data)) ?? []
        }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "AOMKeyRemapOwnedPairs") }
    }
    /// 7.2.2: the pairs AOM's own replaced, given back when AOM lets go.
    static var displacedPairs: [HIDMappingPair] {
        get {
            guard let data = d.data(forKey: "AOMKeyRemapDisplacedPairs") else { return [] }
            return (try? JSONDecoder().decode([HIDMappingPair].self, from: data)) ?? []
        }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "AOMKeyRemapDisplacedPairs") }
    }
}

/// Applies the settings: hidutil pairs, the Hyper key tap and the wheel tap.
final class InputRemapService {
    static let shared = InputRemapService()
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.key-remap")
    private let runHidutil: ([String]) -> String?
    private let loadOwned: () -> [HIDMappingPair]
    private let saveOwned: ([HIDMappingPair]) -> Void
    private let loadDisplaced: () -> [HIDMappingPair]
    private let saveDisplaced: ([HIDMappingPair]) -> Void
    /// Why the last mapping wasn't taken, for the person. On `queue`.
    private(set) var lastError: String?

    /// The hidutil runner and the owned-pairs store are injectable so the
    /// quit path can be tested without touching the real HID mapping.
    init(hidutil: @escaping ([String]) -> String? = InputRemapService.hidutil,
         loadOwned: @escaping () -> [HIDMappingPair] = { InputRemapSettings.ownedPairs },
         saveOwned: @escaping ([HIDMappingPair]) -> Void = { InputRemapSettings.ownedPairs = $0 },
         loadDisplaced: @escaping () -> [HIDMappingPair] = { InputRemapSettings.displacedPairs },
         saveDisplaced: @escaping ([HIDMappingPair]) -> Void = { InputRemapSettings.displacedPairs = $0 }) {
        self.runHidutil = hidutil
        self.loadOwned = loadOwned
        self.saveOwned = saveOwned
        self.loadDisplaced = loadDisplaced
        self.saveDisplaced = saveDisplaced
    }

    /// Launch, settings change, wake. Does nothing at all for a user who never
    /// turned remapping on and has nothing left over from an earlier run.
    /// Isolated previews and tests never touch the real HID mapping or taps.
    func apply() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        let desired = HIDKeyMapping.desired(remaps: InputRemapSettings.remaps,
                                            hyperSource: InputRemapSettings.hyperEnabled ? InputRemapSettings.hyperSource : nil,
                                            inputSwitch: QuickInputSwitcher.mappedKey.value)
        let hyper = InputRemapSettings.hyperEnabled
        let escape = InputRemapSettings.hyperTapEscape
        let wheel = InputRemapSettings.reverseMouseWheel
        let thumbWheel = InputRemapSettings.ugreenThumbWheel
        let thumbVolume = InputRemapSettings.ugreenThumbWheelVolume
        let thumbReversed = InputRemapSettings.ugreenThumbWheelReversed
        let linear = InputRemapSettings.linearMouse, speeds = InputRemapSettings.pointerSpeeds
        DispatchQueue.main.async {
            HyperKeyTap.shared.setEnabled(hyper, tapEscape: escape)
            ScrollWheelReverser.shared.setEnabled(wheel)
            MouseWheelInterceptor.shared.setEnabled(thumbWheel, volumeMode: thumbVolume, reversed: thumbReversed)
            PointerAcceleration.shared.follow(linear: linear, speeds: speeds)
            ButtonDrag.shared.apply()
        }
        if wakeObserver == nil, !desired.isEmpty {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                                             queue: .main) { [weak self] _ in
                self?.forget()
                self?.apply()
            }
        }
        hand(desired)
    }
    private var wakeObserver: NSObjectProtocol?

    /// The pairs hidutil took last, on `queue`.
    private var applied: [HIDMappingPair]?

    /// Gives hidutil the pairs, unless it has them. 9.2: for anyone with a
    /// remapped key every setting that changed in AOM, whichever, started
    /// hidutil twice to read the mapping and to set the same one. It is given
    /// at launch, when the pairs change and after a wake.
    func hand(_ desired: [HIDMappingPair]) {
        queue.async {
            guard self.applied != desired else { return }
            let owned = self.loadOwned()
            guard !desired.isEmpty || !owned.isEmpty else { self.lastError = nil; return }
            guard let given = self.write(desired: desired, owned: owned, displaced: self.loadDisplaced()) else { return }
            self.saveOwned(desired)
            self.saveDisplaced(given.displaced)
            self.applied = desired
            KeyMappingGuard.shared.protect(QuickInputSwitcher.mappedKey.value == nil ? nil : HIDKeyMapping.json(
                HIDKeyMapping.plan(current: given.pairs, previouslyOwned: desired, displaced: given.displaced, desired: []).pairs))
        }
    }

    /// After what was handed over so far (tests).
    func whenIdle(_ done: @escaping () -> Void) { queue.async(execute: done) }

    /// On main, after what was handed over so far: why it wasn't taken, or nil.
    func outcome(_ tell: @escaping (String?) -> Void) {
        queue.async {
            let error = self.lastError
            DispatchQueue.main.async { tell(error) }
        }
    }

    /// The next `hand` goes to hidutil whatever it was given before.
    func forget() { queue.async { self.applied = nil } }

    /// Quit: give back exactly the pairs AOM owns; other mappings stay.
    func removeOwnedMappingsNow() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        HyperKeyTap.shared.setEnabled(false, tapEscape: false)
        ScrollWheelReverser.shared.stopAll()
        MouseWheelInterceptor.shared.stop()
        PointerAcceleration.shared.follow(linear: false, speeds: [:])
        MainActor.assumeIsolated { ButtonDrag.shared.stop() }
        giveBackOwnedMappings()
    }

    /// 3.4.44: the quit path used to run `queue.sync { write }`, and `write`
    /// stored the owned pairs with `UserDefaults.set` on that queue. The set
    /// posts `didChangeNotification` to `queue: .main` observers, which wait
    /// for the main thread the caller was blocking: the 3.4.42 quit hang
    /// again, for anyone with a key remap. Now only hidutil runs on the queue,
    /// the caller stores the result, and the wait is bounded.
    @discardableResult
    func giveBackOwnedMappings(timeout: TimeInterval = 3) -> Bool {
        let owned = loadOwned()
        guard !owned.isEmpty else { return true }
        let displaced = loadDisplaced()
        let finished = DispatchSemaphore(value: 0)
        let succeeded = RemapFlag()
        queue.async {
            self.applied = nil
            succeeded.value = self.write(desired: [], owned: owned, displaced: displaced) != nil
            finished.signal()
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            remapLog.error("Key remap give-back did not finish within \(timeout, format: .fixed(precision: 1)) s")
            return false
        }
        if succeeded.value { saveOwned([]); saveDisplaced([]); KeyMappingGuard.shared.protect(nil) }
        return succeeded.value
    }

    /// Runs hidutil only; storing the owned pairs is the caller's job.
    /// Returns the mapping and the pairs AOM's now replace (nil when hidutil failed).
    private func write(desired: [HIDMappingPair], owned: [HIDMappingPair],
                       displaced: [HIDMappingPair]) -> (pairs: [HIDMappingPair], displaced: [HIDMappingPair])? {
        guard let current = runHidutil(["property", "--get", "UserKeyMapping"]) else {
            lastError = "macOS didn't say which keys are remapped, so nothing was changed."; return nil
        }
        let plan = HIDKeyMapping.plan(current: HIDKeyMapping.parse(current), previouslyOwned: owned, displaced: displaced, desired: desired)
        guard runHidutil(["property", "--set", HIDKeyMapping.json(plan.pairs)]) != nil else {
            lastError = "macOS didn't take the key mapping. The keys are as they were."; return nil
        }
        lastError = nil
        return plan
    }

    /// 7.29 (audit §4.2): through the shared runner (timeout, SIGKILL,
    /// drained pipes) instead of a hand-rolled Process with no timeout.
    static func hidutil(_ arguments: [String]) -> String? {
        let result = AOMProcessRunner.run("/usr/bin/hidutil", arguments, timeout: 10)
        return result.succeeded ? result.stdoutText : nil
    }
}

private final class RemapFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// The Hyper key's settings and recovery, on main; `HyperTap` is its tap.
final class HyperKeyTap {
    static let shared = HyperKeyTap()
    private var tap: HyperTap?
    private var tapEscape = true
    /// 7.1: what the settings ask for, so recovery can bring the tap back.
    private var wantsEnabled = false
    private var recoveryObservers: [(NotificationCenter, NSObjectProtocol)] = []

    func setEnabled(_ enabled: Bool, tapEscape: Bool) {
        self.tapEscape = tapEscape
        wantsEnabled = enabled
        tap?.follow(sendsEscape: tapEscape)
        if enabled { installRecovery() }
        enabled ? start() : stop()
    }

    /// 7.1: like the wheel reverser and the thumb-wheel interceptor. Before,
    /// a tap that couldn't be created at launch (no Accessibility yet), or
    /// that died when Accessibility was revoked and granted again, was never
    /// rebuilt while hidutil still turned Caps Lock into F18: a dead key.
    /// Sleep stops the tap; wake, Accessibility coming back or AOM becoming
    /// active rebuilds an invalid tap and re-enables a disabled one.
    private func installRecovery() {
        guard recoveryObservers.isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, Notification.Name, Bool)] = [
            (.default, PermissionWatchdog.accessibilityLost, true),
            (.default, PermissionWatchdog.accessibilityRecovered, false),
            (.default, NSApplication.didBecomeActiveNotification, false),
            (workspace, NSWorkspace.willSleepNotification, true),
            (workspace, NSWorkspace.didWakeNotification, false),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, false),
        ]
        for (center, name, suspends) in events {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.wantsEnabled else { return }
                if suspends { self.stop(); return }
                self.recover()
            }
            recoveryObservers.append((center, token))
        }
    }

    private func recover() {
        if tap?.isValid == false { stop() }
        if let tap { tap.enableIfOff() } else { start() }
    }

    private func start() {
        guard tap == nil else { return }
        let next = HyperTap(sendsEscape: tapEscape)
        guard next.open() else {
            GestureLog.shared.logFromAnyThread("Hyper key needs Accessibility permission", level: .error)
            return
        }
        tap = next
    }

    private func stop() {
        tap?.close()
        tap = nil
    }
}

/// While F18 (the remapped Hyper source) is held, every other key gets
/// ⌃⌥⇧⌘. Tapping it alone can send Escape. AOM's own synthetic keys pass.
/// 9.2 (re-review 15-4): on the input thread, like the other taps every app's
/// keys go through. It was on the main one, and whoever uses a Hyper key
/// typed as slowly as AOM was busy. Main hands it its news; nothing else is
/// shared.
final class HyperTap {
    /// The input thread's own.
    private var state = (held: false, used: false)
    private var sendsEscape: Bool
    /// Set once, while the tap is made.
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    // Test seam.
    var escape: () -> Void = { SyntheticInput.press(UInt16(kVK_Escape)) }

    init(sendsEscape: Bool) { self.sendsEscape = sendsEscape }

    // MARK: From the main thread

    var isValid: Bool { port.map { CFMachPortIsValid($0) } ?? false }

    /// False when macOS refuses the tap.
    func open() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return .passUnretained(event) }
            // The thread never ends, so neither would its own pool.
            return autoreleasepool { Unmanaged<HyperTap>.fromOpaque(context).takeUnretainedValue().receive(type, event) }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { CFMachPortInvalidate(port); return false }
        self.port = port
        self.source = source
        AOMInputThread.shared.add(source)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    /// A key may be on its way through, so the tap stays until its thread is
    /// past it.
    func close() {
        guard let port, let source else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        AOMInputThread.shared.perform { [self] in
            withExtendedLifetime(self) {
                CFMachPortInvalidate(port)
                AOMInputThread.shared.remove(source)
            }
        }
    }

    func follow(sendsEscape: Bool) {
        AOMInputThread.shared.perform { [self] in self.sendsEscape = sendsEscape }
    }

    /// After a wake: a tap macOS turned off is turned on again.
    func enableIfOff() {
        guard let port, !CGEvent.tapIsEnabled(tap: port) else { return }
        AOMInputThread.shared.perform { [self] in
            state = (false, false)
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    // MARK: On the input thread

    func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            state = Self.resynchronized(hyperKeyDown: CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_F18)))
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return .passUnretained(event)
        }
        let decision = Self.process(type: type, keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                                    isSynthetic: event.getIntegerValueField(.eventSourceUserData) == SyntheticInput.selfTag,
                                    state: &state)
        if decision.sendEscape, sendsEscape { escape() }
        guard decision.pass else { return nil }
        if decision.addHyper { event.flags.formUnion([.maskCommand, .maskAlternate, .maskShift, .maskControl]) }
        return .passUnretained(event)
    }

    /// What the tap knows after macOS disabled it (a slow callback or user
    /// input) and it is turned on again. Key events of the gap never came, so
    /// the held state is taken from the key itself: still down keeps Hyper
    /// on, but counts as used, since its lone tap can no longer be told
    /// apart. 3.4.0 audit: a F18 key-up lost in the gap left Hyper held, and
    /// every later key got ⌃⌥⇧⌘ until F18 was pressed again.
    static func resynchronized(hyperKeyDown: Bool) -> (held: Bool, used: Bool) {
        (hyperKeyDown, hyperKeyDown)
    }

    /// What becomes of one key. `pass` false swallows it.
    static func process(type: CGEventType, keyCode: Int64, isSynthetic: Bool,
                        state: inout (held: Bool, used: Bool)) -> (pass: Bool, addHyper: Bool, sendEscape: Bool) {
        guard !isSynthetic else { return (true, false, false) }
        if keyCode == Int64(kVK_F18) {
            if type == .keyDown {
                if !state.held { state = (true, false) }
                return (false, false, false)
            }
            let alone = state.held && !state.used
            state = (false, false)
            return (false, false, alone)
        }
        guard state.held else { return (true, false, false) }
        if type == .keyDown { state.used = true }
        return (true, true, false)
    }
}
