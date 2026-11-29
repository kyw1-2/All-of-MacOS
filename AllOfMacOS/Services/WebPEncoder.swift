import Accelerate
import AppKit
import Darwin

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
