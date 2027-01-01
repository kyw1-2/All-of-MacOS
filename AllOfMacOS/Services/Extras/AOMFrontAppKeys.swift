import AOMCore
import AppKit

/// Which key has a letter on this keyboard. With Korean on, macOS uses the
/// Latin layout beside it for ⌘ shortcuts, and so does this. Main thread.
@MainActor
enum AOMLetterKeys {
    static func code(_ letter: Character) -> UInt16? {
        let wanted = String(letter).lowercased()
        return (0..<UInt16(50)).first { ShortcutMenuPress.character(for: $0)?.lowercased() == wanted }
    }

    static let ansi: [Character: UInt16] = ["x": 7, "c": 8, "v": 9, "o": 31]

    /// The letter's key, or where it is on a US keyboard.
    static func codeOrUsual(_ letter: Character) -> UInt16 { code(letter) ?? ansi[letter] ?? 0 }
}

/// Keys that belong to a helper only while one of its apps is in front,
/// like ⌘X and ⌘V in Finder. One tap for all of them, on
/// AOM's input thread, and none at all while no such app is in front.
@MainActor
final class AOMFrontAppKeys {
    static let shared = AOMFrontAppKeys()

    struct Claim {
        var chords: Set<KeyTapChord>
        /// Asked as an app comes to the front.
        var wants: (NSRunningApplication) -> Bool
        /// On the input thread, with what is behind a lock only.
        var judge: @Sendable (KeyTapKey) -> KeyTapVerdict
        /// On main: a key it was asked about, and the rest of a press it took.
        var answer: (KeyTapKey) -> Bool
        /// The app in front changed, the tap was off for a moment, or it ends.
        var letGo: () -> Void
    }

    private var claims: [String: Claim] = [:]
    /// In the order of their names, so one press goes the same way each time.
    private var active: [(name: String, claim: Claim)] = []
    private var tap: KeyTap?
    /// Keys whose press the tap took and whose release hasn't come.
    private var held = Set<UInt16>()
    private var later: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    func set(_ name: String, _ claim: Claim?) {
        claims[name]?.letGo()
        claims[name] = claim
        if claims.isEmpty { stopWatching() } else { watch() }
        follow(NSWorkspace.shared.frontmostApplication, force: true)
    }

    private func watch() {
        guard observers.isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.follow(app, force: false) }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: PermissionWatchdog.accessibilityLost, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.held.removeAll()
                self?.follow(nil, force: true)
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: PermissionWatchdog.accessibilityRecovered, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow(NSWorkspace.shared.frontmostApplication, force: true) }
        })
    }

    private func stopWatching() {
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    private func follow(_ app: NSRunningApplication?, force: Bool) {
        later?.cancel()
        later = nil
        // The app went while a key is still held down. Without this tap the
        // repeats of that press would reach the app behind it.
        held = held.filter { CGEventSource.keyState(.hidSystemState, key: $0) }
        if tap != nil, !held.isEmpty {
            active.forEach { $0.claim.letGo() }
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.follow(NSWorkspace.shared.frontmostApplication, force: force) }
            }
            later = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
            return
        }
        let next = app.map { app in claims.filter { $0.value.wants(app) }.sorted { $0.key < $1.key }.map { (name: $0.key, claim: $0.value) } } ?? []
        guard force || next.map(\.name) != active.map(\.name) else {
            active.forEach { $0.claim.letGo() }
            return
        }
        active.forEach { $0.claim.letGo() }
        tap?.invalidate()
        tap = nil
        active = next
        guard !next.isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview, AXIsProcessTrusted() else { return }
        let judges = next.map { (chords: $0.claim.chords, judge: $0.claim.judge) }
        tap = KeyTap(plan: KeyTapPlan(bound: next.reduce(into: []) { $0.formUnion($1.claim.chords) }),
                     ignoring: SyntheticInput.selfTag, followsTyping: { false },
                     judge: { key in
            guard AutomationGate.isOn, !KeyboardMonitor.recordsAnyShortcut.value else { return .theirs }
            return Self.verdict(key, judges)
        }, answer: { [weak self] key in
            MainActor.assumeIsolated {
                guard let self else { return false }
                if key.standing == .taken {
                    if key.kind == .down { self.held.insert(key.keyCode) } else if key.kind == .up { self.held.remove(key.keyCode) }
                }
                for (_, claim) in self.active where claim.answer(key) { return true }
                return false
            }
        }, lost: { [weak self] in
            MainActor.assumeIsolated { self?.active.forEach { $0.claim.letGo() } }
        })
    }

    /// The first claim that says anything of a key speaks for it. On the input thread.
    nonisolated static func verdict(_ key: KeyTapKey, _ judges: [(chords: Set<KeyTapChord>, judge: @Sendable (KeyTapKey) -> KeyTapVerdict)]) -> KeyTapVerdict {
        let chord = KeyTapChord(key)
        for claim in judges where key.keyCode == KeyTapPlan.escape || claim.chords.contains(chord) {
            let verdict = claim.judge(key)
            if verdict != .theirs { return verdict }
        }
        return .theirs
    }

    /// A key press sent to one app only, past every tap: the modifiers the
    /// person still holds don't change it, and no other app can get it.
    @discardableResult
    static func send(_ code: UInt16, _ flags: CGEventFlags, to pid: pid_t) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
            event.postToPid(pid)
        }
        return true
    }
}
