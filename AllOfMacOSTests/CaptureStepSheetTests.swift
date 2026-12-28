import AOMCore
import CoreGraphics
import Foundation
import ImageIO
import XCTest

final class CaptureStepSheetTests: XCTestCase {
    private typealias Sheet = CaptureStepSheet

    func testCommonWidthPreservesAspectAndNeverEnlarges() throws {
        let style = Sheet.Style(maxWidth: 150, margin: 10, gap: 6, diameter: 24)
        let plan = try Sheet.layout(sizes: [CGSize(width: 300, height: 150), CGSize(width: 20, height: 8),
                                            CGSize(width: 200, height: 600)], style: style)
        XCTAssertEqual(plan.size, CGSize(width: 150, height: 406))
        XCTAssertEqual(plan.frames, [CGRect(x: 40, y: 10, width: 100, height: 50),
                                     CGRect(x: 40, y: 66, width: 20, height: 8),
                                     CGRect(x: 40, y: 96, width: 100, height: 300)])
        XCTAssertFalse(plan.wasReduced)
        XCTAssertEqual(plan.badges.count, 3)
        for (frame, badge) in zip(plan.frames, plan.badges) {
            XCTAssertEqual(badge, CGRect(x: 10, y: frame.minY, width: 24, height: 24))
            XCTAssertFalse(frame.intersects(badge))
        }
    }

    func testBudgetIncludesGapsBadgesAndRoundingEvenForLongStrips() throws {
        for limit in [1, 997, 100_001, Int.max] {
            let plan = try Sheet.layout(sizes: Array(repeating: CGSize(width: 500, height: 20_003), count: 30), pixelLimit: limit)
            XCTAssertTrue(plan.wasReduced)
            XCTAssertEqual(plan.size.width, ceil(plan.size.width))
            XCTAssertEqual(plan.size.height, ceil(plan.size.height))
            XCTAssertLessThanOrEqual(Int(plan.size.width * plan.size.height), min(limit, Sheet.maximumPixels))
            let frame = try XCTUnwrap(plan.frames.last)
            XCTAssertGreaterThan(frame.width, 0)
            XCTAssertEqual(frame.height / frame.width, 20_003.0 / 500, accuracy: 1e-7)
            XCTAssertLessThanOrEqual(frame.maxY, plan.size.height)
            XCTAssertEqual(plan.badges[0].width / frame.width, 44.0 / 500, accuracy: 1e-7)
        }
    }

    func testRejectsEmptyAndImpossibleGeometry() {
        let good = CGSize(width: 8, height: 8)
        XCTAssertThrowsError(try Sheet.layout(sizes: []))
        XCTAssertThrowsError(try Sheet.layout(sizes: [good, .zero]))
        XCTAssertThrowsError(try Sheet.layout(sizes: [CGSize(width: CGFloat.infinity, height: 8)]))
        XCTAssertThrowsError(try Sheet.layout(sizes: [good], style: .init(gap: .nan)))
        XCTAssertThrowsError(try Sheet.layout(sizes: [good], style: .init(maxWidth: 1)))
        XCTAssertThrowsError(try Sheet.layout(sizes: [good], pixelLimit: 0))
    }

    private func picture(split: Bool = false, p3: Bool = false) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: p3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB))
        let context = try XCTUnwrap(AOMBitmap.context(width: 120, height: 60, space: space))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        if split { context.fill(CGRect(x: 60, y: 0, width: 60, height: 60)) }
        return try XCTUnwrap(context.makeImage())
    }

    /// Read a pixel in the same top-down coordinates used by Layout.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let sample = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try XCTUnwrap(AOMBitmap.context(width: 1, height: 1))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return withExtendedLifetime(context) { [bytes[0], bytes[1], bytes[2]] }
    }

    func testCompositeUsesFirstProfileAndDrawsBadgeAndBackgroundInBothStyles() async throws {
        let first = try picture(p3: true), second = try picture(split: true)
        for dark in [false, true] {
            let output = try await Sheet.render([.image(first), .image(second)], style: dark ? .dark : .light)
            XCTAssertEqual(output.skipped, 0)
            XCTAssertFalse(output.wasReduced)
            let image = output.image
            XCTAssertEqual(image.colorSpace?.name, CGColorSpace.displayP3)
            XCTAssertEqual(image.width, 236)
            XCTAssertEqual(image.height, 192)
            XCTAssertGreaterThan(try pixel(image, 180, 50)[0], 190)
            XCTAssertGreaterThan(try pixel(image, 180, 135)[2], 190)
            XCTAssertEqual(try pixel(image, 2, 2)[0] < 128, dark)
            XCTAssertEqual(try pixel(image, 31, 46)[0] > 128, dark)
            let center = try (40...52).map { try pixel(image, $0, 46)[0] }
            XCTAssertTrue(center.contains { dark ? $0 < 100 : $0 > 155 }, "The number is drawn in contrasting ink")
        }
    }

    func testFileRotationAndSkippedRows() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("rotated.jpg"), bad = folder.appendingPathComponent("bad.png")
        let movie = folder.appendingPathComponent("sample.mov"), missing = folder.appendingPathComponent("missing.jpg")
        try Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a]).write(to: bad)
        try Data([0, 0, 0, 12] + Array("ftypqt  ".utf8)).write(to: movie)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(photo as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try picture(split: true), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let output = try await Sheet.render([.file(missing), .file(bad), .file(photo), .file(movie)])
        XCTAssertEqual(output.skipped, 3)
        XCTAssertEqual(output.image.width, 176)
        XCTAssertEqual(output.image.height, 168)
        XCTAssertGreaterThan(try pixel(output.image, 120, 50)[0], 190)
        XCTAssertGreaterThan(try pixel(output.image, 120, 115)[2], 190)
        let reduced = try await Sheet.render([.file(photo)], pixelLimit: 5_000)
        XCTAssertTrue(reduced.wasReduced)
        XCTAssertLessThanOrEqual(reduced.image.width * reduced.image.height, 5_000)
        do {
            _ = try await Sheet.render([.file(missing), .file(bad)])
            XCTFail("An entirely empty sheet must not be returned")
        } catch { XCTAssertTrue(error is LocalizedError) }
    }

    func testCancellationBeforeDecoding() async throws {
        let image = try picture()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await Sheet.render([.image(image)])
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled render succeeded")
        } catch is CancellationError { }
    }
}
