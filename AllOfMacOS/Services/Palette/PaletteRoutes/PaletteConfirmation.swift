import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// A question asked inside the panel before something that cannot be
/// undone (Raycast's confirmAlert): Cancel is the selected row, ↩ on a held
/// key does not repeat into it, and esc goes back to the screen below.
struct PaletteConfirmation {
    enum After: Equatable {
        /// Back to the screen that asked (Kill Apps, the uninstall review).
        case pop
        /// Close the launcher first; `restoresFocus` gives the front app its focus back.
        case close(restoresFocus: Bool)
    }

    let title: String
    let message: String
    let confirmTitle: String
    var symbol = "exclamationmark.triangle.fill"
    var destructive = true
    var after: After = .pop
    let run: () -> Void
}
