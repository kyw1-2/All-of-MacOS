import Foundation

// AOM 7.12 (Kaleidoscope's text diff): line and character differences.
// Characters are grapheme clusters, so a Korean syllable or an emoji stays whole.
public enum PaletteTextDiff {
    public enum LineChange: Equatable, Sendable {
        case same(String)
        case removed(String)
        case added(String)
        case changed(old: String, new: String, oldSpan: Range<Int>, newSpan: Range<Int>)
    }

    /// Pure callers ask for exact edits. Cancellation never returns a partial script.
    public static func lines(_ old: String, _ new: String, shouldStop: () -> Bool = { false }) -> [LineChange] {
        (try? compare(old, new, includeSame: true, interactive: false, shouldStop: shouldStop)) ?? []
    }

    public static func changes(_ old: String, _ new: String, shouldStop: () -> Bool = { false }) -> [LineChange] {
        (try? compare(old, new, includeSame: false, interactive: false, shouldStop: shouldStop)) ?? []
    }

    public static let newlineAtEnd = "⏎ (newline at end)"

    /// A real line cannot contain the LF at the end of the sentinel.
    public static func split(_ text: String) -> [String] {
        let text = text.utf8.contains(13) ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") { lines.removeLast(); lines.append(newlineAtEnd + "\n") }
        return lines
    }

    public static func display(_ line: String) -> String {
        line.hasSuffix("\n") ? String(line.dropLast()) : line
    }

    enum Stop: Error { case cancelled, tooLarge }

    // A 2,000 × 2,000 table fits in 16 MB. Myers used to save the entire
    // triangular trace even for unrelated texts: (D+1)(D+3) Int32 elements.
    // Keep the trace below 4.3 MB, independently of the number of lines.
    static let tableCells = 4_000_000
    static let traceLimit = 1_024
    static let linearWorkLimit = 16_000_000
    static let lineLimit = 131_072
    static let byteLimit = 16 * 1_024 * 1_024

    static func check(_ shouldStop: () -> Bool) throws {
        if shouldStop() { throw Stop.cancelled }
    }

    static func compare(_ old: String, _ new: String, includeSame: Bool,
                        interactive: Bool, shouldStop: () -> Bool) throws -> [LineChange] {
        try check(shouldStop)
        if !includeSame, old == new { return [] }
        if interactive {
            guard old.utf8.count <= byteLimit, new.utf8.count <= byteLimit - old.utf8.count else { throw Stop.tooLarge }
            // Count before splitting: a short string of just LFs can still
            // allocate millions of lines on the clipboard comparison screen.
            var remaining = lineLimit - 2
            for text in [old, new] {
                for byte in text.utf8 where byte == 10 {
                    remaining -= 1
                    if remaining < 0 { throw Stop.tooLarge }
                    if remaining % 1024 == 0 { try check(shouldStop) }
                }
            }
        }
        try check(shouldStop)
        let a = split(old)
        try check(shouldStop)
        let b = split(new)
        var head = 0, tail = 0
        while head < a.count, head < b.count, a[head] == b[head] {
            if head % 256 == 0 { try check(shouldStop) }
            head += 1
        }
        while tail < a.count - head, tail < b.count - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] {
            if tail % 256 == 0 { try check(shouldStop) }
            tail += 1
        }
        try check(shouldStop)
        let ops = try middleScript(Array(a[head..<(a.count - tail)]), Array(b[head..<(b.count - tail)]),
                                   interactive: interactive, shouldStop: shouldStop)
        let edits = try paired(ops, includeSame: includeSame, shouldStop: shouldStop)
        try check(shouldStop)
        guard includeSame else { return edits }
        return a[..<head].map { .same($0) } + edits + a[(a.count - tail)...].map { .same($0) }
    }

    /// Pair deletions and insertions in their original order. Index runs
    /// instead of holding two extra arrays of the unpaired lines.
    static func paired(_ ops: [LineChange], includeSame: Bool, shouldStop: () -> Bool) throws -> [LineChange] {
        var result: [LineChange] = []
        var index = 0
        while index < ops.count {
            if index % 128 == 0 { try check(shouldStop) }
            switch ops[index] {
            case .same:
                if includeSame { result.append(ops[index]) }
                index += 1
            case .removed:
                let start = index
                while index < ops.count, case .removed = ops[index] { index += 1 }
                let split = index
                while index < ops.count, case .added = ops[index] { index += 1 }
                let count = min(split - start, index - split)
                for i in 0..<count {
                    if i % 64 == 0 { try check(shouldStop) }
                    guard case .removed(let old) = ops[start + i], case .added(let new) = ops[split + i] else { continue }
                    let (before, after) = try spans(old, new, shouldStop: shouldStop)
                    result.append(.changed(old: old, new: new, oldSpan: before, newSpan: after))
                }
                result.append(contentsOf: ops[(start + count)..<split])
                result.append(contentsOf: ops[(split + count)..<index])
            case .added, .changed:
                result.append(ops[index]); index += 1
            }
        }
        return result
    }

    private static func middleScript(_ a: [String], _ b: [String], interactive: Bool,
                                     shouldStop: () -> Bool) throws -> [LineChange] {
        let n = a.count, m = b.count
        if n == 0 || m == 0 { return a.map { .removed($0) } + b.map { .added($0) } }
        let ids = try numbered(a, b, shouldStop: shouldStop)
        // If no right-hand ID was assigned on the left, the LCS is empty.
        // This proves the same delete-then-insert script even with repeats.
        guard let common = ids.y.first(where: { $0 < ids.leftCount }) else {
            return a.map { .removed($0) } + b.map { .added($0) }
        }
        if n <= tableCells / m {
            return try tableScript(a, b, x: ids.x, y: ids.y, shouldStop: shouldStop)
        }
        if abs(n - m) <= traceLimit,
           let script = try myers(a, b, x: ids.x, y: ids.y, distanceLimit: traceLimit, shouldStop: shouldStop) {
            return script
        }
        let matches: [(Int, Int)]
        if !ids.y.contains(where: { $0 < ids.leftCount && $0 != common }) {
            // Exactly one shared value. Matching its occurrences in sequence
            // reaches min(left count, right count), a tight upper bound.
            let left = ids.x.indices.filter { ids.x[$0] == common }
            let right = ids.y.indices.filter { ids.y[$0] == common }
            matches = Array(zip(left, right))
        } else {
            // Never return an approximate script as an exact comparison.
            guard !interactive || n <= linearWorkLimit / m else { throw Stop.tooLarge }
            matches = try linearMatches(ids.x, ids.y, shouldStop: shouldStop)
        }
        try check(shouldStop)
        var ops: [LineChange] = []
        var i = 0, j = 0
        for (left, right) in matches {
            if (i + j) % 128 == 0 { try check(shouldStop) }
            while i < left { ops.append(.removed(a[i])); i += 1 }
            while j < right { ops.append(.added(b[j])); j += 1 }
            ops.append(.same(a[i])); i += 1; j += 1
        }
        while i < n { ops.append(.removed(a[i])); i += 1 }
        while j < m { ops.append(.added(b[j])); j += 1 }
        return ops
    }

    /// One dictionary using Swift String equality, including equivalent Unicode.
    static func numbered(_ a: [String], _ b: [String], shouldStop: () -> Bool) throws
        -> (x: [Int32], y: [Int32], leftCount: Int32) {
        var numbers: [String: Int32] = [:]
        numbers.reserveCapacity(a.count + b.count)
        func indexes(_ lines: [String]) throws -> [Int32] {
            var result: [Int32] = []
            result.reserveCapacity(lines.count)
            for line in lines {
                if result.count % 256 == 0 { try check(shouldStop) }
                if let known = numbers[line] { result.append(known) }
                else {
                    let next = Int32(numbers.count)
                    numbers[line] = next
                    result.append(next)
                }
            }
            return result
        }
        let x = try indexes(a)
        let count = Int32(numbers.count)
        return (x, try indexes(b), count)
    }

    static func tableScript(_ a: [String], _ b: [String], x: [Int32], y: [Int32],
                            shouldStop: () -> Bool) throws -> [LineChange] {
        let n = a.count, m = b.count
        let width = m + 1
        var table = [Int32](repeating: 0, count: (n + 1) * width)
        for i in stride(from: n - 1, through: 0, by: -1) {
            if i % 64 == 0 { try check(shouldStop) }
            let row = i * width, below = row + width
            let line = x[i]
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[row + j] = line == y[j] ? table[below + j + 1] + 1 : max(table[below + j], table[row + j + 1])
            }
        }
        var ops: [LineChange] = []
        var i = 0, j = 0
        while i < n, j < m {
            if x[i] == y[j] { ops.append(.same(a[i])); i += 1; j += 1 }
            else if table[(i + 1) * width + j] >= table[i * width + j + 1] { ops.append(.removed(a[i])); i += 1 }
            else { ops.append(.added(b[j])); j += 1 }
        }
        while i < n { ops.append(.removed(a[i])); i += 1 }
        while j < m { ops.append(.added(b[j])); j += 1 }
        return ops
    }

    /// Myers for nearby edits. Exhaustion is not a shorter or partial script.
    static func myers(_ a: [String], _ b: [String], x: [Int32], y: [Int32], distanceLimit: Int,
                      shouldStop: () -> Bool) throws -> [LineChange]? {
        let n = x.count, m = y.count, limit = min(n + m, distanceLimit), offset = limit + 1
        var v = [Int32](repeating: 0, count: 2 * offset + 1)
        var trace: [[Int32]] = []
        var found = false
        search: for d in 0...limit {
            if d % 16 == 0 { try check(shouldStop) }
            trace.append(Array(v[(offset - d - 1)...(offset + d + 1)]))
            for k in stride(from: -d, through: d, by: 2) {
                let down = k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1])
                var col = Int(down ? v[offset + k + 1] : v[offset + k - 1] + 1)
                var row = col - k
                while col < n, row < m, x[col] == y[row] {
                    col += 1; row += 1
                    if col % 1024 == 0 { try check(shouldStop) }
                }
                v[offset + k] = Int32(col)
                if col >= n, row >= m { found = true; break search }
            }
        }
        try check(shouldStop)
        guard found else { return nil }
        var removed = Set<Int>(), inserted = Set<Int>()
        var col = n, row = m
        for d in stride(from: trace.count - 1, through: 1, by: -1) {
            let saved = trace[d], k = col - row
            let down = k == -d || (k != d && saved[k + d] < saved[k + d + 2])
            let previous = down ? k + 1 : k - 1
            col = Int(saved[previous + d + 1])
            row = col - previous
            if down { inserted.insert(row) } else { removed.insert(col) }
        }
        var ops: [LineChange] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if ops.count % 256 == 0 { try check(shouldStop) }
            if i < a.count, removed.contains(i) { ops.append(.removed(a[i])); i += 1 }
            else if j < b.count, inserted.contains(j) { ops.append(.added(b[j])); j += 1 }
            else if i < a.count, j < b.count { ops.append(.same(a[i])); i += 1; j += 1 }
            else if i < a.count { ops.append(.removed(a[i])); i += 1 }
            else { ops.append(.added(b[j])); j += 1 }
        }
        return ops
    }

    /// The differing middle in extended grapheme clusters. Walk from both
    /// ends instead of allocating an array of Character for each entire line.
    public static func span(_ old: String, _ new: String) -> (Range<Int>, Range<Int>) {
        // This caller never requests cancellation.
        (try? spans(old, new, shouldStop: { false })) ?? (0..<old.count, 0..<new.count)
    }

    private static func spans(_ old: String, _ new: String, shouldStop: () -> Bool) throws -> (Range<Int>, Range<Int>) {
        var a = old.startIndex, b = new.startIndex, prefix = 0
        while a < old.endIndex, b < new.endIndex, old[a] == new[b] {
            old.formIndex(after: &a); new.formIndex(after: &b)
            prefix += 1
            if prefix % 2048 == 0 { try check(shouldStop) }
        }
        var x = old.endIndex, y = new.endIndex, suffix = 0
        while x > a, y > b {
            let i = old.index(before: x), j = new.index(before: y)
            guard old[i] == new[j] else { break }
            x = i; y = j; suffix += 1
            if suffix % 2048 == 0 { try check(shouldStop) }
        }
        return (prefix..<(prefix + old.distance(from: a, to: x)), prefix..<(prefix + new.distance(from: b, to: y)))
    }

    /// "결제액 12[0],000원" — the span in brackets, so it reads without colour.
    public static func marked(_ line: String, _ span: Range<Int>) -> String {
        guard span.lowerBound >= 0,
              let start = line.index(line.startIndex, offsetBy: span.lowerBound, limitedBy: line.endIndex),
              let end = line.index(start, offsetBy: span.count, limitedBy: line.endIndex) else { return line }
        let before = line[..<start], middle = line[start..<end], after = line[end...]
        return middle.isEmpty ? "\(before)‸\(after)" : "\(before)[\(middle)]\(after)"
    }
}
