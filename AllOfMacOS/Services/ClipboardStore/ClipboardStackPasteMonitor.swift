import AOMCore
import AppKit

/// A stack owns Cmd-V only while its floating session is open. A consuming event
/// tap prevents the destination from reading the previous clipboard value before
/// the next stack item has been written. Our injected events bypass every AOM tap.
///
/// 9.2: on the thread of AOM's other taps. Every key typed anywhere waited for
/// AOM's main thread while a stack was open; only V with ⌘ does.
@MainActor
final class ClipboardStackPasteMonitor {
    private var tap: KeyTap?
    var onPaste: ((Bool) -> Bool)?

    private static let v: UInt16 = 9
    /// ⌘V with every other modifier: which one pastes plain text can be changed
    /// while a stack is open.
    nonisolated static let chords: Set<KeyTapChord> = {
        let others: [CGEventFlags] = [.maskShift, .maskAlternate, .maskControl]
        return Set((0..<8).map { bits in
            let flags = others.indices.filter { bits & (1 << $0) != 0 }.reduce(CGEventFlags.maskCommand) { $0.union(others[$1]) }
            return KeyTapChord(keyCode: 9, modifiers: flags.rawValue)
        })
    }()

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return false }
        tap = KeyTap(plan: KeyTapPlan(bound: Self.chords), ignoring: SyntheticInput.selfTag, followsTyping: { false },
                     judge: { Self.chords.contains(KeyTapChord($0)) ? .ask : .theirs },
                     answer: { [weak self] key in MainActor.assumeIsolated { self?.takes(key) ?? false } }, lost: {})
        return tap != nil
    }

    private func takes(_ key: KeyTapKey) -> Bool {
        guard key.standing == .asked, key.kind == .down, key.keyCode == Self.v, !KeyboardMonitor.isRecordingShortcut else { return false }
        let modifiers = NSEvent.ModifierFlags(rawValue: UInt(key.flags.rawValue)).intersection([.command, .option, .control, .shift])
        let allowed = NSEvent.ModifierFlags.command.union(ClipboardPreferences.shared.plainModifier.flags)
        guard modifiers.contains(.command), modifiers.subtracting(allowed).isEmpty else { return false }
        return onPaste?(ClipboardPreferences.shared.isPlain(modifiers)) == true
    }

    func stop() {
        tap?.invalidate()
        tap = nil
    }

    static func isFrontmost(_ target: NSRunningApplication) -> Bool {
        guard !target.isTerminated, let front = NSWorkspace.shared.frontmostApplication else { return false }
        return front.processIdentifier == target.processIdentifier && front.bundleIdentifier == target.bundleIdentifier
    }

    /// Targeted injection preserves physical modifier state, including a held
    /// Command key, and cannot redirect a queued paste into another process.
    static func sendPaste(to target: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted(), isFrontmost(target),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
            event.postToPid(target.processIdentifier)
        }
        return true
    }
}
