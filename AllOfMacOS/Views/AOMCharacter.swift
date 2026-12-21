import AOMCore
import SwiftUI

/// 7.32 (design-7.32 §2): a page's figures read as one phrase — "15 items,
/// 2 pinboards and 10 pinned" — instead of the middle-dot meta strings
/// ("15 items · 2 pinboards · 10 pinned") that read as template chrome.
enum AOMMeta {
    static func phrase(_ parts: [String]) -> String {
        ListFormatter.localizedString(byJoining: parts.filter { !$0.isEmpty })
    }
}

/// 7.32 (code-health compile timing): `cond ? [.isSelected, .isButton] : .isButton`
/// mixes an array literal and an implicit member in one ternary, which sent
/// the type checker through every `ExpressibleByArrayLiteral` overload — up to
/// 4.4 s for one view body on CI. One typed call says the same thing.
extension AccessibilityTraits {
    /// `base`, plus `.isSelected` when `selected`.
    static func aomSelected(_ selected: Bool, base: AccessibilityTraits = []) -> AccessibilityTraits {
        selected ? base.union(.isSelected) : base
    }

    /// `traits` when `condition`, none otherwise.
    static func aomIf(_ condition: Bool, _ traits: AccessibilityTraits) -> AccessibilityTraits {
        condition ? traits : []
    }
}
