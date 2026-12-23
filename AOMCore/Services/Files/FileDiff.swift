import CoreImage
import Foundation

/// 7.29 (DeepSeek R3, Kaleidoscope): what differs between two files. Text by
/// lines (Myers' O((N+M)·D) diff, with a time budget like Kaleidoscope's
/// `KSTextScopeDiffingTimeout`), images by a difference picture. Folder
/// compare (7.5) lists files; PDFs keep Compare PDFs.
public enum TextDiff {
    public enum Line: Equatable {
        case same(String)
        case removed(String)
        case added(String)
    }

    /// A row of the side-by-side view: left, right, or both.
    /// 7.37 (D5): with each side's line number and what the row is, so the
    /// view marks it with a symbol and VoiceOver reads it without colour, and
    /// a blank line that was added differs from a side with no line at all.
    public struct Row: Equatable {
        public enum Kind: Equatable { case same, removed, added, modified }
        public var left: String?
        public var right: String?
        /// 1-based line numbers in each file; nil where that side has no line.
        public var leftNumber: Int?
        public var rightNumber: Int?
        public var kind: Kind
        public var changed: Bool { kind != .same }

        public init(left: String?, right: String?, leftNumber: Int? = nil, rightNumber: Int? = nil, kind: Kind? = nil) {
            self.left = left
            self.right = right
            self.leftNumber = leftNumber
            self.rightNumber = rightNumber
            self.kind = kind ?? (left == nil ? .added : right == nil ? .removed : left == right ? .same : .modified)
        }
    }

    /// Memory the search may keep, in saved positions (8 bytes each): 64 MB.
    /// 7.29.2: the trace used to copy the whole frontier for every edit step,
    /// so two large files that differ throughout grew it by gigabytes inside
    /// the time budget (measured 2.3 GB at d = 3,840 for 20,000-line files).
    public static let tracePositions = 8_000_000
    /// Longer files aren't compared line by line (an 8 MB file of short
    /// lines is millions of rows).
    public static let lineLimit = 1_000_000

    /// The edit script turning `old` into `new`; nil when the files differ
    /// too much to show line by line within the time or memory budget.
    public static func diff(_ old: [String], _ new: [String], deadline: Date = .distantFuture,
                     tracePositions: Int = tracePositions) -> [Line]? {
        guard old.count <= lineLimit, new.count <= lineLimit else { return nil }
        // Lines both share at the start and the end cost nothing to keep.
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let head = old[..<prefix].map(Line.same)
        let tail = old[(old.count - suffix)...].map(Line.same)
        let a = Array(old[prefix..<(old.count - suffix)]), b = Array(new[prefix..<(new.count - suffix)])
        guard let middle = middleDiff(a, b, deadline: deadline, tracePositions: tracePositions) else { return nil }
        return head + middle + tail
    }

    private static func middleDiff(_ old: [String], _ new: [String], deadline: Date, tracePositions: Int) -> [Line]? {
        let n = old.count, m = new.count
        if n == 0 { return new.map(Line.added) }
        if m == 0 { return old.map(Line.removed) }
        // Lines as integers, so the inner loop compares numbers.
        var ids: [String: Int] = [:]
        let a = old.map { line -> Int in if let id = ids[line] { return id }; let id = ids.count; ids[line] = id; return id }
        let b = new.map { line -> Int in if let id = ids[line] { return id }; let id = ids.count; ids[line] = id; return id }
        // Step d saves 2d + 3 positions, so d steps keep about d² of them.
        let limit = Swift.min(n + m, Int(Double(Swift.max(tracePositions, 9)).squareRoot()) - 1)
        let offset = limit + 1
        var v = [Int](repeating: 0, count: 2 * offset + 1)
        // trace[d] = v[k] for k in -(d+1)...(d+1), before step d.
        var trace: [[Int]] = []
        var found = false
        outer: for d in 0...limit {
            if d % 64 == 0, Date() > deadline { return nil }
            trace.append(Array(v[(offset - d - 1)...(offset + d + 1)]))
            for k in stride(from: -d, through: d, by: 2) {
                let index = k + offset
                var x = (k == -d || (k != d && v[index - 1] < v[index + 1])) ? v[index + 1] : v[index - 1] + 1
                var y = x - k
                while x < n, y < m, a[x] == b[y] { x += 1; y += 1 }
                v[index] = x
                if x >= n, y >= m { found = true; break outer }
            }
        }
        guard found else { return nil }
        // Walk the trace back to the start.
        var x = n, y = m
        var script: [Line] = []
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let saved = trace[d]
            func at(_ k: Int) -> Int { saved[k + d + 1] }
            let k = x - y
            let previousK = (k == -d || (k != d && at(k - 1) < at(k + 1))) ? k + 1 : k - 1
            let previousX = at(previousK)
            let previousY = previousX - previousK
            while x > previousX, y > previousY { script.append(.same(old[x - 1])); x -= 1; y -= 1 }
            if d > 0 {
                if x == previousX { script.append(.added(new[y - 1])); y -= 1 } else { script.append(.removed(old[x - 1])); x -= 1 }
            }
        }
        return script.reversed()
    }

    /// Side by side: a removal next to the addition that follows it, each
    /// side numbered as in its file.
    public static func rows(_ lines: [Line]) -> [Row] {
        var rows: [Row] = []
        rows.reserveCapacity(lines.count)
        var removed: [String] = [], added: [String] = []
        var leftLine = 0, rightLine = 0
        func flush() {
            for index in 0..<Swift.max(removed.count, added.count) {
                let left = index < removed.count ? removed[index] : nil
                let right = index < added.count ? added[index] : nil
                var leftNumber: Int?, rightNumber: Int?
                if left != nil { leftLine += 1; leftNumber = leftLine }
                if right != nil { rightLine += 1; rightNumber = rightLine }
                let kind: Row.Kind = left == nil ? .added : (right == nil ? .removed : .modified)
                rows.append(Row(left: left, right: right, leftNumber: leftNumber, rightNumber: rightNumber, kind: kind))
            }
            removed.removeAll(keepingCapacity: true)
            added.removeAll(keepingCapacity: true)
        }
        for line in lines {
            switch line {
            case .same(let text):
                flush()
                leftLine += 1
                rightLine += 1
                rows.append(Row(left: text, right: text, leftNumber: leftLine, rightNumber: rightLine, kind: .same))
            case .removed(let text): removed.append(text)
            case .added(let text): added.append(text)
            }
        }
        flush()
        return rows
    }

    /// 9.2: a Windows line ending is one. Cut at each of its two characters,
    /// every line was followed by an empty one, and a file differed in all of
    /// them from the same text with Mac line endings.
    public static func lines(_ text: String) -> [String] {
        (text.utf8.contains(13) ? text.replacingOccurrences(of: "\r\n", with: "\n") : text).components(separatedBy: .newlines)
    }

    /// (added, removed) line counts.
    public static func counts(_ lines: [Line]) -> (added: Int, removed: Int) {
        lines.reduce((0, 0)) { total, line in
            switch line {
            case .added: return (total.0 + 1, total.1)
            case .removed: return (total.0, total.1 + 1)
            case .same: return total
            }
        }
    }
}

public enum ImageDiff {
    /// One for all pictures: making it sets Metal up (9.2, re-review 10-29).
    private static let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    /// The two images' absolute difference (black = same), the second scaled
    /// onto the first's size, and the share of pixels that differ.
    public static func difference(_ first: CGImage, _ second: CGImage, threshold: Double = 0.02) -> (image: CGImage, changed: Double)? {
        defer { context.clearCaches() }
        let a = CIImage(cgImage: first)
        var b = CIImage(cgImage: second)
        if b.extent.size != a.extent.size {
            b = b.transformed(by: CGAffineTransform(scaleX: a.extent.width / b.extent.width, y: a.extent.height / b.extent.height))
        }
        guard let filter = CIFilter(name: "CIDifferenceBlendMode") else { return nil }
        filter.setValue(b, forKey: kCIInputImageKey)
        filter.setValue(a, forKey: kCIInputBackgroundImageKey)
        guard let output = filter.outputImage?.cropped(to: a.extent),
              let image = context.createCGImage(output, from: a.extent) else { return nil }
        return (image, changedShare(image, threshold: threshold))
    }

    /// Share of pixels whose largest channel difference passes `threshold`
    /// (sampled on a grid of at most 512 × 512).
    public static func changedShare(_ image: CGImage, threshold: Double) -> Double {
        let width = min(512, image.width), height = min(512, image.height)
        guard width > 0, height > 0 else { return 0 }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let limit = UInt8(max(0, min(255, threshold * 255)))
        var changed = 0
        for index in stride(from: 0, to: pixels.count, by: 4) where max(pixels[index], pixels[index + 1], pixels[index + 2]) > limit {
            changed += 1
        }
        return Double(changed) / Double(width * height)
    }
}
