import AppKit
import SwiftUI

/// 8.5 (Raycast parity, "Return once"): a Return pressed while Korean is
/// composing commits the syllable and acts in the same press. A Hangul
/// syllable has no candidate to choose, so the commit is the word as typed.
/// Japanese and Chinese keep a Return that only commits, because there it
/// picks the conversion. Before, every composing Return only committed, so
/// a Korean search needed Return twice.
@MainActor
enum AOMComposition {
    /// The text the field editor in `window` is composing, or nil.
    static func markedText(in window: NSWindow?) -> String? {
        guard let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() else { return nil }
        let range = editor.markedRange()
        let text = editor.string as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= text.length else { return "" }
        return text.substring(with: range)
    }

    /// Hangul syllables and jamo only (modern, compatibility and extended).
    nonisolated static func isHangul(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x1100...0x11FF, 0x3131...0x318E, 0xA960...0xA97F, 0xAC00...0xD7A3, 0xD7B0...0xD7FF: return true
            default: return false
            }
        }
    }

    /// True when this Return should both commit and act: Korean is
    /// composing, the key is plain (no modifier) and not a repeat.
    static func returnRunsAfterCommit(in window: NSWindow?, modifiers: EventModifiers) -> Bool {
        guard let marked = markedText(in: window), isHangul(marked) else { return false }
        return modifiers.intersection([.command, .shift, .control, .option]).isEmpty
            && NSApp.currentEvent?.isARepeat != true
    }

    /// Runs `action` once the input method has committed and the view has
    /// seen the new text (its onChange handlers ran): a short wait, then a
    /// few checks. Text still composing after them cancels the action.
    static func afterCommit(in window: NSWindow?, _ action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            for _ in 0..<4 {
                try? await Task.sleep(nanoseconds: 30_000_000)
                if (window?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                    action()
                    return
                }
            }
        }
    }
}
