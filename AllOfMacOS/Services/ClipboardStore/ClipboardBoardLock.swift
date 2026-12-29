import Foundation
import LocalAuthentication
import AOMCore

/// 8.9 (R-242): opens a locked pinboard with Touch ID, or the login password
/// where Touch ID is missing or off. Nothing about the board's items is
/// shown before this succeeds.
@MainActor
enum ClipboardBoardLock {
    /// Unlocks `board` for `ClipboardStore.boardUnlockDuration`. True when it
    /// is open (or was never locked).
    static func unlock(_ board: ClipboardPinboard, in store: ClipboardStore) async -> Bool {
        guard store.isBoardLocked(board.id) else { return true }
        if store.isBoardOpen(board.id) { return true }
        guard await authenticate(reason: "open the locked pinboard “\(board.name)”") else { return false }
        store.markBoardUnlocked(id: board.id)
        return true
    }

    /// Removing a lock asks for the same proof as opening the board.
    static func removeLock(_ board: ClipboardPinboard, in store: ClipboardStore) async {
        guard store.isBoardLocked(board.id),
              await authenticate(reason: "remove the lock from the pinboard “\(board.name)”") else { return }
        store.setBoardLocked(id: board.id, locked: false)
    }

    private static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
