import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AOMCore

final class GIFBuffers913Tests: XCTestCase {
    // Count live source pixels via the provider's release callback. This is
    // independent of allocator reuse, and does not measure total process RSS.
    private typealias Counts = AOMLocked<(live: Int, peak: Int)>
    private let width = 480, height = 270, frames = 60

    private func picture(_ index: Int, _ counts: Counts) throws -> CGImage {
        let size = width * height * 4
        let pixels = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 64)
        pixels.initializeMemory(as: UInt8.self, repeating: UInt8(index * 4), count: size)
        counts.withValue { $0.live += size; $0.peak = max($0.peak, $0.live) }
        let info = Unmanaged.passRetained(counts).toOpaque()
        guard let provider = CGDataProvider(dataInfo: info, data: pixels, size: size, releaseData: { info, bytes, size in
            UnsafeMutableRawPointer(mutating: bytes).deallocate()
            Unmanaged<Counts>.fromOpaque(info!).takeRetainedValue().withValue { $0.live -= size }
        }) else {
            pixels.deallocate()
            Unmanaged<Counts>.fromOpaque(info).release()
            throw CocoaError(.fileReadUnknown)
        }
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                     bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func peak(streaming: Bool) throws -> Int {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let counts = Counts((0, 0))
        if streaming {
            let writer = try AOMGIFWriter(url: url, loops: true)
            for index in 0..<frames {
                try autoreleasepool { try writer.add(picture(index, counts), hundredths: 10) }
            }
            try writer.finish()
        } else {
            let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil))
            CGImageDestinationSetProperties(output, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            let settings = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
            for index in 0..<frames {
                try autoreleasepool { CGImageDestinationAddImage(output, try picture(index, counts), settings) }
            }
            XCTAssertTrue(CGImageDestinationFinalize(output))
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), frames)
        return counts.value.peak
    }

    func testPeakLiveFrameBytes() throws {
        var old: [Int] = [], new: [Int] = []
        for streaming in [false, true, true, false, false, true] {
            let bytes = try autoreleasepool { try peak(streaming: streaming) }
            if streaming { new.append(bytes) } else { old.append(bytes) }
        }
        print("PROBE GIF 480x270 frames=60 n=3 beforeBytes=\(old.sorted()[1]) afterBytes=\(new.sorted()[1])")
        XCTAssertLessThanOrEqual(new.max() ?? 0, 2 * width * height * 4)
    }
}
