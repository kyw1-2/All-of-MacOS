import AOMCore
import AppKit

/// 9.8: the source of a selection, only when it is certain. Reads no
/// clipboard, presses no keys and loads nothing.
enum QuoteSourceResolver {
    /// Nil when it isn't certain: the person types it.
    static func source(of selection: TextSelection) async -> QuoteSource? { nil }
}
