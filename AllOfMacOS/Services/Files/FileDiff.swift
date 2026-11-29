import CoreImage
import Foundation

/// 7.29 (DeepSeek R3, Kaleidoscope): what differs between two files. Text by
/// lines (Myers' O((N+M)·D) diff, with a time budget like Kaleidoscope's
/// `KSTextScopeDiffingTimeout`), images by a difference picture. Folder
/// compare (7.5) lists files; PDFs keep Compare PDFs.
enum TextDiff {
    enum Line: Equatable {
        case same(String)
        case removed(String)
        case added(String)
    }

    /// A row of the side-by-side view: left, right, or both.
    struct Row: Equatable {
        var left: String?
        var right: String?
        var changed: Bool { left != right }
    }

    /// The edit script turning `old` into `new`; nil when the budget ran out
    /// (the files differ too much to show line by line in time).
    static func diff(_ old: [String], _ new: [String], deadline: Date = .distantFuture) -> [Line]? {
        let n = old.count, m = new.count
        if n == 0 { return new.map(Line.added) }
        if m == 0 { return old.map(Line.removed) }
        // Lines as integers, so the inner loop compares numbers.
        var ids: [String: Int] = [:]
        let a = old.map { line -> Int in if let id = ids[line] { return id }; let id = ids.count; ids[line] = id; return id }
        let b = new.map { line -> Int in if let id = ids[line] { return id }; let id = ids.count; ids[line] = id; return id }
        let max = n + m
        var v = [Int](repeating: 0, count: 2 * max + 2)
        var trace: [[Int]] = []
        var found = false
        outer: for d in 0...max {
            if d % 64 == 0, Date() > deadline { return nil }
            trace.append(v)
            for k in stride(from: -d, through: d, by: 2) {
                let index = k + max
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
            let k = x - y
            let index = k + max
            let previousK = (k == -d || (k != d && saved[index - 1] < saved[index + 1])) ? k + 1 : k - 1
            let previousX = saved[previousK + max]
            let previousY = previousX - previousK
            while x > previousX, y > previousY { script.append(.same(old[x - 1])); x -= 1; y -= 1 }
            if d > 0 {
                if x == previousX { script.append(.added(new[y - 1])); y -= 1 } else { script.append(.removed(old[x - 1])); x -= 1 }
            }
        }
        return script.reversed()
    }

    /// Side by side: a removal next to the addition that follows it.
    static func rows(_ lines: [Line]) -> [Row] {
        var rows: [Row] = []
        var removed: [String] = [], added: [String] = []
        func flush() {
            for index in 0..<Swift.max(removed.count, added.count) {
                rows.append(Row(left: index < removed.count ? removed[index] : nil, right: index < added.count ? added[index] : nil))
            }
            removed.removeAll(); added.removeAll()
        }
        for line in lines {
            switch line {
            case .same(let text): flush(); rows.append(Row(left: text, right: text))
            case .removed(let text): removed.append(text)
            case .added(let text): added.append(text)
            }
        }
        flush()
        return rows
    }

    static func lines(_ text: String) -> [String] { text.components(separatedBy: .newlines) }

    /// (added, removed) line counts.
    static func counts(_ lines: [Line]) -> (added: Int, removed: Int) {
        lines.reduce((0, 0)) { total, line in
            switch line {
            case .added: return (total.0 + 1, total.1)
            case .removed: return (total.0, total.1 + 1)
            case .same: return total
            }
        }
    }
}

enum ImageDiff {
    /// The two images' absolute difference (black = same), the second scaled
    /// onto the first's size, and the share of pixels that differ.
    static func difference(_ first: CGImage, _ second: CGImage, threshold: Double = 0.02) -> (image: CGImage, changed: Double)? {
        let context = CIContext(options: [.useSoftwareRenderer: false])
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
    static func changedShare(_ image: CGImage, threshold: Double) -> Double {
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
