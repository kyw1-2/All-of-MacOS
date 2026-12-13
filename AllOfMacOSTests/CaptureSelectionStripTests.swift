import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class CaptureSelectionStripTests: XCTestCase {
    private func sample(_ kind: CaptureKind = .area, id: UUID = UUID(),
                        title: String? = nil, file: URL? = nil) throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(id: id, image: try XCTUnwrap(context.makeImage()), kind: kind,
                                   capturedAt: Date(), windowTitle: title, fileURL: file)
    }

    func testUnsavedIsIndependentOfKeptAndNeverIncludesRecordingPosters() throws {
        let search = CaptureGallerySearch()
        let kept = try sample(.window, title: "회의록")
        kept.isPinned = true
        // 7.53.6: a saved capture's file has to exist to count as saved.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let report = folder.appendingPathComponent("report.png"), savedFile = folder.appendingPathComponent("saved.png")
        try Data([0]).write(to: report)
        try Data([0]).write(to: savedFile)
        let other = try sample(.window, title: "회의록 2", file: report)
        let poster = try sample(.videoRecording, title: "회의록 3")
        let entries = [kept, other, poster]
        let results = search.results(in: entries, query: "회의록")
        XCTAssertEqual(results.entries(in: .unsaved).map(\.id), [kept.id])
        XCTAssertEqual(results.entries(in: .kept).map(\.id), [kept.id])
        XCTAssertEqual(results.count(.all), 3)
        kept.fileURL = savedFile
        let saved = search.results(in: entries, query: "회의록")
        XCTAssertEqual(saved.count(.unsaved), 0)
        XCTAssertEqual(saved.count(.kept), 1)
        XCTAssertEqual(saved.showAllAction(from: .unsaved), "See all 3 matches")
        XCTAssertEqual(saved.query, "회의록")
    }

    func testSelectionCommandsFollowTheVisibleImageAndFileNotKeyboardFocus() throws {
        XCTAssertNil(CaptureSelectionSnapshot([]))
        let entry = try sample(.window, title: "Notes")
        let unsaved = try XCTUnwrap(CaptureSelectionSnapshot([entry]))
        XCTAssertTrue(try XCTUnwrap(unsaved.single).canSaveImage)
        XCTAssertFalse(unsaved.matches([]))
        XCTAssertFalse(unsaved.matches([try sample(.window, id: entry.id, title: "Notes")]))
        let url = URL(fileURLWithPath: "/fixture/Notes.png")
        entry.fileURL = url
        XCTAssertFalse(unsaved.matches([entry]))
        let saved = try XCTUnwrap(CaptureSelectionSnapshot([entry]))
        XCTAssertEqual(saved.single?.file, url)
        XCTAssertFalse(try XCTUnwrap(saved.single).canSaveImage)
        XCTAssertEqual(saved.detail, "Notes.png")
        entry.replaceImage(entry.image, scale: 1)
        XCTAssertFalse(saved.matches([entry]))
    }

    func testRecordingWithoutFileDoesNotOfferImageSaveOrCopy() throws {
        let poster = try sample(.videoRecording)
        let state = try XCTUnwrap(CaptureSelectionSnapshot([poster]))
        XCTAssertTrue(state.missingRecording)
        XCTAssertFalse(try XCTUnwrap(state.single).canSaveImage)
        XCTAssertTrue(try XCTUnwrap(CaptureSelectionSnapshot([try sample(), poster])).missingRecording)
        poster.fileURL = URL(fileURLWithPath: "/fixture/recording.mp4")
        XCTAssertFalse(state.matches([poster]))
        let movie = try XCTUnwrap(CaptureSelectionSnapshot([poster]))
        XCTAssertFalse(movie.missingRecording)
        XCTAssertFalse(try XCTUnwrap(movie.single).canSaveImage)
    }

    func testBatchRejectsChangedOrderSubsetOrRetentionWithoutHoldingTheImages() throws {
        var chosen = [try sample(), try sample()]
        weak var released = chosen.first
        chosen[0].isPinned = true
        let snapshot = try XCTUnwrap(CaptureSelectionSnapshot(chosen))
        XCTAssertFalse(snapshot.allKept)
        XCTAssertNil(snapshot.single)
        XCTAssertTrue(snapshot.matches(chosen))
        XCTAssertFalse(snapshot.matches([chosen[0]]))
        XCTAssertFalse(snapshot.matches(Array(chosen.reversed())))
        chosen[1].isPinned = true
        XCTAssertFalse(snapshot.matches(chosen))
        XCTAssertTrue(try XCTUnwrap(CaptureSelectionSnapshot(chosen)).allKept)
        chosen.removeAll()
        XCTAssertNil(released)
    }
}
