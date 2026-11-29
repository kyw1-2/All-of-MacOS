import Foundation

/// 7.24.1 (7.19 P1-1): compiled regular expressions, kept. Several hot paths
/// (trigger filters on every signal, Folder Rules on every file, workflow
/// conditions, the Quick Entry parser on every keystroke) compiled the same
/// pattern each call. Patterns are keyed with their options; at most 256 are
/// kept, and a pattern that doesn't compile is remembered as such.
enum AOMRegexCache {
    private struct Key: Hashable { let pattern: String; let options: UInt }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [Key: NSRegularExpression?] = [:]

    static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = Key(pattern: pattern, options: options.rawValue)
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let compiled = try? NSRegularExpression(pattern: pattern, options: options)
        lock.lock()
        if cache.count >= 256 { cache.removeAll(keepingCapacity: true) }
        cache[key] = .some(compiled)
        lock.unlock()
        return compiled
    }

    static var count: Int { lock.lock(); defer { lock.unlock() }; return cache.count }

    /// 7.27: a user pattern that a backtracking engine can take exponential
    /// time on: a quantified group that itself repeats (`(a+)+`, `(\w*)*`,
    /// `(.+){2,}`).
    /// Presets from elsewhere carry patterns, and one such pattern froze the
    /// matching thread on a 1,000-character title.
    static func isRisky(_ pattern: String) -> Bool {
        nestedQuantifier?.firstMatch(in: pattern, range: NSRange(pattern.startIndex..., in: pattern)) != nil
    }

    private static let nestedQuantifier = try? NSRegularExpression(
        pattern: #"\((?:[^()\\]|\\.)*(?:[+*]|\{\d*,\d*\})(?:[^()\\]|\\.)*\)(?:[+*]|\{\d*,\d*\})"#)

    /// `regex` for patterns that come from users or presets: a risky one is
    /// refused (nil), as an invalid one is.
    static func userRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        guard pattern.count <= 512, !isRisky(pattern) else { return nil }
        return regex(pattern, options: options)
    }
}
