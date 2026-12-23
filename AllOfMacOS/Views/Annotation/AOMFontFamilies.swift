import AppKit

/// The Mac's font families in order. Listing and sorting a few hundred of them
/// happened with every drawing of the text options; now once, and again when a
/// font is installed or removed.
@MainActor
enum AOMFontFamilies {
    private static var known: [String]?
    private static var observer: NSObjectProtocol?

    static var all: [String] {
        if let known { return known }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSFont.fontSetChangedNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { known = nil }
            }
        }
        let families = NSFontManager.shared.availableFontFamilies.sorted()
        known = families
        return families
    }
}
