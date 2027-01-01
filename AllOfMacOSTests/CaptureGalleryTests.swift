import AppKit
import XCTest
@testable import AOMCore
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
        XCTAssertEqual(all.focus(AOMListSelection()), .placeholder(kept.id), "Where the keys begin is not a choice")
        XCTAssertEqual(all.focus(AOMListSelection(note.id)), .selected(note.id))
        var picking = AOMListSelection(note.id)
        picking.startPicking(with: note.id)
        XCTAssertEqual(all.focus(picking), .placeholder(note.id), "The keys go ahead of what is picked")
        let review = try XCTUnwrap(CaptureSelectionSnapshot([kept, note]))
        XCTAssertTrue(review.matches([kept, note]))
        XCTAssertFalse(review.matches([note, kept]))
        let pinned = search.library(in: history, query: "", scope: .kept)
        XCTAssertEqual(pinned.focus(AOMListSelection(note.id)), .placeholder(kept.id))
        XCTAssertEqual(search.scans, 1, "Switching density or scope must not search again")
        let none = search.library(in: history, query: "회의록", scope: .recordings)
        XCTAssertNil(none.focus(AOMListSelection(note.id)))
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
        let ids = try XCTUnwrap(page.ids(of: group, live: page)), order = page.entries.map(\.id)
        XCTAssertEqual(ids, [first.id, second.id])
        var selection = AOMListSelection([first.id, old.id], cursor: first.id)
        selection.toggleGroup(ids, in: order)
        XCTAssertEqual(selection, AOMListSelection([first.id, second.id, old.id], cursor: first.id))
        selection.toggleGroup(ids, in: order)
        XCTAssertEqual(selection, AOMListSelection(old.id))
        selection = AOMListSelection([first.id, second.id], cursor: second.id)
        selection.toggleGroup(ids, in: order)
        XCTAssertEqual(selection, AOMListSelection())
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
            XCTAssertNil(original.ids(of: group, live: live))
        }
        let later = search.library(in: [first, second], query: "", scope: .all, now: now.addingTimeInterval(172_800))
        XCTAssertNil(original.ids(of: group, live: later))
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

    func testQuickLookNeverTurnsAnInvisibleChoiceOrSeveralIntoTheFirstRow() throws {
        let first = try sample(), second = try sample()
        let page = [first, second]
        let none = AOMListSelection<UUID>(), chosen = AOMListSelection(second.id)
        let both = AOMListSelection([first.id, second.id], cursor: second.id)
        let header = try XCTUnwrap(CaptureLibraryPreview(in: page, selection: none))
        XCTAssertTrue(header.resolve(in: page, selection: none) === first)
        XCTAssertNil(header.resolve(in: [second, first], selection: none))
        XCTAssertNil(header.resolve(in: page, selection: AOMListSelection(first.id)))
        XCTAssertNil(CaptureLibraryPreview(in: [first], selection: chosen))
        XCTAssertNil(CaptureLibraryPreview(in: page, selection: both))
        let action = try XCTUnwrap(CaptureLibraryPreview(in: page, selection: chosen))
        XCTAssertTrue(action.resolve(in: [second, first], selection: chosen) === second)
        XCTAssertNil(action.resolve(in: page, selection: both))
        XCTAssertNil(action.resolve(in: page, selection: AOMListSelection(first.id)))
        XCTAssertNil(action.resolve(in: [first], selection: chosen))
    }

    func testStudioRejectsEditedOrReplacedPreviewAndNeverEditsAMissingRecordingThumbnail() throws {
        let image = try sample()
        let video = try sample(.videoRecording)
        XCTAssertTrue(image.studioMediaAvailable)
        XCTAssertFalse(video.studioMediaAvailable)
        let chosen = AOMListSelection(image.id)
        let preview = try XCTUnwrap(CaptureLibraryPreview(in: [image], selection: chosen))
        let replacement = CaptureHistoryEntry(id: image.id, image: image.image, kind: .area,
                                              capturedAt: image.capturedAt, windowTitle: nil, fileURL: nil)
        XCTAssertNil(preview.resolve(in: [replacement], selection: chosen))
        image.replaceImage(replacement.image, scale: 1)
        XCTAssertNil(preview.resolve(in: [image], selection: chosen))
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

        var selection = AOMListSelection([movie.id, a.id], cursor: movie.id)
        selection.reconcile(with: results.entries(in: .recordings).map(\.id))
        let all = search.results(in: history, query: "budget").entries(in: .all).map(\.id)
        XCTAssertEqual(all, [b.id, a.id])
        XCTAssertEqual(search.scans, 1, "Changing scope must not repeat the query")
        selection.reconcile(with: all)
        XCTAssertEqual(selection, AOMListSelection())
    }

    func testSearchGoesWordByWordInKoreanAndWithTheOtherLayout() throws {
        let search = CaptureGallerySearch()
        let note = try sample(.window, title: "Budget 2027 Q1"), area = try sample(), movie = try sample(.videoRecording)
        area.fileURL = URL(fileURLWithPath: "/tmp/영수증 May.png")
        func found(_ query: String) -> [UUID] { search.results(in: [note, area, movie], query: query).entries(in: .all).map(\.id) }
        XCTAssertEqual(found("q1 budget"), [note.id])
        XCTAssertEqual(found("영역 may"), [area.id])
        XCTAssertEqual(found("녹화"), [movie.id])
        XCTAssertEqual(found("캡처"), [note.id, area.id])
        XCTAssertEqual(found("shrghk"), [movie.id], "녹화 with English on")
        XCTAssertTrue(found("budget 녹화").isEmpty)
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
