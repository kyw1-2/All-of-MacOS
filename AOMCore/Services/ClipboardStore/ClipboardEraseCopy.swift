import AppKit
import Combine
import Foundation
import Vision
import ImageIO

/// Shared wording for Erase History confirmations.
public enum ClipboardEraseCopy {
    public static func message(unpinned: Int) -> String {
        "\(unpinned) unpinned item\(unpinned == 1 ? "" : "s") will be deleted. Pinboards and pinned items are kept, and Undo Delete restores the erased items until you quit."
    }
}
