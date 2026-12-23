import Foundation

/// 7.24.1 (7.19 P1-1): compiled regular expressions, kept. Several hot paths
/// (trigger filters on every signal, Folder Rules on every file, workflow
/// conditions, the Quick Entry parser on every keystroke) compiled the same
/// pattern each call. Patterns are keyed with their options; at most 256 are
/// kept, and a pattern that doesn't compile is remembered as such.
public enum AOMRegexCache {
    private struct Key: Hashable { let pattern: String; let options: UInt }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [Key: NSRegularExpression?] = [:]
    nonisolated(unsafe) private static var risky: [String: Bool] = [:]

    public static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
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

    /// 7.27: a user pattern that a backtracking engine can take exponential
    /// time on: a quantified group that itself repeats (`(a+)+`, `(\w*)*`,
    /// `(.+){2,}`).
    /// Presets from elsewhere carry patterns, and one such pattern froze the
    /// matching thread on a 1,000-character title.
    ///
    /// 7.27.1: a scan of the group structure instead of one regular
    /// expression, which skipped nested groups (`((a)+)+`, `(?:(a+))+`) and
    /// alternation (`(a|aa)+`). A repeated group is risky when anything inside
    /// it, at any depth, repeats, or when it offers alternatives that overlap
    /// (one a prefix of another, or empty): `(a|b)+` stays allowed.
    ///
    /// 9.2: worked out once for each pattern, not for every title and file.
    public static func isRisky(_ pattern: String) -> Bool {
        lock.lock()
        let known = risky[pattern]
        lock.unlock()
        if let known { return known }
        let answer = repeatsARepeat(pattern)
        lock.lock()
        if risky.count >= 256 { risky.removeAll(keepingCapacity: true) }
        risky[pattern] = answer
        lock.unlock()
        return answer
    }

    private static func repeatsARepeat(_ pattern: String) -> Bool {
        let chars = Array(pattern.unicodeScalars)
        // Per open group: where it opens, and whether it holds a repeat (or
        // overlapping alternatives) at any depth.
        var stack: [(start: Int, risky: Bool)] = []
        var index = 0
        /// The length of a repeat (`+`, `*`, `{n,}`, `{n,m}` with m > 1) at `at`, 0 if none.
        func repeatLength(at: Int) -> Int {
            guard at < chars.count else { return 0 }
            if chars[at] == "+" || chars[at] == "*" { return 1 }
            guard chars[at] == "{" else { return 0 }
            var end = at + 1, body = ""
            while end < chars.count, chars[end] != "}" { body.unicodeScalars.append(chars[end]); end += 1 }
            guard end < chars.count else { return 0 }
            let parts = body.split(separator: ",", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), parts.allSatisfy({ $0.allSatisfy(\.isNumber) }), !parts[0].isEmpty || parts.count == 2 else { return 0 }
            if parts.count == 1 { return Int(parts[0]).map { $0 > 1 ? end - at + 1 : 0 } ?? 0 }
            if parts[1].isEmpty { return end - at + 1 }
            return (Int(parts[1]) ?? 0) > 1 ? end - at + 1 : 0
        }
        func markRepeat() { if !stack.isEmpty { stack[stack.count - 1].risky = true } }
        /// The group's top-level alternatives overlap: one is a prefix of another.
        func overlappingAlternatives(from start: Int, to end: Int) -> Bool {
            var body = start + 1
            if body < end, chars[body] == "?" { body += 2 } // (?:  (?=  (?i …
            var alternatives: [[Unicode.Scalar]] = [[]], depth = 0, at = body
            while at < end {
                let char = chars[at]
                if char == "\\", at + 1 < end { alternatives[alternatives.count - 1] += [char, chars[at + 1]]; at += 2; continue }
                if char == "(" { depth += 1 } else if char == ")" { depth -= 1 }
                if char == "|", depth == 0 { alternatives.append([]) } else { alternatives[alternatives.count - 1].append(char) }
                at += 1
            }
            guard alternatives.count > 1 else { return false }
            for (i, a) in alternatives.enumerated() {
                for (j, b) in alternatives.enumerated() where i != j && a.count <= b.count {
                    if Array(b.prefix(a.count)) == a { return true }
                }
            }
            return false
        }
        while index < chars.count {
            let char = chars[index]
            switch char {
            case "\\":
                index += 2
                let length = repeatLength(at: index)
                if length > 0 { markRepeat(); index += length }
                continue
            case "[":
                // A character class is one atom; skip to its closing bracket.
                var end = index + 1
                if end < chars.count, chars[end] == "^" { end += 1 }
                if end < chars.count, chars[end] == "]" { end += 1 }
                while end < chars.count, chars[end] != "]" { end += chars[end] == "\\" ? 2 : 1 }
                index = end + 1
                let length = repeatLength(at: index)
                if length > 0 { markRepeat(); index += length }
                continue
            case "(":
                stack.append((index, false))
            case ")":
                guard let group = stack.popLast() else { break }
                let inner = group.risky || overlappingAlternatives(from: group.start, to: index)
                let length = repeatLength(at: index + 1)
                if length > 0 {
                    if inner { return true }
                    markRepeat()
                    index += length
                } else if inner {
                    markRepeat() // the enclosing group holds a repeat too
                }
            default:
                let length = repeatLength(at: index + 1)
                if length > 0 { markRepeat(); index += length }
            }
            index += 1
        }
        return false
    }

    public static let longestUserPattern = 512

    /// `regex` for patterns that come from users or presets: a risky one is
    /// refused (nil), as an invalid one is.
    public static func userRegex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        guard pattern.count <= longestUserPattern, !isRisky(pattern) else { return nil }
        return regex(pattern, options: options)
    }
}
