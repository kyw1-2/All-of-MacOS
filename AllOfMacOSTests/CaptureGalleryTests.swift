import AppKit
import XCTest
@testable import AllOfMacOS

/// No screen capture, shared history, or system pasteboard access.
@MainActor
final class CaptureGalleryTests: XCTestCase {
    private func sample(_ kind: CaptureKind = .area) throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(image: try XCTUnwrap(context.makeImage()), kind: kind,
                                   capturedAt: Date(), windowTitle: nil, fileURL: nil)
    }

    func testCommandClickAddsTogglesAndPromotesAVisibleAnchor() {
        let a = UUID(), b = UUID(), c = UUID()
        let order = [a, b, c]
        let added = CaptureGallerySelection.click(c, command: true, shift: false,
                                                  anchor: a, others: [], order: order)
        XCTAssertEqual(added, .init(anchor: c, others: [a]))
        let removed = CaptureGallerySelection.click(c, command: true, shift: false,
                                                    anchor: added.anchor, others: added.others, order: order)
        XCTAssertEqual(removed, .init(anchor: a, others: []))
        XCTAssertEqual(CaptureGallerySelection.click(a, command: true, shift: false,
                                                     anchor: a, others: [], order: order),
                       .init(anchor: nil, others: []))
    }

    func testShiftRangeIsInDisplayOrderInEitherDirectionAndPlainClickReplacesIt() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let order = [a, b, c, d]
        XCTAssertEqual(CaptureGallerySelection.click(a, command: false, shift: true,
                                                     anchor: c, others: [d], order: order),
                       .init(anchor: c, others: [a, b]))
        XCTAssertEqual(CaptureGallerySelection.click(d, command: false, shift: true,
                                                     anchor: b, others: [a], order: order),
                       .init(anchor: b, others: [c, d]))
        XCTAssertEqual(CaptureGallerySelection.click(b, command: false, shift: false,
                                                     anchor: c, others: [a, d], order: order),
                       .init(anchor: b, others: []))
    }

    func testFilteringHidesTheAnchorWithoutLeavingSelectedCardsInert() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        XCTAssertEqual(CaptureGallerySelection.reconcile(anchor: a, others: [b, c],
                                                         order: [d, c, b], stage: false),
                       .init(anchor: c, others: [b]))
        XCTAssertEqual(CaptureGallerySelection.reconcile(anchor: a, others: [b],
                                                         order: [c, d], stage: false),
                       .init(anchor: nil, others: []))
        XCTAssertEqual(CaptureGallerySelection.reconcile(anchor: a, others: [],
                                                         order: [c, d], stage: true),
                       .init(anchor: c, others: []))
    }

    func testRemovingOneCardNeverExpandsTheSelection() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let order = [a, b, c, d]
        XCTAssertEqual(CaptureGallerySelection.removing(a, anchor: a, others: [c, d], order: order),
                       .init(anchor: c, others: [d]))
        XCTAssertEqual(CaptureGallerySelection.removing(c, anchor: a, others: [c, d], order: order),
                       .init(anchor: a, others: [d]))
        XCTAssertEqual(CaptureGallerySelection.removing(b, anchor: b, others: [], order: order),
                       .init(anchor: c, others: []))
        XCTAssertEqual(CaptureGallerySelection.removing(d, anchor: d, others: [], order: order),
                       .init(anchor: c, others: []))
        XCTAssertEqual(CaptureGallerySelection.removing(a, anchor: a, others: [], order: [a]),
                       .init(anchor: nil, others: []))
    }

    func testBatchRemovalRequiresTheSameReviewedCapturesAndDisclosesKeptItems() throws {
        let a = try sample(), b = try sample(), c = try sample()
        a.isPinned = true
        let review = CaptureRemovalReview(selection: [a, c])
        XCTAssertTrue(review.message.contains("Kept captures"))
        XCTAssertTrue(review.message.contains("no saved file"))
        XCTAssertEqual(review.selectionIDs, [a.id, c.id])
        XCTAssertTrue(review.stillMatches([a, b, c]))
        XCTAssertTrue(review.stillMatches([b, a, c]))
        XCTAssertFalse(review.stillMatches([a, b]))
        XCTAssertFalse(CaptureRemovalReview(selection: []).stillMatches([]))
        XCTAssertFalse(CaptureRemovalReview(selection: [a, a]).stillMatches([a, b]))
        c.isPinned = true
        XCTAssertFalse(review.stillMatches([a, b, c]))
        c.isPinned = false
        c.replaceImage(b.image, scale: 1)
        XCTAssertFalse(review.stillMatches([a, b, c]))
    }

    func testBatchCopyDoesNotWriteARecordingPosterOrClaimPartialSuccess() async throws {
        let image = try sample(), movie = try sample(.videoRecording)
        do {
            _ = try await CaptureGalleryClipboard([image, movie]).prepare()
            XCTFail("Missing recording must abort the entire batch")
        } catch CaptureError.captureFailed(let message) {
            XCTAssertTrue(message.contains("recording is missing"))
        }
    }

    func testHistoryOnlyCopiesAreBoundedAndRejectASupersededEdit() async throws {
        let a = try sample(), b = try sample()
        let request = CaptureGalleryClipboard([a, b])
        let items = try await request.prepare()
        XCTAssertEqual(items.count, 2)
        XCTAssertNotNil((items.first as? NSPasteboardItem)?.data(forType: .png))
        XCTAssertTrue(request.matches([a, b]))
        XCTAssertFalse(request.matches([b, a]))
        b.replaceImage(a.image, scale: 1)
        XCTAssertFalse(request.matches([a, b]))
        do {
            _ = try await request.prepare(imageBudget: 1)
            XCTFail("An oversized batch must not fall back to unbounded raw bitmaps")
        } catch CaptureError.captureFailed(let message) {
            XCTAssertTrue(message.contains("fewer"))
        }
    }
}
