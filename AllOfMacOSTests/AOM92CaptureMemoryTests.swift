import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 01-1, 02-1): cards drew their picture from the whole PNG on
/// the main thread, and full bitmaps stayed all day.
@MainActor
final class AOM92CaptureMemoryTests: XCTestCase {
    private func picture(_ width: Int, _ height: Int, _ color: NSColor = .red) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    /// A history of captures already on disk, none of them in memory.
    private func history(count: Int, budget: Int, _ check: (CaptureHistory) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            CaptureHistory.drainPendingWritesForQuit()
            try? FileManager.default.removeItem(at: folder)
        }
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: picture(100, 100)).representation(using: .png, properties: [:]))
        var rows: [[String: Any]] = []
        for number in 0..<count {
            let id = UUID()
            try png.write(to: folder.appendingPathComponent("\(id.uuidString).png"))
            rows.append(["id": id.uuidString, "kind": "area", "capturedAt": 1_000 - number, "scale": 1, "width": 100, "height": 100, "isPinned": true])
        }
        try JSONSerialization.data(withJSONObject: rows).write(to: folder.appendingPathComponent("history-v1.json"))
        try await check(CaptureHistory(directory: folder, residentByteBudget: budget))
    }

    private static let bytes = 100 * 100 * 4

    func testAThumbnailIsMadeOnceAndFollowsAnEdit() async throws {
        let entry = CaptureHistoryEntry(image: try picture(2_000, 1_000), kind: .area, capturedAt: Date(), windowTitle: nil, fileURL: nil)
        XCTAssertNil(CaptureThumbnails.cached(entry.thumbnailKey))
        let first = await entry.loadThumbnail()
        XCTAssertEqual(first?.size, CGSize(width: 640, height: 320))
        let again = await entry.loadThumbnail()
        XCTAssertTrue(first === again)
        XCTAssertTrue(entry.thumbnail === first, "the card that needs it at once finds it too")
        entry.replaceImage(try picture(300, 600), scale: 1)
        let edited = await entry.loadThumbnail()
        XCTAssertEqual(edited?.size, CGSize(width: 300, height: 600))
    }

    func testAListNeedsNoFullBitmap() async throws {
        try await history(count: 3, budget: 10 * Self.bytes) { history in
            for entry in history.entries {
                let small = await entry.loadThumbnail()
                XCTAssertEqual(small?.size, CGSize(width: 100, height: 100))
            }
            XCTAssertEqual(history.residentPixelBytes, 0)
        }
    }

    func testTheBitmapUnusedLongestGoesFirst() async throws {
        try await history(count: 3, budget: 2 * Self.bytes) { history in
            let entries = history.entries
            _ = entries[2].image
            try await Task.sleep(for: .milliseconds(20))
            _ = entries[0].image
            try await Task.sleep(for: .milliseconds(20))
            _ = entries[2].image
            try await Task.sleep(for: .milliseconds(20))
            _ = entries[1].image
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(entries.map(\.residentByteCost), [0, Self.bytes, Self.bytes], "the first is the newest capture and the longest unused")
        }
    }

    func testTheBitmapJustAskedForStaysHoweverLarge() async throws {
        try await history(count: 2, budget: Self.bytes / 2) { history in
            _ = history.entries[0].image
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(history.residentPixelBytes, Self.bytes)
            history.releaseImages(unusedFor: 60)
            XCTAssertEqual(history.residentPixelBytes, Self.bytes, "looked at a moment ago")
            history.releaseImages(unusedFor: 0)
            XCTAssertEqual(history.residentPixelBytes, 0, "memory is short")
        }
    }
}
