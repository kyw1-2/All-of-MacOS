import AppKit
import XCTest
@testable import AllOfMacOS

/// No screen capture, shared history, or system pasteboard access.
@MainActor
final class CaptureGalleryTests: XCTestCase {
    private func sample(_ kind: CaptureKind = .area, title: String? = nil, capturedAt: Date = Date()) throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(image: try XCTUnwrap(context.makeImage()), kind: kind,
                                   capturedAt: capturedAt, windowTitle: title, fileURL: nil)
    }

    func testOneLibraryFrameKeepsCountsFocusAndActionTargetsInDisplayOrder() throws {
        let search = CaptureGallerySearch()
        let note = try sample(.window, title: "회의록")
        let kept = try sample(.area)
        kept.isPinned = true
        let movie = try sample(.videoRecording)
        let history = [kept, movie, note]
        let all = search.library(in: history, query: "", scope: .all)
        XCTAssertEqual(all.results.count(.all), 3)
        XCTAssertEqual(all.results.count(.unsaved), 2)
        XCTAssertEqual(all.results.count(.kept), 1)
        XCTAssertEqual(all.entries.map(\.id), history.map(\.id))
        XCTAssertEqual(all.focus(nil), .placeholder(kept.id))
        XCTAssertEqual(all.focus(note.id), .selected(note.id))
        XCTAssertNil(all.selection([]), "A keyboard placeholder is not an action target")
        let chosen: Set<UUID> = [note.id, kept.id]
        let review = try XCTUnwrap(all.selection(chosen))
        XCTAssertTrue(review.matches([kept, note]))
        XCTAssertFalse(review.matches([note, kept]))
        let pinned = search.library(in: history, query: "", scope: .kept)
        XCTAssertEqual(pinned.focus(note.id), .placeholder(kept.id))
        XCTAssertNil(pinned.selection([note.id]))
        XCTAssertTrue(try XCTUnwrap(pinned.selection(chosen)).matches([kept]))
        XCTAssertEqual(search.scans, 1, "Switching density or scope must not search again")
        let none = search.library(in: history, query: "회의록", scope: .recordings)
        XCTAssertNil(none.focus(note.id))
        XCTAssertNil(none.selection(chosen))
        XCTAssertTrue(none.timeline.groups.isEmpty)
        XCTAssertEqual(none.results.showAllAction(from: .recordings), "See 1 match")
        kept.isPinned = false
        XCTAssertFalse(review.matches([kept, note]), "An open command must recheck the live history")
        XCTAssertTrue(search.library(in: history, query: "", scope: .kept).entries.isEmpty)
    }

    func testSelectPeriodOnlyChangesVisibleCapturesAndPreservesOtherDays() throws {
        let search = CaptureGallerySearch()
        let now = Date()
        let first = try sample(capturedAt: now), second = try sample(capturedAt: now)
        let hidden = try sample(.videoRecording, capturedAt: now)
        let old = try sample(capturedAt: now.addingTimeInterval(-3 * 86_400))
        let page = search.library(in: [first, hidden, second, old], query: "", scope: .screenshots, now: now)
        let group = try XCTUnwrap(page.timeline.groups.first)
        XCTAssertEqual(group.range, 0..<2)
        let selected = page.toggleGroup(group, live: page, anchor: first.id, chosen: [first.id, old.id])
        XCTAssertEqual(selected, .init(anchor: first.id, others: [second.id, old.id]))
        let deselect = page.toggleGroup(group, live: page, anchor: first.id, chosen: [first.id, second.id, old.id])
        XCTAssertEqual(deselect, .init(anchor: old.id, others: []))
        let cleared = page.toggleGroup(group, live: page, anchor: second.id, chosen: [first.id, second.id])
        XCTAssertEqual(cleared, .init(anchor: nil, others: []))
        XCTAssertEqual(search.scans, 1)
    }

    func testPeriodCommandsRejectReplacementReorderAndMidnightRegrouping() throws {
        let search = CaptureGallerySearch()
        let now = Date()
        let first = try sample(capturedAt: now), second = try sample(capturedAt: now)
        let replacement = CaptureHistoryEntry(id: second.id, image: second.image, kind: .area,
                                              capturedAt: now, windowTitle: nil, fileURL: nil)
        let original = search.library(in: [first, second], query: "", scope: .all, now: now)
        let group = try XCTUnwrap(original.timeline.groups.first)
        for history in [[first, replacement], [second, first], [first], []] {
            let live = search.library(in: history, query: "", scope: .all, now: now)
            XCTAssertNil(original.toggleGroup(group, live: live, anchor: first.id, chosen: [first.id]))
        }
        let later = search.library(in: [first, second], query: "", scope: .all, now: now.addingTimeInterval(172_800))
        XCTAssertNil(original.toggleGroup(group, live: later, anchor: nil, chosen: []))
    }

    func testUnchangedCaptureOrderRebasesAcrossMidnightAndZoneWithoutReindexing() throws {
        let search = CaptureGallerySearch()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let day = Date(timeIntervalSince1970: 86_400 * 20_000)
        let entry = try sample(capturedAt: day.addingTimeInterval(23 * 3600))
        let midnight = day.addingTimeInterval(86_400)
        let first = search.library(in: [entry], query: "", scope: .all, now: entry.capturedAt, calendar: cal)
        let next = search.library(in: [entry], query: "", scope: .all, now: midnight, calendar: cal)
        XCTAssertEqual(first.timeline.groups.first?.period, .today)
        XCTAssertEqual(next.timeline.groups.first?.period, .yesterday)
        cal.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let east = search.library(in: [entry], query: "", scope: .all, now: midnight, calendar: cal)
        XCTAssertEqual(east.timeline.groups.first?.period, .today)
        XCTAssertTrue(east.entries.first === entry)
        XCTAssertEqual(search.scans, 1)
    }

    func testHeaderAndSpaceNeverTurnAnInvisibleAnchorOrMultiSelectionIntoTheFirstRow() throws {
        let first = try sample(), second = try sample()
        let page = [first, second]
        XCTAssertNil(CaptureLibraryPreview(in: page, anchor: nil, others: [], allowFirst: false))
        let header = try XCTUnwrap(CaptureLibraryPreview(in: page, anchor: nil, others: [], allowFirst: true))
        XCTAssertTrue(header.resolve(in: page, anchor: nil, others: []) === first)
        XCTAssertNil(header.resolve(in: [second, first], anchor: nil, others: []))
        XCTAssertNil(header.resolve(in: page, anchor: first.id, others: []))
        for allowFirst in [false, true] {
            XCTAssertNil(CaptureLibraryPreview(in: [first], anchor: second.id, others: [], allowFirst: allowFirst))
            XCTAssertNil(CaptureLibraryPreview(in: page, anchor: first.id, others: [second.id], allowFirst: allowFirst))
            let action = try XCTUnwrap(CaptureLibraryPreview(in: page, anchor: second.id,
                                                            others: [], allowFirst: allowFirst))
            XCTAssertTrue(action.resolve(in: [second, first], anchor: second.id, others: []) === second)
            XCTAssertNil(action.resolve(in: page, anchor: second.id, others: [first.id]))
            XCTAssertNil(action.resolve(in: page, anchor: first.id, others: []))
            XCTAssertNil(action.resolve(in: [first], anchor: second.id, others: []))
        }
    }

    func testStudioRejectsEditedOrReplacedPreviewAndNeverEditsAMissingRecordingThumbnail() throws {
        let image = try sample()
        let video = try sample(.videoRecording)
        XCTAssertTrue(image.studioMediaAvailable)
        XCTAssertFalse(video.studioMediaAvailable)
        let preview = try XCTUnwrap(CaptureLibraryPreview(in: [image], anchor: image.id, others: [], allowFirst: false))
        let replacement = CaptureHistoryEntry(id: image.id, image: image.image, kind: .area,
                                              capturedAt: image.capturedAt, windowTitle: nil, fileURL: nil)
        XCTAssertNil(preview.resolve(in: [replacement], anchor: image.id, others: []))
        image.replaceImage(replacement.image, scale: 1)
        XCTAssertNil(preview.resolve(in: [image], anchor: image.id, others: []))
    }

    func testLibraryCacheReleasesTheFrameAndItsMediaAfterUse() throws {
        let search = CaptureGallerySearch()
        weak var removed: CaptureHistoryEntry?
        do {
            let row = try sample()
            removed = row
            let page = search.library(in: [row], query: "", scope: .all)
            XCTAssertEqual(page.entries.first?.id, row.id)
        }
        withExtendedLifetime(search) { XCTAssertNil(removed) }
    }

    func testSearchScopesCountActualMatchesAndRecoverWithoutReselecting() throws {
        let search = CaptureGallerySearch()
        let a = try sample(.window, title: "Budget"), b = try sample(), movie = try sample(.videoRecording)
        a.isPinned = true
        b.fileURL = URL(fileURLWithPath: "/tmp/Budget.png")
        movie.isPinned = true
        let history = [b, movie, a]
        let results = search.results(in: history, query: "  budget\n")
        XCTAssertEqual(results.count(.all), 2)
        XCTAssertEqual(results.count(.screenshots), 2)
        XCTAssertEqual(results.count(.recordings), 0)
        XCTAssertEqual(results.count(.kept), 1, "Kept is independent of saving a file")
        XCTAssertEqual(results.entries(in: .kept).map(\.id), [a.id])
        XCTAssertNil(results.showAllAction(from: .kept))
        XCTAssertEqual(results.showAllAction(from: .recordings), "See all 2 matches")

        let empty = CaptureGallerySelection.reconcile(anchor: movie.id, others: [a.id],
                                                       order: results.entries(in: .recordings).map(\.id), stage: false)
        let all = search.results(in: history, query: "budget").entries(in: .all).map(\.id)
        XCTAssertEqual(all, [b.id, a.id])
        XCTAssertEqual(search.scans, 1, "Changing scope must not repeat the query")
        XCTAssertEqual(CaptureGallerySelection.reconcile(anchor: empty.anchor, others: empty.others,
                                                         order: all, stage: false),
                       .init(anchor: nil, others: []))
    }

    func testSearchSeparatesAnEmptyScopeFromNoMatchAndNoQuery() throws {
        let search = CaptureGallerySearch()
        let movie = try sample(.videoRecording, title: "Demo")
        let result = search.results(in: [movie], query: "screen recording")
        XCTAssertEqual(result.showAllAction(from: .kept), "See 1 match")
        XCTAssertNil(result.showAllAction(from: .all))
        XCTAssertEqual(result.entries(in: .recordings).map(\.id), [movie.id])
        let missing = search.results(in: [movie], query: "absent")
        XCTAssertFalse(missing.query.isEmpty)
        XCTAssertEqual(missing.count(.all), 0)
        XCTAssertNil(missing.showAllAction(from: .kept))
        let blank = search.results(in: [movie], query: " \t\n")
        XCTAssertTrue(blank.query.isEmpty)
        XCTAssertNil(blank.showAllAction(from: .screenshots))
        XCTAssertEqual(blank.count(.all), 1)
        XCTAssertEqual(search.results(in: [], query: "Demo").count(.all), 0)
    }

    func testSearchTracksInPlaceSaveEditKeepAndHistoryOrder() throws {
        let search = CaptureGallerySearch()
        let a = try sample(), b = try sample(.window, title: "문서")
        func matches() -> CaptureGallerySearch.Results { search.results(in: [a, b], query: "문서") }
        XCTAssertEqual(matches().count(.all), 1)
        a.fileURL = URL(fileURLWithPath: "/tmp/문서.png")
        XCTAssertEqual(matches().entries(in: .all).map(\.id), [a.id, b.id])
        a.isPinned = true
        XCTAssertEqual(matches().entries(in: .kept).map(\.id), [a.id])
        XCTAssertEqual(search.results(in: [b, a], query: "문서").entries(in: .all).map(\.id), [b.id, a.id])
        a.fileURL = nil
        XCTAssertEqual(matches().count(.kept), 0)
        XCTAssertEqual(matches().entries(in: .all).map(\.id), [b.id])
    }

    func testSearchIndexDoesNotRetainRemovedCaptures() throws {
        let search = CaptureGallerySearch()
        var history = [try sample()]
        weak var removed = history.first
        XCTAssertEqual(search.results(in: history, query: "Area").count(.all), 1)
        history.removeAll()
        XCTAssertNil(removed)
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
