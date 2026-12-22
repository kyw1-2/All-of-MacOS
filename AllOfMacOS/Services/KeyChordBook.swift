import AOMCore
import AppKit

extension KeyTapChord {
    init(_ shortcut: KeyboardShortcut) { self.init(keyCode: shortcut.keyCode, modifiers: UInt64(shortcut.modifiers.rawValue)) }
}

/// 9.2: whose a bound chord is, answered on the key tap's own thread. Main
/// writes the page when triggers, groups or AOM's own shortcuts change; the
/// tap reads a copy of it behind a lock, so a shortcut works, and one that
/// isn't AOM's goes on, however busy AOM is.
final class KeyChordBook: @unchecked Sendable {
    struct Page {
        var triggers: [KeyTapChord: [Trigger]] = [:]
        var groups: [ActivationGroup] = []
        /// Capture, text capture and clipboard shortcuts.
        var builtins = Set<KeyTapChord>()
        /// Chords whose owner depends on what only main knows: the title-bar
        /// snap's ⌃⌥ keys and Pause Recording.
        var asks = Set<KeyTapChord>()
        /// Hot keys stand in for the triggers in a password field.
        var secureInput = false

        /// A group with a condition reads windows, displays or the battery.
        var groupsNeedMain: Bool { groups.contains { $0.isEnabled && !($0.conditions?.isEmpty ?? true) } }
        var bound: Set<KeyTapChord> { builtins.union(asks).union(triggers.keys) }
    }

    /// What is true at this moment, read without the main thread.
    struct Now {
        var recordsShortcut: () -> Bool = { KeyboardMonitor.recordsAnyShortcut.value }
        var isOn: () -> Bool = { AutomationGate.isOn }
        var allowsTriggers: () -> Bool = { TriggerSuppression.shared.allows(kind: .keyboard) }
        var front: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        /// The selection overlay or the clipboard panel shows, or the
        /// title-bar snap is on (Esc cancels a gesture on show).
        var escapeCloses: () -> Bool = { KeyTap.escapeCloses || TitleBarWindowSnap.isOn() }
    }

    private let page = AOMLocked(Page())
    private let now: Now

    init(now: Now = Now()) { self.now = now }

    func write(_ change: (inout Page) -> Void) { page.withValue(change) }

    /// Another set of bindings. Whether hot keys stand in stays as it is: they
    /// may be up already, when a password field has the keyboard.
    func turn(to next: Page) {
        write { page in
            let secureInput = page.secureInput
            page = next
            page.secureInput = secureInput
        }
    }

    func judge(_ key: KeyTapKey) -> KeyTapVerdict {
        guard !now.recordsShortcut() else { return .theirs }
        if key.keyCode == KeyTapPlan.escape, now.escapeCloses() { return .ask }
        let page = self.page.value
        let chord = KeyTapChord(key)
        guard page.builtins.contains(chord) || page.asks.contains(chord) || page.triggers[chord] != nil, now.isOn() else { return .theirs }
        if page.secureInput { return .ask }
        let front = now.front()
        // The person's own bindings win over AOM's, as on the main thread.
        if let triggers = page.triggers[chord], now.allowsTriggers() {
            if page.groupsNeedMain { return .ask }
            let live = TriggerResolver.resolve(triggers, payload: true, frontBundleID: front, payloadOf: { _ in true },
                                               appBundleIDOf: { $0.appBundleID }, groups: page.groups,
                                               activationGroupIDOf: { $0.activationGroupID })
            if !live.isEmpty { return .mine(app: front) }
        }
        if page.asks.contains(chord) { return .ask }
        return page.builtins.contains(chord) ? .mine(app: front) : .theirs
    }
}
