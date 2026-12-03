import AOMCore
import Accelerate
import AppKit
import Darwin
import ImageIO

/// Uses the packaged libwebp codec, independently of Homebrew on the recipient's Mac.
enum WebPEncoder {
    private typealias Encode = @convention(c) (UnsafePointer<UInt8>?, Int32, Int32, Int32, Float, UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?) -> Int
    private typealias Free = @convention(c) (UnsafeMutableRawPointer?) -> Void

    /// 7.27: libwebp is opened once per process (it was opened and closed
    /// for every image).
    private static let codec: (encode: Encode, free: Free)? = {
        // SwiftPM test executables have no app Frameworks folder. Only tests may
        // use the developer-installed codec; distributed apps use their signed copy.
        let candidates = PresetManager.isRunningTests
            ? ["/opt/homebrew/opt/webp/lib/libwebp.7.dylib", "/usr/local/opt/webp/lib/libwebp.7.dylib"] : []
        let bundled = Bundle.main.privateFrameworksURL?.appendingPathComponent("libwebp.7.dylib").path
        guard let path = ([bundled].compactMap { $0 } + candidates).first(where: { FileManager.default.fileExists(atPath: $0) }),
              let library = dlopen(path, RTLD_NOW | RTLD_LOCAL),
              let encodeSymbol = dlsym(library, "WebPEncodeRGBA"), let freeSymbol = dlsym(library, "WebPFree") else { return nil }
        return (unsafeBitCast(encodeSymbol, to: Encode.self), unsafeBitCast(freeSymbol, to: Free.self))
    }()

    /// 7.37 (R1): whether the bundled codec loads on this Mac. Settings says
    /// so before a WebP save is attempted, not after it fails.
    static var isAvailable: Bool { codec != nil }

    /// 7.37 (R1): `--aom-selftest-webp`. Encodes a 64×48 picture — a clear
    /// third, a half-transparent third, an opaque third — with the bundled
    /// codec, decodes it with ImageIO and compares the size and the alpha.
    /// CI runs it from the DMG on macOS 14 and 27.
    static func selfTest() -> [String: Any] {
        let width = 64, height = 48
        var report: [String: Any] = ["os": ProcessInfo.processInfo.operatingSystemVersionString, "codec": isAvailable]
        func failed(_ reason: String) -> [String: Any] { report["success"] = false; report["error"] = reason; return report }
        guard let image = selfTestImage(width: width, height: height) else { return failed("no test picture") }
        guard let data = encode(image: image, quality: 1) else {
            return failed(isAvailable ? "the codec did not encode" : "the bundled codec did not load")
        }
        report["bytes"] = data.count
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return failed("ImageIO did not decode the WebP") }
        report["width"] = decoded.width
        report["height"] = decoded.height
        guard let alpha = alphaSamples(decoded, xs: [width / 6, width / 2, width * 5 / 6], y: height / 2) else {
            return failed("could not read the decoded picture")
        }
        report["alpha"] = alpha
        let sizeMatches = decoded.width == width && decoded.height == height
        let alphaMatches = alpha.count == 3 && alpha[0] <= 2 && abs(alpha[1] - 128) <= 8 && alpha[2] >= 253
        report["success"] = sizeMatches && alphaMatches
        if !sizeMatches { report["error"] = "decoded \(decoded.width)×\(decoded.height), not \(width)×\(height)" }
        else if !alphaMatches { report["error"] = "alpha \(alpha), expected about [0, 128, 255]" }
        return report
    }

    private static func selfTestImage(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let third = CGFloat(width) / 3
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 1, green: 0.2, blue: 0.1, alpha: 128.0 / 255))
        context.fill(CGRect(x: third, y: 0, width: third, height: CGFloat(height)))
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 1, alpha: 1))
        context.fill(CGRect(x: 2 * third, y: 0, width: CGFloat(width) - 2 * third, height: CGFloat(height)))
        return context.makeImage()
    }

    /// The alpha at a few points of one row (0–255).
    private static func alphaSamples(_ image: CGImage, xs: [Int], y: Int) -> [Int]? {
        let stride = image.width * 4
        var pixels = [UInt8](repeating: 0, count: stride * image.height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: stride,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn, y < image.height else { return nil }
        return xs.filter { $0 < image.width }.map { Int(pixels[y * stride + $0 * 4 + 3]) }
    }

    static func encode(image: CGImage, quality: Double) -> Data? {
        guard image.width > 0, image.height > 0, image.width <= 16383, image.height <= 16383,
              Int64(image.width) * Int64(image.height) <= 100_000_000 else { return nil }
        guard let codec = Self.codec else { return nil }
        let encode = codec.encode, free = codec.free
        let stride = image.width * 4
        var rgba = [UInt8](repeating: 0, count: stride * image.height)
        return rgba.withUnsafeMutableBytes { pixels in
            guard let context = CGContext(data: pixels.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: stride,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let bytes = pixels.bindMemory(to: UInt8.self)
            // libwebp accepts straight alpha; undo CGContext's premultiplication
            // (7.27: vImage, in place, instead of a per-byte Swift loop).
            var buffer = vImage_Buffer(data: pixels.baseAddress, height: vImagePixelCount(image.height),
                                       width: vImagePixelCount(image.width), rowBytes: stride)
            guard vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
            var output: UnsafeMutablePointer<UInt8>?
            let size = encode(bytes.baseAddress, Int32(image.width), Int32(image.height), Int32(stride),
                              Float(min(1, max(0.1, quality)) * 100), &output)
            guard size > 0, let output else { return nil }
            defer { free(UnsafeMutableRawPointer(output)) }
            return Data(bytes: output, count: size)
        }
    }
}
