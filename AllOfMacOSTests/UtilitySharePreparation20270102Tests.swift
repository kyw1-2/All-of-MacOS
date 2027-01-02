import AOMCore
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import AllOfMacOS
import XCTest

final class UtilitySharePreparation20270102Tests: XCTestCase {
    private func picture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8,
                                            bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.25, green: 0.5, blue: 1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
        return try XCTUnwrap(context.makeImage())
    }

    private func fixtureFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    func testCopyChecksKnownMetadataAndNeverOverwritesExistingName() throws {
        let root = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try picture(), data = try ShareMetadataReview.png(image)
        let existing = root.appendingPathComponent("sample-sharing.png")
        try Data([77]).write(to: existing)
        let destination = try XCTUnwrap(ShareMetadataReview.Stamp.at(root))
        let output = try ShareMetadataReview.publish(data, image: image, name: "sample.png", folder: root, destination: destination)
        XCTAssertEqual(output.url.lastPathComponent, "sample-sharing-2.png")
        XCTAssertEqual(try Data(contentsOf: existing), Data([77]))
        XCTAssertEqual(output.facts.width, 4)
        XCTAssertEqual(output.facts.height, 3)
        XCTAssertTrue(output.facts.knownTags.isEmpty)
    }

    func testOrientedJPEGIsNewPNGAndSourceMetadataIsNotCopied() throws {
        let root = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("sample.jpg")
        let image = try picture()
        let data = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let props: [CFString: Any] = [kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.0, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Fixture"]]
        CGImageDestinationAddImage(writer, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let original = data as Data
        try original.write(to: source)
        let item = SubmissionCheck.Item(id: UUID(), url: source)
        let reviewed = ShareMetadataReview.inspect(item, mounts: .init())
        XCTAssertTrue(reviewed.eligible, reviewed.problem ?? "")
        let output = try ShareMetadataReview.prepare(reviewed, folder: root, destination: XCTUnwrap(ShareMetadataReview.Stamp.at(root)))
        XCTAssertEqual(output.facts.width, 3)
        XCTAssertEqual(output.facts.height, 4)
        XCTAssertTrue(output.facts.knownTags.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testChangedSourceAndDestinationAreNotUsed() throws {
        let root = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input.png")
        try ShareMetadataReview.png(picture()).write(to: input)
        let item = SubmissionCheck.Item(id: UUID(), url: input)
        let reviewed = ShareMetadataReview.inspect(item, mounts: .init())
        XCTAssertTrue(reviewed.eligible)
        try Data([1, 2]).write(to: input)
        let destination = try XCTUnwrap(ShareMetadataReview.Stamp.at(root))
        XCTAssertThrowsError(try ShareMetadataReview.prepare(reviewed, folder: root, destination: destination))
        let another = root.appendingPathComponent("different", isDirectory: true)
        try FileManager.default.createDirectory(at: another, withIntermediateDirectories: false)
        let image = try picture(), png = try ShareMetadataReview.png(image)
        XCTAssertThrowsError(try ShareMetadataReview.publish(png, image: image, name: "input", folder: another, destination: destination))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: another.path), [])
        XCTAssertEqual(try Data(contentsOf: input), Data([1, 2]))
    }

    func testInvalidatedAnnotationApprovalDoesNotPublish() throws {
        let root = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let image = try picture(), data = try ShareMetadataReview.png(image)
        let folder = try XCTUnwrap(ShareMetadataReview.Stamp.at(root))
        let approval = AOMCancelFlag()
        approval.set()
        XCTAssertThrowsError(try ShareMetadataReview.publish(data, image: image, name: "annotation", folder: root,
                                                              destination: folder, stillCurrent: { !approval.isSet }))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testUnsupportedAndSymlinkAreNotEligible() throws {
        let root = try fixtureFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input.png")
        try ShareMetadataReview.png(picture()).write(to: input)
        let link = root.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: input)
        XCTAssertFalse(ShareMetadataReview.inspect(.init(id: UUID(), url: link), mounts: .init()).eligible)
        let pdf = root.appendingPathComponent("fixture.pdf")
        try Data("not a PDF".utf8).write(to: pdf)
        XCTAssertFalse(ShareMetadataReview.inspect(.init(id: UUID(), url: pdf), mounts: .init()).eligible)
    }
}
