import AppKit
import Combine
import Foundation
import Vision
import ImageIO

// 7.27: split out of ClipboardStore.swift (one type per file).

/// Shared wording for Erase History confirmations.
public enum ClipboardEraseCopy {
    public static func message(unpinned: Int) -> String {
        "\(unpinned) unpinned item\(unpinned == 1 ? "" : "s") will be deleted. Pinboards and pinned items are kept, and Undo Delete restores the erased items until you quit."
    }
}
