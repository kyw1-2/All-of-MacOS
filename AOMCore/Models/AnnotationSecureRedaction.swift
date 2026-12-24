import Foundation
import CoreGraphics

/// Pixel pipeline behind the "Secure Blur" redaction style.
///
/// Plain blur is a linear filter and can be partially inverted; pixelation of
/// small blocks leaks shapes. Secure Blur therefore keeps only one average
/// colour per coarse block (information is destroyed here), smooths those
/// blocks, adds seeded noise and finally guarantees that no output pixel is
/// bit-identical to the source pixel at the same position. Everything is
/// integer arithmetic on an RGBA8 buffer, so it is deterministic for a given
/// region + seed (stable preview, stable tests).
public enum AnnotationSecureRedaction {
    /// RGBA8 (premultiplied-last, alpha forced opaque on output) buffer.
    public struct Buffer {
        public var width: Int
        public var height: Int
        public var pixels: [UInt8]
    }

    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 32 * 1024 * 1024 // 7.27: bytes as well as entries
        return cache
    }()

    /// 7.27: drops every cached source and result (Flatten Redactions).
    public static func clearCaches() { cache.removeAllObjects(); regionCache.removeAllObjects() }

    private final class CachedRegion {
        let source: CGImage // Retain identity so an allocator cannot recycle its address.
        let output: CGImage
        init(source: CGImage, output: CGImage) { self.source = source; self.output = output }
    }
    private static let regionCache: NSCache<NSString, CachedRegion> = {
        let result = NSCache<NSString, CachedRegion>()
        result.countLimit = 32
        result.totalCostLimit = 64 * 1024 * 1024
        return result
    }()

    /// Immutable base-image identity is checked before cropping or touching pixels.
    public static func secureBlur(baseImage: CGImage, sourceRect: CGRect, blockSize: CGFloat, seed: UUID) -> CGImage? {
        guard !sourceRect.isNull, !sourceRect.isInfinite,
              [sourceRect.minX, sourceRect.minY, sourceRect.width, sourceRect.height].allSatisfy(\.isFinite) else { return nil }
        let rect = sourceRect.integral.intersection(CGRect(x: 0, y: 0, width: baseImage.width, height: baseImage.height))
        guard !rect.isEmpty else { return nil }
        let block = min(4096, max(4, blockSize.isFinite ? blockSize.rounded() : 16))
        let key = "\(ObjectIdentifier(baseImage))-\(rect)-\(block)-\(seed)" as NSString
        if let value = regionCache.object(forKey: key) { return value.output }
        guard let region = baseImage.cropping(to: rect), let output = secureBlur(region: region, blockSize: block, seed: seed) else { return nil }
        // 9.2: the capture is the document's own, one for all of its blurs.
        // Counted with each, two blurs of a large one already threw the other out.
        regionCache.setObject(CachedRegion(source: baseImage, output: output), forKey: key,
                              cost: output.bytesPerRow * output.height)
        return output
    }

    public static func rgba(_ image: CGImage) -> Buffer? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, Int64(width) * Int64(height) <= 100_000_000 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Buffer(width: width, height: height, pixels: pixels) : nil
    }

    public static func image(from buffer: Buffer) -> CGImage? {
        let data = Data(buffer.pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: buffer.width, height: buffer.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: buffer.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// The secure replacement for `region` (same pixel size, fully opaque).
    public static func secureBlur(region: CGImage, blockSize: CGFloat, seed: UUID) -> CGImage? {
        let block = Int(min(4096, max(4, blockSize.isFinite ? blockSize.rounded() : 16)))
        guard let source = rgba(region) else { return nil }
        let key = "\(seed.uuidString)-\(region.width)x\(region.height)-\(block)-\(fingerprint(source))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        var output = mosaic(source, block: block)
        // Two box passes approximate a Gaussian over the block grid.
        let radius = max(1, block / 2)
        boxBlur(&output, radius: radius)
        boxBlur(&output, radius: radius)
        addNoise(&output, seed: seed, amplitude: 10)
        breakIdentity(&output, original: source)
        guard let image = image(from: output) else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// One average colour per `block × block` cell; alpha becomes opaque.
    public static func mosaic(_ source: Buffer, block: Int) -> Buffer {
        var out = source
        let w = source.width, h = source.height
        source.pixels.withUnsafeBufferPointer { from in
            out.pixels.withUnsafeMutableBufferPointer { to in
                var by = 0
                while by < h {
                    var bx = 0
                    let bh = min(block, h - by)
                    while bx < w {
                        let bw = min(block, w - bx)
                        var sum = (0, 0, 0)
                        for y in by..<(by + bh) {
                            var i = (y * w + bx) * 4
                            for _ in 0..<bw {
                                sum.0 += Int(from[i]); sum.1 += Int(from[i + 1]); sum.2 += Int(from[i + 2])
                                i += 4
                            }
                        }
                        let count = bw * bh
                        let avg = (UInt8(sum.0 / count), UInt8(sum.1 / count), UInt8(sum.2 / count))
                        for y in by..<(by + bh) {
                            var i = (y * w + bx) * 4
                            for _ in 0..<bw {
                                to[i] = avg.0; to[i + 1] = avg.1; to[i + 2] = avg.2; to[i + 3] = 255
                                i += 4
                            }
                        }
                        bx += block
                    }
                    by += block
                }
            }
        }
        return out
    }

    /// Separable running-sum box blur on RGB with clamped edges.
    ///
    /// 9.3.1: the same numbers, read a row at a time. Down a column each pixel
    /// lies in another part of the memory, and a large area, drawn anew with
    /// every step while it is sized, held the editor up.
    public static func boxBlur(_ buffer: inout Buffer, radius: Int) {
        let w = buffer.width, h = buffer.height
        guard w > 1 || h > 1 else { return }
        var temp = buffer.pixels
        var sums = [Int](repeating: 0, count: w * 3)
        let span = 2 * radius + 1
        buffer.pixels.withUnsafeMutableBufferPointer { pixels in
            temp.withUnsafeMutableBufferPointer { across in
                sums.withUnsafeMutableBufferPointer { sums in
                    // Horizontal.
                    for y in 0..<h {
                        let row = y * w
                        for c in 0..<3 {
                            var sum = 0
                            for k in -radius...radius { sum += Int(pixels[(row + min(max(k, 0), w - 1)) * 4 + c]) }
                            for x in 0..<w {
                                across[(row + x) * 4 + c] = UInt8(sum / span)
                                let outIndex = min(max(x - radius, 0), w - 1)
                                let inIndex = min(max(x + radius + 1, 0), w - 1)
                                sum += Int(pixels[(row + inIndex) * 4 + c]) - Int(pixels[(row + outIndex) * 4 + c])
                            }
                        }
                    }
                    // Vertical: the running sums of a whole row side by side.
                    for k in -radius...radius {
                        let row = min(max(k, 0), h - 1) * w
                        for x in 0..<w {
                            for c in 0..<3 { sums[x * 3 + c] += Int(across[(row + x) * 4 + c]) }
                        }
                    }
                    for y in 0..<h {
                        let row = y * w
                        let outRow = min(max(y - radius, 0), h - 1) * w
                        let inRow = min(max(y + radius + 1, 0), h - 1) * w
                        for x in 0..<w {
                            for c in 0..<3 {
                                let sum = sums[x * 3 + c]
                                pixels[(row + x) * 4 + c] = UInt8(sum / span)
                                sums[x * 3 + c] = sum + Int(across[(inRow + x) * 4 + c]) - Int(across[(outRow + x) * 4 + c])
                            }
                        }
                    }
                    for i in stride(from: 3, to: pixels.count, by: 4) { pixels[i] = 255 }
                }
            }
        }
    }

    /// Deterministic ±`amplitude` noise (xorshift64*, seeded from the object id).
    public static func addNoise(_ buffer: inout Buffer, seed: UUID, amplitude: Int) {
        var state: UInt64 = withUnsafeBytes(of: seed.uuid) { raw in
            raw.load(fromByteOffset: 0, as: UInt64.self) ^ raw.load(fromByteOffset: 8, as: UInt64.self)
        }
        if state == 0 { state = 0x9E37_79B9_7F4A_7C15 }
        let range = UInt64(2 * amplitude + 1)
        buffer.pixels.withUnsafeMutableBufferPointer { pixels in
            for i in stride(from: 0, to: pixels.count, by: 4) {
                for c in 0..<3 {
                    state ^= state >> 12; state ^= state << 25; state ^= state >> 27
                    let random = Int((state &* 2_685_821_657_736_338_717) % range) - amplitude
                    pixels[i + c] = UInt8(min(255, max(0, Int(pixels[i + c]) + random)))
                }
                pixels[i + 3] = 255
            }
        }
    }

    /// Guarantees no output pixel equals the original pixel at that position.
    public static func breakIdentity(_ buffer: inout Buffer, original: Buffer) {
        guard buffer.pixels.count == original.pixels.count else { return }
        original.pixels.withUnsafeBufferPointer { before in
            buffer.pixels.withUnsafeMutableBufferPointer { pixels in
                for i in stride(from: 0, to: pixels.count, by: 4)
                where pixels[i] == before[i] && pixels[i + 1] == before[i + 1] && pixels[i + 2] == before[i + 2] {
                    let value = pixels[i]
                    pixels[i] = value >= 128 ? value - 3 : value + 3
                }
            }
        }
    }

    /// FNV-1a over every pixel, so the cache never serves another region's output.
    private static func fingerprint(_ buffer: Buffer) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in buffer.pixels { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16)
    }
}
