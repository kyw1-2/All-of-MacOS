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

    func testClipboardRewritesOnlyPlainImageItems() {
        XCTAssertTrue(ClipboardImageOptimizer.isPlainImage(["public.png"]))
        XCTAssertTrue(ClipboardImageOptimizer.isPlainImage(["public.png", "public.tiff"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage([]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.png", "public.html"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.tiff", "com.apple.iWork.TSPNativeData"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.png", "public.file-url"]))
        XCTAssertFalse(ClipboardImageOptimizer.isPlainImage(["public.png", "org.nspasteboard.ConcealedType"]))
    }

    func testOriginalsPruningSkipsLinkedRootsAndDirectories() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let directory = root.appendingPathComponent("Originals")
        let other = root.appendingPathComponent("Other")
        let document = other.appendingPathComponent("old.png")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data([9]).write(to: document)
        try fm.createSymbolicLink(at: directory, withDestinationURL: other)
        let later = Date().addingTimeInterval(8 * 86_400)
        ClipboardImageOptimizer.pruneOriginals(now: later, in: directory)
        XCTAssertEqual(try Data(contentsOf: document), Data([9]))
        ClipboardImageOptimizer.pruneOriginals(now: later, in: root)
        XCTAssertEqual(try Data(contentsOf: document), Data([9]))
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
        let next = try XCTUnwrap(ClipboardImageOptimizer.pruneOriginals(now: now, in: folder), "the fresh one has its own day")
        XCTAssertEqual(next.timeIntervalSince(now), ClipboardImageOptimizer.originalsLifetime, accuracy: 60)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        XCTAssertNil(ClipboardImageOptimizer.pruneOriginals(now: next, in: folder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path))
    }
}
