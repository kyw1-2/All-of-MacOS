import AOMCore
import Foundation
import AppKit
import Carbon

/// Tracks physical key downs without consuming the original keystrokes.
/// Gaps and app changes reset the stream. Each candidate is bounded to 6 strokes.
final class KeySequenceDetector {
    struct Press {
        let stroke: KeySequenceStroke
        let timestamp: TimeInterval
    }
    private(set) var history: [Press] = []
    private(set) var heldKeys = Set<UInt16>()
    private var activeBundleID: String?

    func reset() { history.removeAll(); heldKeys.removeAll(); activeBundleID = nil }
    func release(_ keyCode: UInt16) { heldKeys.remove(keyCode) }
    func isHeld(_ keyCode: UInt16) -> Bool { heldKeys.contains(keyCode) }
    /// Returns false for native autorepeat and duplicate flag-change-down events.
    @discardableResult
    func press(_ stroke: KeySequenceStroke, at time: TimeInterval, in app: String?) -> Bool {
        if activeBundleID != app { reset(); activeBundleID = app }
        guard heldKeys.insert(stroke.keyCode).inserted else { return false }
        history.append(Press(stroke: stroke, timestamp: time))
        if history.count > 6 { history.removeFirst(history.count - 6) }
        return true
    }
    /// A stroke matches when the physical key agrees and, for printable keys,
    /// so do the modifiers. Modifier-only key downs already identify the
    /// physical key, so their modifier set is not compared.
    private static func stroke(_ wanted: KeySequenceStroke, matches actual: KeySequenceStroke) -> Bool {
        guard wanted.keyCode == actual.keyCode else { return false }
        if [54,55,56,58,59,60,61,62,63].contains(wanted.keyCode) { return true }
        return wanted.modifiers == actual.modifiers
    }

    func matches(_ pattern: [KeySequenceStroke], maxGapMs: Int, orderRelevant: Bool = true) -> Bool {
        guard !pattern.isEmpty, pattern.count <= 6 else { return false }
        // Optional strokes do not have to appear, so what has to be present is
        // the required subset; an all-optional pattern pins nothing and can
        // never be judged, so it never matches.
        let required = pattern.filter(\.isRequired)
        guard !required.isEmpty, history.count >= required.count else { return false }
        // A short history is still usable when the pattern has optional
        // strokes: the tail only has to cover what is actually required.
        let span = min(history.count, max(pattern.count, required.count))
        let tail = Array(history.suffix(span))
        let matched = orderRelevant ? Self.orderedMatch(pattern, tail: tail) : Self.unorderedMatch(pattern, tail: tail)
        guard let matched else { return false }
        // 6.5: the gap is measured between the strokes that matched, not
        // across the whole tail: with an optional stroke absent, an older,
        // unrelated key at the tail's start used to fail a sequence typed
        // in time.
        let times = matched.sorted().map { tail[$0].timestamp }
        for index in times.indices.dropFirst() where times[index] - times[index - 1] > Double(maxGapMs) / 1000 {
            return false
        }
        return true
    }

    /// The required strokes must appear as an in-order subsequence. Optional
    /// strokes are not constraints at all: they neither have to appear nor
    /// consume an event that a later required stroke needs.
    /// The tail indices of the required strokes, or nil.
    private static func orderedMatch(_ pattern: [KeySequenceStroke], tail: [Press]) -> [Int]? {
        var cursor = 0
        var matched: [Int] = []
        for wanted in pattern where wanted.isRequired {
            var found = false
            while cursor < tail.count {
                let candidate = tail[cursor]
                cursor += 1
                if stroke(wanted, matches: candidate.stroke) { found = true; matched.append(cursor - 1); break }
            }
            if !found { return nil }
        }
        return matched
    }

    /// Required strokes are claimed regardless of order; optional strokes are
    /// ignored, which is the reading BTT gives an unordered pattern.
    private static func unorderedMatch(_ pattern: [KeySequenceStroke], tail: [Press]) -> [Int]? {
        var remaining = Array(tail.indices)
        var matched: [Int] = []
        for wanted in pattern where wanted.isRequired {
            guard let slot = remaining.firstIndex(where: { stroke(wanted, matches: tail[$0].stroke) }) else { return nil }
            matched.append(remaining.remove(at: slot))
        }
        return matched
    }
}

class KeyboardMonitor: ObservableObject {
    private static var shortcutRecordingCount = 0 { didSet { recordsAnyShortcut.value = isRecordingShortcut } }
    static var isRecordingShortcut: Bool { shortcutRecordingCount > 0 }
    /// For the key tap's thread: while a shortcut is recorded no key is AOM's.
    static let recordsAnyShortcut = AOMLocked(false)
    static func beginShortcutRecording() { shortcutRecordingCount += 1; activeMonitor?.releaseKeys() }
    static func endShortcutRecording() { shortcutRecordingCount = max(0, shortcutRecordingCount - 1) }
    @Published var isMonitoring = false {
        didSet { Self.recordsAnyShortcut.value = isMonitoring || Self.isRecordingShortcut }
    }
    private var localKeyMonitor: Any?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var completionHandler: ((KeyboardShortcut) -> Void)?
    private var hasTap = false // tracks if we created a tap with a retained self
    private var leaving: NSObjectProtocol?

    func startRecording(completion: @escaping (KeyboardShortcut) -> Void) {
        stopRecording()
        releaseKeys()
        completionHandler = completion
        isMonitoring = true
        // 9.3.1: the tap below takes the next key of any app. Once another one
        // is in front that key is meant for it: it never got there, and was
        // kept as the shortcut.
        leaving = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                                         queue: .main) { [weak self] _ in self?.stopRecording() }

        // Local monitor for key events within our app
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isMonitoring else { return event }

            // Escape cancels recording without setting a shortcut
            if event.keyCode == 53 {
                DispatchQueue.main.async { self.stopRecording() }
                return nil
            }

            let shortcut = KeyboardShortcut(
                keyCode: event.keyCode,
                modifiers: event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
            )
            self.finishRecording(with: shortcut)
            return nil
        }

        // CGEventTap for system-intercepted keys (fn keys, media keys etc.)
        let eventMask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
        let retainedSelf = Unmanaged.passRetained(self)

        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<KeyboardMonitor>.fromOpaque(refcon).takeUnretainedValue()

            guard monitor.isMonitoring else { return Unmanaged.passUnretained(event) }

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = monitor.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }

            if type == .keyDown {
                let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                let flags = event.flags
                var modifiers: NSEvent.ModifierFlags = []
                if flags.contains(.maskCommand) { modifiers.insert(.command) }
                if flags.contains(.maskAlternate) { modifiers.insert(.option) }
                if flags.contains(.maskShift) { modifiers.insert(.shift) }
                if flags.contains(.maskControl) { modifiers.insert(.control) }
                if flags.contains(.maskSecondaryFn) { modifiers.insert(.function) }

                // 7.27: this tap sees keyDown before the local monitor and
                // swallows it, so Escape has to cancel here too (it was
                // recorded as a shortcut instead).
                if keyCode == 53 && modifiers.isEmpty {
                    DispatchQueue.main.async { monitor.stopRecording() }
                    return nil
                }
                let shortcut = KeyboardShortcut(keyCode: keyCode, modifiers: modifiers)
                DispatchQueue.main.async {
                    monitor.finishRecording(with: shortcut)
                }
                return nil // swallow
            }

            return Unmanaged.passUnretained(event)
        }

        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: callback,
            userInfo: retainedSelf.toOpaque()
        )

        if let tap = eventTap {
            hasTap = true
            runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            if let source = runLoopSource {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        } else {
            retainedSelf.release()
            hasTap = false
        }
    }

    private func finishRecording(with shortcut: KeyboardShortcut) {
        guard isMonitoring else { return }
        let handler = completionHandler
        stopRecording()
        handler?(shortcut)
    }

    func stopRecording() {
        completionHandler = nil

        if let leaving { NotificationCenter.default.removeObserver(leaving) }
        leaving = nil
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }

        // 6.5: the recording tap is invalidated (it was only disabled, so each
        // recording leaked a mach port) and its source leaves the main run
        // loop it joined, whichever thread stops it.
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        // 7.27: the tap's +1 on self is dropped last, after every member
        // access, so a monitor held only by its tap cannot be freed mid-call.
        let releaseTapRetain = hasTap
        hasTap = false
        defer { if releaseTapRetain { Unmanaged<KeyboardMonitor>.passUnretained(self).release() } }

        // Ensure UI update happens on main thread
        if Thread.isMainThread {
            isMonitoring = false
        } else {
            DispatchQueue.main.async { self.isMonitoring = false }
        }
    }

    // MARK: - Global shortcut monitoring for trigger execution

    private let systemMonitoringEnabled: Bool
    private let builtinHandler: ((UInt16, NSEvent.ModifierFlags) -> Bool)?
    init(systemMonitoringEnabled: Bool = true, builtinHandler: ((UInt16, NSEvent.ModifierFlags) -> Bool)? = nil) {
        self.systemMonitoringEnabled = systemMonitoringEnabled; self.builtinHandler = builtinHandler
    }
    private var pressApps: [UInt16: String] = [:]
    private var pressTimes: [UInt16: TimeInterval] = [:]
    private var pressSerial: [UInt16: UUID] = [:]
    /// Single/double press discrimination (UGREEN side buttons, any
    /// shortcut that carries both a single-press and a double-press trigger).
    private(set) var doublePressGate = DoublePressGate()
    private var deferredSingles: [String: UUID] = [:]
    /// Injectable so hold-time behavior is testable without real waiting or input.
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var scheduler: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    var timingDefaults: UserDefaults = TriggerTimingSettings.store
    /// Test seam: replaces the real fire path.
    var onFire: ((Trigger) -> Void)?
    private var registrationGeneration = UUID()
    private var globalMonitors: [Any] = []
    /// 9.1: the triggers' tap, on a thread of its own (survey 04-1), and what
    /// that thread knows of the bindings (9.2).
    private var keyTap: KeyTap?
    private let chords = KeyChordBook()
    /// Internal for the registration integration test (@testable).
    var registeredTriggers: [Trigger] = [] {
        didSet {
            shortcutIndex.removeAll(keepingCapacity: true)
            rawShortcutIndex.removeAll(keepingCapacity: true)
            hasSequences = false
            hasTypedStrings = false
            for trigger in registeredTriggers {
                if case .keySequence = trigger.input { hasSequences = true }
                if case .typedString = trigger.input { hasTypedStrings = true }
                guard case .keyboardShortcut(let shortcut) = trigger.input else { continue }
                let normalized = KeyboardShortcut(keyCode: shortcut.keyCode,
                    modifiers: shortcut.modifiers.intersection([.command, .option, .control, .shift, .function]))
                shortcutIndex[normalized, default: []].append(trigger)
                rawShortcutIndex[shortcut, default: []].append(trigger)
            }
        }
    }
    /// 9.2 (re-review 08-17): known from the registration. Every key typed
    /// went through the list for each of the two.
    private var hasSequences = false
    private var hasTypedStrings = false
    private var shortcutIndex: [KeyboardShortcut: [Trigger]] = [:]
    private var rawShortcutIndex: [KeyboardShortcut: [Trigger]] = [:]

    /// Resolve only this chord; app/group priority is still evaluated live.
    func matchingShortcuts(_ shortcut: KeyboardShortcut, frontBundleID: String?) -> [Trigger] {
        let candidates = shortcutIndex[shortcut] ?? []
        guard !candidates.isEmpty else { return [] }
        return TriggerResolver.resolve(candidates, payload: true, frontBundleID: frontBundleID,
            payloadOf: { _ in true }, appBundleIDOf: { $0.appBundleID },
            groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
    }
    /// 9.4 (U13): the keys of an automation that didn't run, for its history.
    /// One look into the index; most keys belong to none.
    private func noteMiss(_ shortcut: KeyboardShortcut, pausedBy reason: String?) {
        guard systemMonitoringEnabled, let candidates = shortcutIndex[shortcut], !candidates.isEmpty else { return }
        if reason != nil {
            for candidate in candidates {
                let diagnostic = ShortcutDiagnosticSession.shared
                diagnostic.note(diagnostic.forAutomation(candidate.id), .suppressed)
            }
        }
        if let reason { AutomationRuns.missed(candidates.map(\.id), .paused, note: reason) } else {
            AutomationRuns.missedScope(candidates.map { ($0.id, $0.appBundleID, $0.activationGroupID) })
        }
    }
    private var activationGroups: [ActivationGroup] = []
    /// Read by the 3.4.0 audit tests (@testable).
    private(set) var sequenceDetector = KeySequenceDetector()
    private var pressed: [UInt16: [Trigger]] = [:]
    /// Keys `releaseKeys` let go while their swallowed press may still be down.
    private var releasedWhileDown = Set<UInt16>()
    private static weak var activeMonitor: KeyboardMonitor?
    private var secureHotKeys: SecureInputHotKeys?

    func registerTriggers(_ triggers: [Trigger], groups: [ActivationGroup] = []) {
        unregisterAll()
        activationGroups = groups
        registeredTriggers = triggers.filter {
            guard $0.isEnabled else { return false }
            // .typedString feeds processTypedString from the same tap; without
            // it here a saved expansion rule never reaches the engine.
            switch $0.input { case .keyboardShortcut, .keySequence, .typedString: return true; default: return false }
        }
        // 7.46: watch the keys of pointer devices only while a keyboard
        // shortcut sends Back/Forward (⌘[ / ⌘]) — a mouse's side buttons.
        PointerKeyOrigin.shared.setActive(systemMonitoringEnabled && registeredTriggers.contains { trigger in
            guard case .keyboardShortcut = trigger.input else { return false }
            return trigger.actions.contains { action in
                guard action.isEnabled, action.actionType == .sendKeyStroke, let key = action.parameters.shortcutKeyCode else { return false }
                return ShortcutMenuPress.isNavigationShortcut(key, NSEvent.ModifierFlags(rawValue: action.parameters.shortcutModifiers ?? 0))
            }
        })
        let hasCaptureShortcuts = MainActor.assumeIsolated {
            CaptureShortcuts.shared.hasActiveShortcuts || ClipboardShortcuts.shared.hasActiveShortcuts
                // The title-bar snap's ⌃⌥ hotkeys (Swish's Advanced tab) answer from this tap too.
                || TitleBarWindowSnap.hotkeysWanted()
        }
        // 6.5: Mission Control's W/M/H keys arrive only through this tap, so
        // it also runs for them when no trigger or shortcut needs it.
        let missionControlKeys = MainActor.assumeIsolated { MissionControlHotKeyHandler.isEnabled }
        guard (!registeredTriggers.isEmpty || hasCaptureShortcuts || missionControlKeys),
              systemMonitoringEnabled else { return }
        KeyboardMonitor.activeMonitor = self
        secureHotKeys = makeSecureHotKeys()
        let (builtins, asks) = MainActor.assumeIsolated { Self.ownShortcuts() }
        let page = Self.page(for: registeredTriggers, groups: groups, builtins: builtins, asks: asks)
        chords.turn(to: page)
        keyTap = KeyTap(plan: Self.tapPlan(for: registeredTriggers, page: page), ignoring: SyntheticInput.selfTag,
                        followsTyping: { TypingAutoFix.isEnabledForTap },
                        judge: { [chords] key in chords.judge(key) },
                        answer: { [weak self] key in self?.takes(key) ?? false },
                        lost: { [weak self] in self?.tapWasDisabled() })
        if keyTap == nil {
            // Listen-only fallback cannot consume the original shortcut.
            if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged], handler: { [weak self] event in
                guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != SyntheticInput.selfTag else { return }
                if event.type == .flagsChanged {
                    self?.handleSequenceModifierEvent(keyCode: event.keyCode, flags: event.cgEvent?.flags ?? [])
                } else {
                    _ = self?.handleInput(keyCode: event.keyCode, modifiers: event.modifierFlags, isDown: event.type == .keyDown, isRepeat: event.isARepeat, text: event.type == .keyDown ? event.characters : nil)
                }
            }) { globalMonitors.append(monitor) }
            GestureLog.shared.logFromAnyThread("Keyboard uses listen-only fallback; check Accessibility permission", level: .error)
        }
    }

    /// Hot keys for the triggers a password field takes the keys of; none
    /// (9.2) when no trigger has a chord a hot key can hold, so nothing asks
    /// twice a second whether there is such a field.
    private func makeSecureHotKeys() -> SecureInputHotKeys? {
        guard Self.hasSecureStandIns(registeredTriggers) else { return nil }
        return SecureInputHotKeys(shortcuts: { [weak self] in
            guard let self, !self.isMonitoring, !Self.isRecordingShortcut,
                  AutomationGate.isOn,
                  TriggerSuppression.shared.allows(kind: .keyboard) else { return [] }
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            return Set(self.rawShortcutIndex.compactMap { shortcut, candidates in
                TriggerResolver.resolve(candidates, payload: true, frontBundleID: front,
                    payloadOf: { _ in true }, appBundleIDOf: { $0.appBundleID }, groups: self.activationGroups,
                    activationGroupIDOf: { $0.activationGroupID }).isEmpty ? nil : shortcut
            })
        }, handle: { [weak self] shortcut, isDown in
            guard let self else { return }
            if isDown && ActionExecutor.activeTextTypingSessions > 0 { return }
            _ = self.handleInput(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, isDown: isDown)
        }, cancel: { [weak self] in self?.releaseKeys() },
           registered: { [chords] any in chords.write { $0.secureInput = any } })
    }

    static func hasSecureStandIns(_ triggers: [Trigger]) -> Bool {
        triggers.contains { if case .keyboardShortcut(let shortcut) = $0.input { SecureInputHotKeys.canHold(shortcut) } else { false } }
    }

    /// AOM's own shortcuts, and those of them only main can answer for:
    /// Pause Recording is a shortcut only while a recording runs, and the
    /// title-bar snap's ⌃⌥ keys ask about the window in front.
    @MainActor private static func ownShortcuts() -> (builtins: [KeyboardShortcut], asks: [KeyboardShortcut]) {
        let capture = CaptureShortcutAction.allCases.filter { $0 != .pauseRecording }.compactMap { CaptureShortcuts.shared.shortcut(for: $0) }
        let text = TextCaptureShortcutAction.allCases.compactMap { TextCaptureShortcuts.shared.shortcut(for: $0) }
        let clipboard = ClipboardShortcuts.Command.allCases.compactMap { ClipboardShortcuts.shared.shortcut(for: $0) }
        let pause = CaptureShortcuts.shared.shortcut(for: .pauseRecording)
        return (capture + text + clipboard, [pause].compactMap { $0 } + (TitleBarWindowSnap.hotkeysWanted() ? SwishSnap.possibleHotkeys : []))
    }

    /// What the tap's thread may read of these bindings.
    static func page(for triggers: [Trigger], groups: [ActivationGroup] = [], builtins: [KeyboardShortcut] = [],
                     asks: [KeyboardShortcut] = []) -> KeyChordBook.Page {
        var page = KeyChordBook.Page()
        page.groups = groups
        page.builtins = Set(builtins.map(KeyTapChord.init))
        page.asks = Set(asks.map(KeyTapChord.init))
        for trigger in triggers {
            if case .keyboardShortcut(let shortcut) = trigger.input { page.triggers[KeyTapChord(shortcut), default: []].append(trigger) }
        }
        return page
    }

    /// 9.1: what of these bindings the tap has to look at; ordinary typing,
    /// and since 9.2 a chord nothing is bound to, goes past it untouched.
    static func tapPlan(for triggers: [Trigger], page: KeyChordBook.Page) -> KeyTapPlan {
        var plan = KeyTapPlan(bound: page.bound)
        for trigger in triggers {
            switch trigger.input {
            case .keySequence: plan.followsSequences = true
            case .typedString(let spec): if let last = spec.abbreviation.lowercased().last { plan.abbreviationEnds.insert(last) }
            default: break
            }
        }
        return plan
    }

    /// A shortcut AOM was too busy for this long is dropped: run by then, it
    /// would only surprise.
    static let latestAnswer: TimeInterval = 3

    /// Whether AOM takes a key the tap asked, or only told, about.
    private func takes(_ key: KeyTapKey) -> Bool {
        guard !isMonitoring, !Self.isRecordingShortcut else { return false }
        if key.kind == .modifiers {
            handleSequenceModifierEvent(keyCode: key.keyCode, flags: key.flags, at: key.time)
            return false
        }
        if key.standing == .taken, key.kind == .down, !key.isRepeat, ProcessInfo.processInfo.systemUptime - key.time > Self.latestAnswer {
            GestureLog.shared.logFromAnyThread("Keyboard: a shortcut waited over \(Int(Self.latestAnswer)) s for AOM and was dropped", level: .error)
            return true
        }
        let modifiers = NSEvent.ModifierFlags(rawValue: UInt(key.flags.rawValue))
        if secureHotKeys?.owns(keyCode: key.keyCode, flags: modifiers) == true { return false }
        return handleInput(keyCode: key.keyCode, modifiers: modifiers, isDown: key.kind == .down, isRepeat: key.isRepeat,
                           text: key.text, at: key.time, standing: key.standing, app: key.app)
    }

    private static let modifierOnlyKeys: Set<UInt16> = [54, 55, 56, 58, 59, 60, 61, 62, 63]
    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]

    /// These events are observed but never swallowed, so normal typing continues.
    func handleSequenceModifierEvent(keyCode: UInt16, flags: CGEventFlags, at time: TimeInterval? = nil) {
        guard Self.modifierOnlyKeys.contains(keyCode) else { return }
        observeSequence(keyCode: keyCode, modifiers: [], isDown: Self.modifierIsDown(keyCode: keyCode, flags: flags),
                        isRepeat: false, at: time, front: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    /// Whether the modifier key `keyCode` is down after this flags change.
    /// The left and right keys of one modifier share its generic flag, so it
    /// is read from the side's own device bit (IOLLEvent.h). 3.4.0 audit:
    /// with the generic flag only, releasing left ⌘ while right ⌘ was held
    /// read as a second press of left ⌘, which then stayed "held" and made
    /// every ⌘ sequence and hold trigger fail until the front app changed.
    /// Events without device bits for that modifier (some synthetic ones)
    /// fall back to the generic flag.
    static func modifierIsDown(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        let generic: CGEventFlags
        let side: UInt64
        let bothSides: UInt64
        switch keyCode {
        case 55: (generic, side, bothSides) = (.maskCommand, 0x08, 0x18)        // left ⌘
        case 54: (generic, side, bothSides) = (.maskCommand, 0x10, 0x18)        // right ⌘
        case 56: (generic, side, bothSides) = (.maskShift, 0x02, 0x06)          // left ⇧
        case 60: (generic, side, bothSides) = (.maskShift, 0x04, 0x06)          // right ⇧
        case 58: (generic, side, bothSides) = (.maskAlternate, 0x20, 0x60)      // left ⌥
        case 61: (generic, side, bothSides) = (.maskAlternate, 0x40, 0x60)      // right ⌥
        case 59: (generic, side, bothSides) = (.maskControl, 0x01, 0x2001)      // left ⌃
        case 62: (generic, side, bothSides) = (.maskControl, 0x2000, 0x2001)    // right ⌃
        default: return flags.contains(.maskSecondaryFn)
        }
        guard flags.contains(generic) else { return false }
        let raw = flags.rawValue
        return raw & bothSides == 0 ? true : raw & side != 0
    }

    /// macOS turned the trigger tap off (a callback ran too long, or user
    /// input): key-ups that happened meanwhile never arrived, so nothing may
    /// stay held. 3.4.0 audit: the sequence detector kept its held keys, so a
    /// modifier released during the gap never pressed again for a sequence
    /// trigger, and a hold trigger could fire for a key already let go.
    func tapWasDisabled() {
        releaseKeys()
    }

    private func observeSequence(keyCode: UInt16, modifiers: NSEvent.ModifierFlags,
                                 isDown: Bool, isRepeat: Bool, at time: TimeInterval?, front: @autoclosure () -> String?) {
        if !isDown { sequenceDetector.release(keyCode); return }
        guard hasSequences, !isRepeat, !isMonitoring, !Self.isRecordingShortcut, AutomationGate.isOn else { return }
        let front = front()
        let flags = Self.modifierOnlyKeys.contains(keyCode) ? UInt(0) :
            KeyboardShortcut(keyCode: keyCode, modifiers: modifiers.intersection(Self.relevantModifiers)).modifiers.rawValue
        let stroke = KeySequenceStroke(keyCode: keyCode, modifiers: flags)
        guard sequenceDetector.press(stroke, at: time ?? ProcessInfo.processInfo.systemUptime, in: front) else { return }
        let candidates = registeredTriggers.filter { trigger in
            guard case .keySequence(let pattern) = trigger.input,
                  sequenceDetector.matches(pattern, maxGapMs: trigger.sequenceMaxGapMs,
                                              orderRelevant: trigger.sequenceOrderRelevant) else { return false }
            return true
        }
        let winners = TriggerResolver.resolve(candidates, payload: true, frontBundleID: front,
            payloadOf: { _ in true }, appBundleIDOf: { $0.appBundleID },
            groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
        for winner in winners {
            if winner.sequenceHoldMs > 0 {
                // A hold only applies to a one-stroke pattern (enforced on import).
                let generation = registrationGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(winner.sequenceHoldMs) / 1000) { [weak self] in
                    guard let self, self.registrationGeneration == generation,
                          self.sequenceDetector.isHeld(keyCode),
                          NSWorkspace.shared.frontmostApplication?.bundleIdentifier == front,
                          (AutomationGate.isOn) else { return }
                    self.fire(winner, keyCode: keyCode)
                }
            } else { fire(winner, keyCode: keyCode) }
        }
    }

    /// `time` is when the key was pressed, if the tap says. A key that was
    /// only `told` is already with its app: it is looked at (sequences,
    /// typing, a copy) and never acted on, whatever changed meanwhile. A
    /// `taken` one keeps the app it was judged for.
    @discardableResult
    func handleInput(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isDown: Bool, isRepeat: Bool = false, text: String? = nil,
                     at time: TimeInterval? = nil, standing: KeyTapKey.Standing = .asked, app: String? = nil) -> Bool {
        let interval = AOMPerformance.begin("Keyboard.handleInput")
        defer { AOMPerformance.end("Keyboard.handleInput", interval) }
        guard !Self.isRecordingShortcut, !isMonitoring else { return false }
        // Asked for at most once for a key, by the first that needs it.
        lazy var front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        // Mission Control hotkeys (W/⇧W/M/H) only while MC is open — the Dock
        // owns focus then, so this global tap is the only place they exist.
        if isDown, standing != .told, MainActor.assumeIsolated({
            MissionControlOverlayService.shared.isMissionControlActive &&
            // 9.3.1: one press, one window. The next one moves under the
            // pointer, so W held a little long went on closing them.
            (isRepeat ? standing == .taken
                : MissionControlHotKeyHandler.shared.handleGlobalKey(keyCode: keyCode, modifiers: modifiers))
        }) { return true }

        // While the window switcher is up it owns the keyboard: the bound
        // shortcut (⌃Tab re-pressed) cycles instead of re-opening.
        if isDown, standing != .told, MainActor.assumeIsolated({ WindowSwitcherController.shared.handleSwitcherKey(
            keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat) }) { return true }

        // Text expansion runs before everything else: it only ever sees plain
        // printable typing, and a match swallows its final key.
        // 7.24.1: ⌘C / ⌘X — Clipboard reads the pasteboard right after (its
        // background rate is 0.5 s now). The key itself always goes through.
        if isDown, !isRepeat, keyCode == 8 || keyCode == 7, modifiers.contains(.command),
           modifiers.isDisjoint(with: [.control, .option]) {
            // Hopped, not assumed: safe if the tap ever leaves the main run loop (7.19 P0-1).
            DispatchQueue.main.async { MainActor.assumeIsolated { ClipboardStore.shared.pollSoon() } }
        }
        // 7.23: the opt-in Korean/English typing fix watches plain typing only.
        // 7.31: its switch is read first — off (the default), a keystroke no
        // longer asks for the front app and hops to the main thread.
        if isDown, TypingAutoFix.isEnabledForTap, let text, !text.isEmpty,
           modifiers.isDisjoint(with: [.command, .control, .option, .function]), !IsSecureEventInputEnabled() {
            let bundleID = front ?? ""
            if bundleID != Bundle.main.bundleIdentifier, AutomationGate.isOn, ActionExecutor.activeTextTypingSessions == 0 {
                DispatchQueue.main.async { MainActor.assumeIsolated { TypingAutoFix.shared.observe(text, bundleID: bundleID) } }
            }
        }
        if isDown, hasTypedStrings, let text, !text.isEmpty,
           processTypedString(text: text, modifiers: modifiers, front: front) { return true }

        // ESC (keyCode 53) dismisses active overlays immediately, even when another app is focused
        if keyCode == 53, isDown, standing != .told {
            let handledOverlay = MainActor.assumeIsolated { () -> Bool in
                if SelectionOverlayController.isActive {
                    SelectionOverlayController.cancelActive()
                    return true
                }
                if ClipboardPanelController.shared.isVisible {
                    return ClipboardPanelController.shared.handleEscape()
                }
                if CaptureShelfController.shared.isVisible {
                    return CaptureShelfController.shared.handleEscape()
                }
                // Swish: Esc cancels the title-bar gesture on show (3.3.3).
                if TitleBarWindowSnap.cancelOnEscape() { return true }
                return false
            }
            if handledOverlay {
                pressed[keyCode] = []
                return true
            }
        }

        observeSequence(keyCode: keyCode, modifiers: modifiers, isDown: isDown, isRepeat: isRepeat, at: time, front: front)
        if !isDown {
            releasedWhileDown.remove(keyCode)
            guard let bindings = pressed.removeValue(forKey: keyCode) else { return false }
            let sameApp = pressApps.removeValue(forKey: keyCode) == (front ?? "")
            // Invalidate any pending hold timers for this physical press.
            pressSerial[keyCode] = nil
            let pressedAt = pressTimes.removeValue(forKey: keyCode)
            let releasedAt = time ?? clock()
            let heldMs = pressedAt.map { Int(max(0, releasedAt - $0) * 1000) } ?? 0
            for trigger in bindings {
                ActionExecutor.releaseHold(trigger.id)
                let plan = TriggerKeyHold.plan(phase: trigger.keyboardPhase, minHoldMs: trigger.minHoldMs,
                                               longPressMs: TriggerTimingSettings.keyboardLongPressMs(timingDefaults))
                if plan == .onRelease, sameApp,
                   TriggerKeyHold.acceptsRelease(phase: trigger.keyboardPhase, heldMs: heldMs, minHoldMs: trigger.minHoldMs,
                                                 maxHoldMs: trigger.maxHoldMs,
                                                 quickReleaseMaxMs: TriggerTimingSettings.keyboardQuickReleaseMs(timingDefaults)),
                   trigger.appBundleID == nil || trigger.appBundleID == front,
                   AutomationGate.isOn { fire(trigger, keyCode: keyCode, pressedAt: pressedAt) }
            }
            return true
        }
        guard standing != .told else { return false }
        if let stale = pressed[keyCode] {
            // Native autorepeat of a swallowed press must not create more macros.
            if isRepeat { return true }
            // A fresh press while the key still counts as down: its key-up never
            // reached the tap (Secure Input took it, or the tap was off). Treating
            // this press as a repeat swallowed an ordinary keystroke, so drop the
            // stale press and handle this one normally.
            pressed[keyCode] = nil; pressApps[keyCode] = nil
            pressTimes[keyCode] = nil; pressSerial[keyCode] = nil
            for trigger in stale { ActionExecutor.releaseHold(trigger.id) }
        }
        // Nor reach the app: the autorepeat of a swallowed press that was let
        // go early (an app change, a disabled tap) stays AOM's until the key
        // goes up or is pressed afresh (3.4.0 audit: ⌥Space opening Terminal,
        // held a little long, typed non-breaking spaces into it).
        if isRepeat, releasedWhileDown.contains(keyCode) { return true }
        releasedWhileDown.remove(keyCode)
        guard !isRepeat else { return false }
        guard AutomationGate.isOn else {
            noteMiss(KeyboardShortcut(keyCode: keyCode, modifiers: modifiers.intersection([.command, .option, .control, .shift, .function])), pausedBy: "AOM was paused")
            return false
        }

        let shortcut = KeyboardShortcut(keyCode: keyCode, modifiers: modifiers.intersection([.command, .option, .control, .shift, .function]))
        // A paused/suppressed keyboard never swallows keys or runs user
        // bindings; AOM's own built-in shortcuts below are unaffected.
        let suppressed = !TriggerSuppression.shared.allows(kind: .keyboard)
        let judgedFor = app ?? front
        let matches = suppressed ? [] : matchingShortcuts(shortcut, frontBundleID: judgedFor)
        if matches.isEmpty {
            noteMiss(shortcut, pausedBy: suppressed ? TriggerSuppression.shared.reason(for: .keyboard)?.inHistory ?? "AOM was paused" : nil)
            // Explicit user bindings win; consume the entire physical key pair
            // for built-ins too, even when their panel changes focus on key down.
            // As the shortcut has them: macOS marks F5 with fn, and a capture
            // or clipboard shortcut on a function key never matched (9.2).
            let modifiers = shortcut.modifiers
            let handled = builtinHandler?(keyCode, modifiers) ?? (systemMonitoringEnabled && MainActor.assumeIsolated {
                ClipboardShortcuts.shared.handleKeyEvent(keyCode: keyCode, modifiers: modifiers) ||
                    CaptureShortcuts.shared.handleKeyEvent(keyCode: keyCode, modifiers: modifiers) ||
                    // Swish's ⌃⌥ snap hotkeys; the defaults check keeps the
                    // service unbuilt while they are off.
                    (TitleBarWindowSnap.hotkeysWanted()
                        && TitleBarWindowSnap.shared.handleHotKey(keyCode: keyCode, modifiers: modifiers,
                                                                  secureInput: IsSecureEventInputEnabled()))
            })
            if handled { pressed[keyCode] = [] }
            return handled
        }
        let pressApp = judgedFor ?? ""
        pressApps[keyCode] = pressApp
        let pressedAt = time ?? clock()
        pressTimes[keyCode] = pressedAt
        let serial = UUID()
        pressSerial[keyCode] = serial
        let longPressMs = TriggerTimingSettings.keyboardLongPressMs(timingDefaults)
        // 3.4.32 audit: a shortcut can carry a single-press and a double-press
        // binding. Hold the single press for one multi-click window so the
        // second press can cancel it — otherwise both actions ran, and the
        // UGREEN side buttons needed a 600 ms delay to fake the distinction.
        var eligible = matches
        var handledByPressCount = Set<UUID>()
        let doubleTriggers = matches.filter { $0.pressCount >= 2 }
        if !doubleTriggers.isEmpty {
            let window = Double(TriggerTimingSettings.keyboardDoublePressMs(timingDefaults)) / 1000
            let gateKey = "\(keyCode)-\(shortcut.modifiers.rawValue)"
            if doublePressGate.register(gateKey, now: pressedAt, window: window) {
                // Only the second physical press may arm a pair's release or
                // hold. Its timing starts now, not on the first key down.
                deferredSingles.removeValue(forKey: gateKey)
                eligible = doubleTriggers
            } else {
                eligible = matches.filter { $0.pressCount < 2 }
                // Only immediate singles wait for the double-press window.
                // Release and hold singles still use their own phase.
                let singles = eligible.filter { trigger in
                    TriggerKeyHold.plan(phase: trigger.keyboardPhase, minHoldMs: trigger.minHoldMs,
                                        longPressMs: longPressMs) == .immediately
                }
                if !singles.isEmpty {
                    let token = UUID()
                    deferredSingles[gateKey] = token
                    scheduler(window) { [weak self] in
                        guard let self, self.deferredSingles[gateKey] == token else { return }
                        self.deferredSingles.removeValue(forKey: gateKey)
                        for trigger in singles { self.fire(trigger, keyCode: keyCode, pressedAt: pressedAt) }
                    }
                }
                for trigger in singles { handledByPressCount.insert(trigger.id) }
            }
        }
        // Key-up consumes this exact set, including an empty set on the
        // first press of a double-only shortcut. Do not re-match on release.
        pressed[keyCode] = eligible
        // 7.25: two or more automations on this press ask which one runs
        // (Keyboard Maestro's conflict palette) instead of running them all.
        let immediate = eligible.filter { trigger in
            guard !handledByPressCount.contains(trigger.id) else { return false }
            if case .immediately = TriggerKeyHold.plan(phase: trigger.keyboardPhase, minHoldMs: trigger.minHoldMs,
                                                       longPressMs: longPressMs) { return true }
            return false
        }
        if onFire == nil, ConflictPaletteSettings.shouldAsk(matchCount: immediate.count) {
            for trigger in immediate { handledByPressCount.insert(trigger.id) }
            let label = shortcut.displayString
            AOMMain.async { [weak self] in
                ConflictPalette.shared.present(immediate, shortcut: label) { chosen in
                    for trigger in chosen { self?.fire(trigger, keyCode: keyCode, pressedAt: pressedAt) }
                }
            }
        }
        for trigger in eligible where !handledByPressCount.contains(trigger.id) {
            switch TriggerKeyHold.plan(phase: trigger.keyboardPhase, minHoldMs: trigger.minHoldMs, longPressMs: longPressMs) {
            case .immediately: fire(trigger, keyCode: keyCode, pressedAt: pressedAt)
            case .onRelease: break
            case .afterHold(let ms):
                scheduler(Double(ms) / 1000) { [weak self] in
                    // Still the same physical press, still held, same app.
                    guard let self, self.pressSerial[keyCode] == serial,
                          self.pressed[keyCode]?.contains(where: { $0.id == trigger.id }) == true,
                          NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" == pressApp else { return }
                    self.fire(trigger, keyCode: keyCode, pressedAt: pressedAt)
                }
            }
        }
        return true
    }

    /// Typed-string matching (espanso / BTT Typed Strings parity). Returns
    /// true when this key was the final character of an abbreviation and was
    /// swallowed; the erasure and expansion then run off the tap callback.
    private func processTypedString(text: String, modifiers: NSEvent.ModifierFlags, front: @autoclosure () -> String?) -> Bool {
        guard typedStringExpansionAllowed(front: front()) else {
            MainActor.assumeIsolated { TypedStringEngine.shared.reset() }
            return false
        }
        guard modifiers.isDisjoint(with: [.command, .control, .option, .function]) else {
            MainActor.assumeIsolated { TypedStringEngine.shared.reset() }
            return false
        }
        // Secure Event Input owns the focused field (passwords, the lock
        // screen): typed text must never expand or erase there.
        guard !IsSecureEventInputEnabled() else {
            MainActor.assumeIsolated { TypedStringEngine.shared.reset() }
            return false
        }
        let bundleID = front() ?? ""
        let match = MainActor.assumeIsolated {
            TypedStringEngine.shared.observe(text: text, bundleID: bundleID,
                                             registered: registeredTriggers, activationGroups: activationGroups,
                                             generation: registrationGeneration)
        }
        guard let match, case .typedString(let spec) = match.trigger.input else { return false }
        let engine = TypedStringEngine.shared
        let trigger = match.trigger
        // 7.3: a snippet with placeholders. A broken template expands to
        // nothing (the abbreviation stays as typed); one with {arg:…}
        // fields lets its last key through and asks in the launcher.
        if spec.usesPlaceholders, !spec.replacement.isEmpty {
            guard case .success(let tokens) = SnippetTemplate.parse(spec.replacement) else {
                MainActor.assumeIsolated { engine.reset() }
                return false
            }
            let fields = SnippetTemplate.fields(tokens)
            let front = NSWorkspace.shared.frontmostApplication
            if !fields.isEmpty {
                // The last key goes through, so the whole abbreviation is in the buffer.
                let typed = MainActor.assumeIsolated { engine.typedTail(spec.abbreviation.count) }
                DispatchQueue.main.async {
                    engine.reset()
                    // 7.22: at the text cursor (TextExpander), unless turned off.
                    if SnippetCaretForm.isEnabled {
                        SnippetCaretForm.shared.present(.init(text: spec.replacement, syntax: spec.syntax, abbreviation: spec.abbreviation,
                                                              fields: fields, erase: spec.abbreviation.count, target: front, typed: typed))
                    } else {
                        PaletteSnippetForm.askFromTyping(snippetID: trigger.id, fields: fields, erase: spec.abbreviation.count, target: front, typed: typed)
                    }
                }
                return false
            }
            // Rendered and checked before anything is erased: a snippet that
            // can't go in (too large, no Accessibility, the lock screen)
            // leaves the abbreviation as typed (7.3 review).
            let (render, refusal, typed) = MainActor.assumeIsolated { () -> (SnippetRender, String?, String) in
                let render = SnippetTemplate.render(tokens)
                return (render, SnippetInserter.refusal(for: render), engine.typedTail(spec.abbreviation.count))
            }
            if let refusal {
                DispatchQueue.main.async {
                    engine.reset()
                    GestureHUD.shared.show(title: "Snippet Not Expanded", detail: refusal)
                }
                return false
            }
            DispatchQueue.global(qos: .userInitiated).async {
                engine.erase(match.backspaces, in: front)
                DispatchQueue.main.async {
                    engine.reset()
                    SnippetInserter.insert(render, into: front) { inserted, note in
                        // Typing it failed after the erase: the abbreviation comes back.
                        if !inserted, !typed.isEmpty { ActionExecutor.typeReplacementText(typed, into: front) }
                        if let note { GestureHUD.shared.show(title: inserted ? "Snippet" : "Snippet Not Expanded", detail: note) }
                    }
                }
            }
            return true
        }
        DispatchQueue.global(qos: .userInitiated).async {
            engine.erase(match.backspaces)
            Task { @MainActor in engine.reset() }
            if !spec.replacement.isEmpty {
                ActionExecutor.typeReplacementText(spec.replacement, completion: nil)
            } else {
                // On main, whose the bindings are (9.3.1).
                DispatchQueue.main.async { self.fire(trigger, keyCode: 0) }
            }
        }
        return true
    }

    /// Whether typed-string expansion may look at this keystroke at all.
    /// 3.4.0 audit: Pause AOM and a per-app pause were never asked here, so a
    /// paused AOM still swallowed the last key of an abbreviation, erased it
    /// and typed the replacement (an action-only abbreviation was erased and
    /// then refused by the trigger gate). The cheap checks come first; the
    /// window server and AppKit are asked last.
    private func typedStringExpansionAllowed(front: @autoclosure () -> String?) -> Bool {
        AutomationGate.isOn
            && hasTypedStrings
            && TriggerSuppression.shared.allows(kind: .keyboard)
            && ActionExecutor.activeTextTypingSessions == 0
            && !ScreenLock.isLocked
            && NSApp.keyWindow == nil // never expand into AOM's own fields
            && front() != Bundle.main.bundleIdentifier
    }

    private func fire(_ trigger: Trigger, keyCode: UInt16, pressedAt: TimeInterval? = nil) {
        if let onFire { onFire(trigger); return }
        // Keep event tap callbacks short: launch the workflow after returning to the run loop.
        let generation = registrationGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.registrationGeneration == generation, self.registeredTriggers.contains(where: { $0.id == trigger.id }),
                  AutomationGate.isOn else { return }
            // 7.46: the press came from a mouse that sends keys for its side
            // buttons (UGREEN's ⌃← / ⌃→): its Back/Forward act where the pointer is.
            let fromPointer = pressedAt.map { PointerKeyOrigin.shared.pressed(keyCode: keyCode, near: $0) } ?? false
            ActionExecutor.fire(triggerID: trigger.id, fallbackActions: trigger.actions,
                isHeld: trigger.keyboardPhase == .keyDown ? { [weak self] in
                    self?.pressed[keyCode] != nil && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
                } : nil, pointerOrigin: fromPointer)
            LiveTouchState.shared.flashTrigger(trigger.id)
            GestureHUDSignal.post(name: trigger.input.displayName, actions: trigger.actions)
        }
    }
    private func releaseKeys() {
        let bindings = pressed.values.flatMap { $0 }
        // Still down, maybe: their autorepeat stays swallowed (handleInput).
        releasedWhileDown.formUnion(pressed.keys)
        pressed.removeAll(); pressApps.removeAll()
        pressTimes.removeAll(); pressSerial.removeAll()
        doublePressGate.reset(); deferredSingles.removeAll()
        // The sequence detector's held keys too (3.4.0 audit): their key-ups
        // may never come (a disabled tap, a shortcut recorder that took them).
        sequenceDetector.reset()
        for trigger in bindings { ActionExecutor.releaseHold(trigger.id) }
    }
    func unregisterAll() {
        secureHotKeys?.stop()
        secureHotKeys = nil
        registrationGeneration = UUID()
        releaseKeys()
        sequenceDetector.reset()
        for monitor in globalMonitors { NSEvent.removeMonitor(monitor) }; globalMonitors.removeAll()
        keyTap?.invalidate()
        keyTap = nil
        if KeyboardMonitor.activeMonitor === self { KeyboardMonitor.activeMonitor = nil }
        registeredTriggers.removeAll()
    }
    deinit {
        if let monitor = localKeyMonitor { NSEvent.removeMonitor(monitor) }
        if let leaving { NotificationCenter.default.removeObserver(leaving) }
        unregisterAll()
    }
}
