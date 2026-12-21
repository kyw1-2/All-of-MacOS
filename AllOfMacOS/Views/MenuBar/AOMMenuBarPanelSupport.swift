import AOMCore
import AppKit


/// 7.24 (Itsycal's adjustStatusItemWidthIfNecessary): a status item whose
/// number gains a digit ("9:59" → "10:00", "9°" → "10°") grew by a digit
/// and pushed the icons beside it. Each item keeps the most digits it has
/// shown and pads shorter readings with figure spaces (a digit's width in a
/// monospaced-digit font), so it never shrinks back and forth.
enum AOMStatusItemWidth {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var widest: [String: Int] = [:]

    /// Pure: `text` with `figureSpaces` U+2007 in front of its first digit.
    static func padded(_ text: String, toDigits digits: Int) -> String {
        let have = text.filter(\.isNumber).count
        guard have > 0, digits > have, let first = text.firstIndex(where: \.isNumber) else { return text }
        var out = text
        out.insert(contentsOf: String(repeating: "\u{2007}", count: digits - have), at: first)
        return out
    }

    static func stable(_ text: String, key: String, minimumDigits: Int = 0) -> String {
        lock.lock()
        let digits = max(minimumDigits, widest[key] ?? 0, text.filter(\.isNumber).count)
        widest[key] = digits
        lock.unlock()
        return padded(text, toDigits: digits)
    }

    static func reset(_ key: String) { lock.lock(); widest[key] = nil; lock.unlock() }
}

/// 7.24: AOM's own icon shows another module's reading (the weather).
enum AOMCombinedStatus {
    static let didChange = Notification.Name("AOMCombinedStatusDidChange")
}
