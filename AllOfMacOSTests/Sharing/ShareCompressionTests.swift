import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class ShareCompressionTests: XCTestCase {
    func testExistingLinkRulesDecodeWithAllNewOptionsUnset() throws {
        let data = Data(#"""
        {"isEnabled":true,"removesTracking":true,"trackingParameters":["utm_*"],
        "fallbackBrowserBundleID":"com.apple.Safari","opensAppLinks":true,
        "rules":[{"id":"853809D1-F3D4-4822-8EB2-F1BE083A1E5F","match":"hostIs",
        "pattern":"github.com","browserBundleID":"com.google.Chrome","isEnabled":true}]}
        """#.utf8)
        let settings = try JSONDecoder().decode(PaletteLinkRouterSettings.self, from: data)
        let rule = try XCTUnwrap(settings.rules.first)
        XCTAssertNil(settings.shortLinkDomains)
        XCTAssertNil(rule.appBundleID)
        XCTAssertNil(rule.profileID)
        XCTAssertTrue(rule.matches(try XCTUnwrap(URL(string: "https://github.com/openai"))))
    }

    func testNativeAppTemplateKeepsOriginalURLInOneQueryValue() throws {
        let source = try XCTUnwrap(URL(string: "https://example.com/a?first=1&second=%E3%81%82#end"))
        let rule = PaletteLinkRule(appBundleID: "com.example.App", urlTemplate: "my-app://open?target={url}&view=full")
        let target = try XCTUnwrap(rule.appURL(for: source))
        XCTAssertEqual(URLComponents(url: target, resolvingAgainstBaseURL: false)?.queryItems,
                       [.init(name: "target", value: source.absoluteString), .init(name: "view", value: "full")])
        XCTAssertNil(PaletteLinkRule(appBundleID: "com.example.App", urlTemplate: "file:///tmp/example").appURL(for: source))
    }

    func testS3PresigningMatchesAWSExampleAndRejectsExcessLifetime() throws {
        // Public test credentials from AWS's Signature V4 example.
        let url = try XCTUnwrap(URL(string: "https://examplebucket.s3.amazonaws.com/test.txt"))
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2013-05-24T00:00:00Z"))
        func signed(_ seconds: Int) -> URL? {
            S3Signer.presign(url, accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
                             region: "us-east-1", date: date, seconds: seconds)
        }
        let link = try XCTUnwrap(signed(86400))
        let query = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.first { $0.name == "X-Amz-Expires" }?.value, "86400")
        XCTAssertEqual(query.first { $0.name == "X-Amz-Signature" }?.value,
                       "aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404")
        XCTAssertNil(signed(604_801))
    }

    func testPublicLinkEncodesEachOriginalPathComponent() {
        XCTAssertEqual(ShareUpload.publicURL(base: "https://example.org/shared/", relativePath: "문서/A & B.pdf")?.absoluteString,
                       "https://example.org/shared/%EB%AC%B8%EC%84%9C/A%20%26%20B.pdf")
        XCTAssertNil(ShareUpload.publicURL(base: "https://example.org/shared", relativePath: "../private"))
        XCTAssertNil(ShareUpload.publicURL(base: "https://user:pass@example.org/shared", relativePath: "A.pdf"))
    }

    func testImageCompressionWritesSmallerSiblingAndKeepsOriginalBytes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Screenshot.tiff")
        let width = 3000
        let height = 2600
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let original = try XCTUnwrap(context.makeImage())
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: original).representation(using: .tiff, properties: [:]))
        try data.write(to: source)
        let compressed = try await CompressionEngine.compressedCopy(of: source, format: .jpeg)
        let encoded = try Data(contentsOf: compressed)
        let image = try XCTUnwrap(CGImageSourceCreateWithData(encoded as CFData, nil))
        let result = try XCTUnwrap(CGImageSourceCreateImageAtIndex(image, 0, nil))
        XCTAssertEqual(result.width, 2560)
        XCTAssertEqual(try Data(contentsOf: source), data)
        XCTAssertLessThan(encoded.count, data.count * 4 / 10)
        XCTAssertEqual(compressed.deletingPathExtension().lastPathComponent, "Screenshot (compressed)")
        XCTAssertEqual(UTType(filenameExtension: compressed.pathExtension), .jpeg)
    }

    func testClipboardRewritesOnlyPlainImageItems() {
        XCTAssertTrue(ClipboardImageOptimizer.isPlainImage(["public.png"]))
        XCTAssertTrue(ClipboardImageOptimizer.isPlainImage(["public.png", "public.tiff"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage([]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.png", "public.html"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.tiff", "com.apple.iWork.TSPNativeData"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.png", "public.file-url"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.png", "org.nspasteboard.ConcealedType"]))
    }

    func testClipboardImageIsJPEGForOpaqueScreenshotsAndPNGWhenTransparent() async throws {
        func png(width: Int, height: Int, clearCorner: Bool) throws -> Data {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // A gradient with light noise, like a photo or a screenshot of
            // one: flat fills would already be tiny as PNG.
            let row = context.bytesPerRow
            let bytes = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: row * height)
            var seed: UInt32 = 0x9E3779B9
            for y in 0..<height {
                for x in 0..<width {
                    seed = seed &* 1_664_525 &+ 1_013_904_223
                    let noise = Int(seed >> 28), i = y * row + x * 4
                    bytes[i] = UInt8((x * 255 / width + noise) & 0xFF)
                    bytes[i + 1] = UInt8((y * 255 / height + noise) & 0xFF)
                    bytes[i + 2] = UInt8((128 + noise) & 0xFF)
                    bytes[i + 3] = 255
                }
            }
            if clearCorner { context.clear(CGRect(x: 0, y: 0, width: 20, height: 20)) }
            let image = try XCTUnwrap(context.makeImage())
            return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        }
        // An opaque RGBA screenshot, as macOS writes them.
        let opaque = try png(width: 1200, height: 800, clearCorner: false)
        let jpeg = try await CompressionEngine.clipboardImage(opaque)
        XCTAssertEqual(jpeg.type, .jpeg)
        XCTAssertLessThan(jpeg.data.count, opaque.count)
        // A transparent corner keeps PNG so the alpha survives.
        let clear = try png(width: 1200, height: 800, clearCorner: true)
        if let result = try? await CompressionEngine.clipboardImage(clear) {
            XCTAssertEqual(result.type, .png)
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithData(clear as CFData, nil))
        XCTAssertTrue(CompressionEngine.hasTransparency(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))))
    }

    func testCompressedOriginalsArePrunedAfterSevenDays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("old.png"), fresh = folder.appendingPathComponent("fresh.png")
        try Data([1]).write(to: old)
        try Data([2]).write(to: fresh)
        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-8 * 86_400)], ofItemAtPath: old.path)
        ClipboardImageOptimizer.pruneOriginals(now: now, in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
    }
}
