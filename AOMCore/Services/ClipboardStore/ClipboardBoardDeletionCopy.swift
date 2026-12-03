import AppKit
import Combine
import Foundation
import Vision
import ImageIO

// 7.27: split out of ClipboardStore.swift (one type per file).

/// Shared wording for deleting a pinboard (panel, Studio).
public enum ClipboardBoardDeletionCopy {
    public static func message(onlyHere: Int) -> String {
        guard onlyHere > 0 else {
            return "Every item on this pinboard is also on another pinboard, so no item is deleted. Undo Delete restores the pinboard until you quit."
        }
        return "Like Paste, you can delete the pinboard together with the \(onlyHere) item\(onlyHere == 1 ? "" : "s") that \(onlyHere == 1 ? "is" : "are") on no other pinboard, or keep them in Clipboard History, where they follow your history limits. Undo Delete restores either choice until you quit."
    }
}
