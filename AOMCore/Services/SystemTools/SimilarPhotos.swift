import Accelerate
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 9.5: pictures that show the same: one in two sizes, or several taken in a
/// row. Duplicates have the same bytes; these don't. Each picture is looked at
/// as 32 by 32 greys, on this Mac.
public enum SimilarPhotos {
    public struct Print: Sendable {
        public let url: URL
        public let bytes: Int64
        public let width: Int
        public let height: Int
        /// By the camera, or else the file's.
        public let taken: Date?
        /// Whether each spot is brighter than the one to its right.
        let steps: UInt64
        /// The greys about their middle, all of one length: two are multiplied to compare them.
        let greys: [Float]

        public init(url: URL, bytes: Int64, width: Int, height: Int, taken: Date?, steps: UInt64, greys: [Float]) {
            (self.url, self.bytes, self.width, self.height, self.taken, self.steps, self.greys) = (url, bytes, width, height, taken, steps, greys)
        }

        var pixels: Int { width * height }
        var shape: Double { height == 0 ? 0 : Double(width) / Double(height) }
    }

    static let side = 32
    /// The same picture, smaller or packed again.
    static let alike: Float = 0.985
    /// One after the other, by the same hand.
    static let nearlyAlike: Float = 0.9
    static let burst: TimeInterval = 20

    public static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension.lowercased())?.conforms(to: .image) == true
    }

    /// Nil for what can't be read, is tiny, or is one plain colour.
    public static func look(at file: FileTools.SizedFile) -> Print? {
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = facts[kCGImagePropertyPixelWidth] as? Int, var height = facts[kCGImagePropertyPixelHeight] as? Int, min(width, height) >= 64,
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 128] as CFDictionary) else { return nil }
        // Lying on its side: 5 to 8.
        if let turned = facts[kCGImagePropertyOrientation] as? Int, turned > 4 { swap(&width, &height) }
        guard let (steps, greys) = greys(of: small) else { return nil }
        let exif = facts[kCGImagePropertyExifDictionary] as? [CFString: Any]
        return Print(url: file.url, bytes: file.size, width: width, height: height,
                     taken: (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(date) ?? file.created, steps: steps, greys: greys)
    }

    static func greys(of image: CGImage) -> (steps: UInt64, greys: [Float])? {
        var bytes = [UInt8](repeating: 0, count: side * side)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var greys = bytes.map(Float.init)
        let mean = vDSP.mean(greys)
        greys = vDSP.add(-mean, greys)
        let length = vDSP.sumOfSquares(greys).squareRoot()
        // Less than three steps of grey on average is one plain colour.
        guard length > 3 * Float(side) else { return nil }
        // Eight rows of eight steps, from blocks of four by four.
        func block(_ x: Int, _ y: Int) -> Float { (0..<4).reduce(0) { sum, row in sum + (0..<4).reduce(0) { $0 + greys[(y * 4 + row) * side + min(side - 1, x * 4 + $1)] } } }
        var steps: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 { steps = steps << 1 | (block(x, y) > block(x + 1, y) ? 1 : 0) } }
        return (steps, vDSP.divide(greys, length))
    }

    private static func date(_ text: String) -> Date? {
        let parts = text.split { $0 == ":" || $0 == " " }.compactMap { Int($0) }
        guard parts.count >= 6 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4], second: parts[5]))
    }

    static func areAlike(_ a: Print, _ b: Print) -> Bool {
        // Most pairs end here.
        guard (a.steps ^ b.steps).nonzeroBitCount <= 16, abs(a.shape - b.shape) <= 0.03 * max(a.shape, b.shape) else { return false }
        let likeness = vDSP.dot(a.greys, b.greys)
        if likeness >= alike { return true }
        guard likeness >= nearlyAlike, a.width == b.width, a.height == b.height, let first = a.taken, let second = b.taken else { return false }
        return abs(first.timeIntervalSince(second)) <= burst
    }

    /// Sets of two and more, the one worth keeping first: the most pixels, then
    /// the most bytes, then the oldest. Each is like the first of its set, so a
    /// long row of pictures that change little by little doesn't become one.
    public static func sets(_ prints: [Print], isCancelled: () -> Bool = { false }) -> [[Print]] {
        let ordered = prints.sorted { a, b in
            (b.pixels, b.bytes, a.taken ?? .distantFuture, a.url.path) < (a.pixels, a.bytes, b.taken ?? .distantFuture, b.url.path)
        }
        var taken = [Bool](repeating: false, count: ordered.count), sets: [[Print]] = []
        for first in ordered.indices where !taken[first] {
            if isCancelled() { return [] }
            var set = [ordered[first]]
            for other in ordered.indices[(first + 1)...] where !taken[other] && areAlike(ordered[first], ordered[other]) {
                taken[other] = true
                set.append(ordered[other])
            }
            if set.count > 1 { sets.append(set) }
        }
        return sets.sorted { $0.dropFirst().reduce(0) { $0 + $1.bytes } > $1.dropFirst().reduce(0) { $0 + $1.bytes } }
    }

    public static func find(_ files: [FileTools.SizedFile], isCancelled: @escaping @Sendable () -> Bool = { false }) -> [[Print]] {
        let pictures = files.filter { isPicture($0.url) }
        let prints = AOMLocked([Print]())
        DispatchQueue.concurrentPerform(iterations: pictures.count) { index in
            guard !isCancelled() else { return }
            autoreleasepool { if let print = look(at: pictures[index]) { prints.withValue { $0.append(print) } } }
        }
        return isCancelled() ? [] : sets(prints.value, isCancelled: isCancelled)
    }
}
