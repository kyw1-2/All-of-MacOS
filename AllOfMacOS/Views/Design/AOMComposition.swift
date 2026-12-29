import AOMCore
import AppKit

/// A single keyDown, synchronously bracketed around AppKit's own IME delivery.
/// Never commit on the editor's behalf or queue a retry against a new query.
@MainActor
final class AOMComposition {
    typealias Action = @MainActor () -> Void
    typealias Prepare = @MainActor (String) -> Action?

    private(set) var deliveringMarkedReturn = false
    private var epoch: UInt = 0
    private var converting = false

    func cancel() {
        epoch &+= 1
        converting = false
    }

    func otherKey(marked: @autoclosure () -> Bool) {
        epoch &+= 1
        if converting && !marked() { converting = false }
    }

    static func eligible(text: String, range: NSRange, source: String?,
                         modifiers: NSEvent.ModifierFlags, repeated: Bool) -> Bool {
        guard source?.hasPrefix("com.apple.inputmethod.Korean.") == true, !repeated,
              modifiers.intersection([.command, .option, .control, .shift, .function]).isEmpty else { return false }
        let value = text as NSString
        guard range.location != NSNotFound, range.location >= 0, range.location < value.length,
              range.length == value.length - range.location else { return false }
        let mark = value.substring(with: range)
        return mark.count == 1 && mark.unicodeScalars.allSatisfy { TextSelectionClassifier.isHangul($0.value) }
    }

    func sendReturn(_ event: NSEvent, editor: NSTextView?, source: () -> String?,
                    ownsQuery: () -> Bool, prepare: Prepare?, native: () -> Void) {
        epoch &+= 1
        let ticket = epoch
        // Option-Return starts Hanja selection. The next Return belongs to
        // that conversion, even if the marked candidate still looks Korean.
        if event.modifierFlags.contains(.option) { converting = true }
        guard let editor, editor.hasMarkedText() else {
            if !event.modifierFlags.contains(.option) { converting = false }
            native()
            return
        }
        let nested = deliveringMarkedReturn
        deliveringMarkedReturn = true
        defer { deliveringMarkedReturn = nested }
        let before = editor.string
        let input = source()
        guard !nested, !converting, let prepare,
              Self.eligible(text: before, range: editor.markedRange(), source: input,
                            modifiers: event.modifierFlags, repeated: event.isARepeat),
              ownsQuery(), let execute = prepare(before) else {
            native()
            return
        }
        native()
        guard ticket == epoch, ownsQuery(), !editor.hasMarkedText(), source() == input,
              editor.string.utf8.elementsEqual(before.utf8) else { return }
        execute()
    }
}
