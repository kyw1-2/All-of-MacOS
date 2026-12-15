import Foundation

/// 8.0.2 (Ghidra, Scroll Reverser `SourceRow` 0000100 row 1): the horizontal
/// axis has its own mode instead of always following the vertical one.
public enum HorizontalScrollMode: Int, CaseIterable, Sendable {
    /// Horizontal follows the vertical reverse setting (the old behaviour).
    case matchVertical = 0
    /// Never reverse horizontal wheel motion, even when vertical is reversed.
    case natural = 1
    /// Reverse horizontal wheel motion even when vertical is left alone.
    case reversed = 2

    public var title: String {
        switch self {
        case .matchVertical: return "Same as vertical"
        case .natural: return "Don't reverse"
        case .reversed: return "Always reverse"
        }
    }
}

/// Which axes of one discrete wheel event to flip.
public struct ScrollAxisFlip: Equatable, Sendable {
    public var vertical: Bool
    public var horizontal: Bool
    public var any: Bool { vertical || horizontal }

    public init(vertical: Bool, horizontal: Bool) {
        self.vertical = vertical
        self.horizontal = horizontal
    }

    public static func wheel(reverseVertical: Bool, horizontal mode: HorizontalScrollMode) -> ScrollAxisFlip {
        switch mode {
        case .matchVertical: return ScrollAxisFlip(vertical: reverseVertical, horizontal: reverseVertical)
        case .natural: return ScrollAxisFlip(vertical: reverseVertical, horizontal: false)
        case .reversed: return ScrollAxisFlip(vertical: reverseVertical, horizontal: true)
        }
    }
}
