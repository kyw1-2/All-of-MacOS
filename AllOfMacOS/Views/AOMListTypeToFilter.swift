import AOMCore
import AppKit
import Carbon
import SwiftUI

/// A single letter or digit starts the page's existing Find field, only
/// when the collection owns focus. This isn't a window or global key monitor.
@MainActor
enum AOMListTypeToFilter {
    static func seed(_ press: KeyPress, listFocused: Bool, recording: Bool = false) -> String? {
        guard listFocused, !recording, !KeyboardMonitor.isRecordingShortcut,
              let candidate = seed(press.characters, modifiers: press.modifiers),
              let window = NSApp.keyWindow, window.attachedSheet == nil, NSApp.modalWindow == nil,
              !(window.firstResponder is NSTextInputClient),
              isDirectKeyboardLayout else { return nil }
        return candidate
    }

    nonisolated static func seed(_ characters: String, modifiers: SwiftUI.EventModifiers) -> String? {
        guard modifiers.intersection([.command, .control, .option]).isEmpty,
              characters.count == 1,
              characters.unicodeScalars.contains(where: {
                  CharacterSet.alphanumerics.contains($0) && !CharacterSet.nonBaseCharacters.contains($0)
              }),
              characters.unicodeScalars.allSatisfy({
                  CharacterSet.alphanumerics.contains($0) || CharacterSet.nonBaseCharacters.contains($0)
              }) else { return nil }
        return characters
    }

    /// IME engines own uncommitted keystrokes. Don't turn the first Roman
    /// key of a Korean/Japanese/etc. composition into an unrelated search;
    /// Find (⌘F) hands the keyboard directly to the real text field.
    private static var isDirectKeyboardLayout: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        let kind = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue()
        return CFEqual(kind, kTISTypeKeyboardLayout)
    }
}

extension KeyPress {
    /// The key as shortcuts are written, in lower case. With the Korean input
    /// source on SwiftUI says "ㅊ" for ⌘C; the event it was made from knows better.
    var shortcutKey: KeyEquivalent {
        let said = String(key.character)
        guard AOMKeyLetter.isForeign(said), let event = NSApp.currentEvent, event.type == .keyDown,
              let letter = AOMKeyLetter.of(event).first else { return KeyEquivalent(said.lowercased().first ?? key.character) }
        return KeyEquivalent(letter)
    }
}
