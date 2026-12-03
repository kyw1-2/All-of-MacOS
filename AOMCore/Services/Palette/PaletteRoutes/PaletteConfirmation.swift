import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// A question asked inside the panel before something that cannot be
/// undone (Raycast's confirmAlert): Cancel is the selected row, ↩ on a held
/// key does not repeat into it, and esc goes back to the screen below.
public struct PaletteConfirmation {
    public enum After: Equatable {
        /// Back to the screen that asked (Kill Apps, the uninstall review).
        case pop
        /// Close the launcher first; `restoresFocus` gives the front app its focus back.
        case close(restoresFocus: Bool)
    }

    public let title: String
    public let message: String
    public let confirmTitle: String
    public var symbol = "exclamationmark.triangle.fill"
    public var destructive = true
    public var after: After = .pop
    public let run: () -> Void

    public init(title: String, message: String, confirmTitle: String, symbol: String = "exclamationmark.triangle.fill",
                destructive: Bool = true, after: After = .pop, run: @escaping () -> Void) {
        self.title = title; self.message = message; self.confirmTitle = confirmTitle; self.symbol = symbol
        self.destructive = destructive; self.after = after; self.run = run
    }
}
