import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// No shared store, actual files, clipboard or captures are needed.
@MainActor
final class CaptureRemovalReviewTests: XCTestCase {
    private func sample() throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(image: try XCTUnwrap(context.makeImage()), kind: .area,
                                   capturedAt: Date(timeIntervalSince1970: 1_796_000_000), windowTitle: nil, fileURL: nil)
    }

    func testFilmstripNameIncludesSecondsForSameMinuteCaptures() throws {
        let first = try sample()
        let later = CaptureHistoryEntry(image: first.image, kind: .area, capturedAt: first.capturedAt.addingTimeInterval(1),
                                        windowTitle: nil, fileURL: nil)
        XCTAssertNotEqual(first.filmstripName, later.filmstripName)
        XCTAssertTrue(first.filmstripName.contains(first.capturedAt.formatted(date: .abbreviated, time: .standard)))
    }

    func testSingleReviewFollowsTheExactCaptureRatherThanItsPosition() throws {
        let original = try sample(), other = try sample()
        let review = CaptureRemovalReview(single: original)
        XCTAssertEqual(review.singleID, original.id)
        XCTAssertEqual(review.action, "Remove from History")
        XCTAssertTrue(review.title.contains("unsaved"))
        XCTAssertTrue(review.message.contains("can’t be undone"))
        XCTAssertTrue(review.stillMatches([other, original]))
        XCTAssertFalse(review.stillMatches([other]))
        original.replaceImage(other.image, scale: 1)
        XCTAssertFalse(review.stillMatches([original]), "The dialog never authorized removing a newer edit.")
    }

    func testAFinishedSaveRequiresAFreshReview() throws {
        let entry = try sample()
        let pending = CaptureRemovalReview(single: entry)
        // 7.53.6: "saved" means the file is there, so the fixture writes one.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Reference.png")
        try Data([0]).write(to: file)
        entry.fileURL = file
        XCTAssertFalse(pending.stillMatches([entry]))
        let saved = CaptureRemovalReview(single: entry)
        XCTAssertTrue(saved.message.contains("Reference.png"))
        XCTAssertTrue(saved.message.contains("won’t be deleted"))
        XCTAssertTrue(saved.stillMatches([entry]))
        // Deleted in Finder while the question was open: what is lost changed.
        try FileManager.default.removeItem(at: file)
        XCTAssertFalse(saved.stillMatches([entry]))
        let last = CaptureRemovalReview(single: entry)
        XCTAssertTrue(last.title.contains("last copy"), last.title)
    }

    func testClearAllNeverIncludesAnUnseenCaptureOrChangedPin() throws {
        let first = try sample(), second = try sample()
        first.isPinned = true
        let review = CaptureRemovalReview(all: [first, second])
        XCTAssertNil(review.singleID)
        XCTAssertEqual(review.action, "Clear All")
        XCTAssertTrue(review.message.contains("2 captures have no saved file"))
        XCTAssertTrue(review.message.contains("Kept captures"))
        XCTAssertTrue(review.stillMatches([first, second]))
        let newest = try sample()
        XCTAssertFalse(review.stillMatches([newest, first, second]))
        XCTAssertFalse(review.stillMatches([newest, second]))
        second.isPinned = true
        XCTAssertFalse(review.stillMatches([first, second]))
        XCTAssertFalse(CaptureRemovalReview(all: []).stillMatches([]))
    }
}
