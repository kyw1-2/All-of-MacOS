import Carbon
import CoreGraphics

/// 7.54: the key events AOM types itself, moved from the app's
/// `SyntheticInput` and `ActionExecutor` (which forward here) so the Files
/// dialog helper in AOMCore types Go to Folder paths the same way.
public enum AOMSyntheticKeys {
    /// The tag on every event AOM posts, so its own monitors and taps skip them.
    public static let selfTag: Int64 = 0x475454

    /// One key pair for a typed character. Always a private event source: a
    /// `.hidSystemState` source carrying ⇧ or ⌘ flags latches that modifier in
    /// the HID system state after the key-up (observed on macOS 27.2), which
    /// then shifts or command-modifies the user's next physical keystrokes.
    public static func textEvents(_ units: [UInt16], keyCode: CGKeyCode = 0, shifted: Bool = false) -> (CGEvent, CGEvent)? {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return nil }
        for event in [down, up] {
            event.flags = shifted ? .maskShift : []
            event.setIntegerValueField(.eventSourceUserData, value: selfTag)
            event.setIntegerValueField(.keyboardEventKeyboardType, value: Int64(LMGetKbdType()))
            units.withUnsafeBufferPointer { event.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) }
        }
        return (down, up)
    }
}
