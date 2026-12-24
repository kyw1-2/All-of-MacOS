import AOMCore
import AppKit
import SwiftUI

/// 9.3 (U5): how something is taken away. A screen says which of the four it
/// is; whether there is a question, what Return does and how it comes back
/// follow from that.
///
/// - Out of a list (a favorite, the shelf): at once, and the word is "Remove".
/// - It can come back (a clip, a rule, a menu): at once with `now`, with Undo in
///   the toast and in the Edit menu after it.
/// - Several at once: `ask(.several)`, with their number in the title.
/// - It can't come back (the server's files, a history): `ask(.forGood)`,
///   where Return doesn't answer.
@MainActor
enum AOMDelete {
    enum Level { case several, forGood }

    /// Does it, says so, and brings it back with Undo or ⌘Z.
    /// - name: for the Edit menu, "Delete Menu".
    static func now(_ name: String, said: String, undoManager: UndoManager?, toast: AOMToastModel?,
                    perform: @escaping @MainActor () -> Void, revert: @escaping @MainActor () -> Void) {
        AOMUndo.perform(name, undoManager: undoManager, perform: perform, revert: revert)
        toast?.show(said, actionTitle: "Undo", undoRegistered: undoManager != nil) {
            if let undoManager { undoManager.undo() } else { revert() }
        }
    }

    /// True: go on. `button` names what is done to what: "Move to Trash".
    static func ask(_ level: Level, _ title: String, _ message: String, button: String) -> Bool {
        AOMOverlayActivation.runModal(alert(level, title, message, button: button)) == .alertFirstButtonReturn
    }

    static func alert(_ level: Level, _ title: String, _ message: String, button: String) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        let go = alert.addButton(withTitle: button)
        go.hasDestructiveAction = true
        go.keyEquivalent = level == .forGood ? "" : "\r"
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return alert
    }
}
