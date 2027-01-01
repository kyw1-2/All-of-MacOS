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

    /// Plain fixture bytes are only for file metadata, never decoded as media.
    private func fixtureFile(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data([1, 2, 3]).write(to: url)
        return url
    }

    private func replace(_ url: URL) throws {
        // Retain the old file until teardown, ruling out inode reuse.
        try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("old"))
        try Data([9, 8, 7]).write(to: url)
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
        let url = try fixtureFile("Notes.png")
        entry.fileURL = url
        XCTAssertFalse(unsaved.matches([entry]))
        let saved = try XCTUnwrap(CaptureSelectionSnapshot([entry]))
        XCTAssertEqual(saved.single?.file, url)
        XCTAssertFalse(try XCTUnwrap(saved.single).canSaveImage)
        XCTAssertEqual(saved.details.first, "Notes.png")
        XCTAssertEqual(unsaved.details.prefix(2), ["Not saved", "2 × 2"])
        entry.replaceImage(entry.image, scale: 1)
        XCTAssertFalse(saved.matches([entry]))
    }

    func testRecordingWithoutFileDoesNotOfferImageSaveOrCopy() throws {
        let poster = try sample(.videoRecording)
        let state = try XCTUnwrap(CaptureSelectionSnapshot([poster]))
        XCTAssertTrue(state.missingRecording)
        XCTAssertFalse(try XCTUnwrap(state.single).canSaveImage)
        XCTAssertTrue(try XCTUnwrap(CaptureSelectionSnapshot([try sample(), poster])).missingRecording)
        poster.fileURL = try fixtureFile("recording.mp4")
        XCTAssertFalse(state.matches([poster]))
        let movie = try XCTUnwrap(CaptureSelectionSnapshot([poster]))
        XCTAssertFalse(movie.missingRecording)
        XCTAssertFalse(try XCTUnwrap(movie.single).canSaveImage)
    }

    func testReplacementInvalidatesFinderAndUnsavedScopeWithoutWaitingForActivation() throws {
        let file = try fixtureFile("Notes.png")
        let entry = try sample(file: file)
        let search = CaptureGallerySearch()
        let saved = try XCTUnwrap(CaptureSelectionSnapshot([entry]))
        let key = CaptureReadingKey(entry)
        XCTAssertEqual(key.verifiedSize, 3)
        XCTAssertEqual(search.results(in: [entry], query: "").count(.unsaved), 0)
        try replace(file)
        XCTAssertEqual(entry.savedCaptureURL, file, "render can use the cached generation")
        XCTAssertNil(entry.currentCaptureURL, "an action must recheck even within that generation")
        XCTAssertNil(key.verifiedSize)
        XCTAssertFalse(saved.matches([entry]))
        XCTAssertEqual(search.results(in: [entry], query: "").count(.unsaved), 1)
        let changed = try XCTUnwrap(CaptureSelectionSnapshot([entry]))
        XCTAssertNil(changed.single?.file)
        XCTAssertTrue(try XCTUnwrap(changed.single).canSaveImage)
        XCTAssertEqual(search.scans, 2)
        XCTAssertNil(entry.currentCaptureURL)
        XCTAssertEqual(search.results(in: [entry], query: "").count(.unsaved), 1)
        XCTAssertEqual(search.scans, 2, "repeat failures must not force a scan per render")
    }

    func testPreparedDragBelongsOnlyToItsLivePreview() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let drag = CaptureDragFiles(directory: folder) { _, destination in
            let file = destination.appendingPathComponent("test.png")
            try Data([1]).write(to: file)
            return file
        }
        let id = UUID()
        var first: CaptureHistoryEntry? = try sample(id: id)
        weak var owner: CaptureHistoryEntry? = first
        let task = try XCTUnwrap(drag.prefetch(try XCTUnwrap(first)))
        await task.value
        XCTAssertNotNil(drag.readyFile(for: try XCTUnwrap(first)))
        first = nil
        XCTAssertNil(owner)
        XCTAssertNil(drag.readyFile(for: try sample(id: id)))
    }

    func testChangedFileNeverReplacesArchivedPixelsInCopyShareOrDrag() async throws {
        let file = try fixtureFile("Notes.png")
        let entry = try sample(file: file)
        XCTAssertEqual(CapturePreviewActions.shareItem(entry) as? URL, file)
        XCTAssertFalse(CaptureDragFiles.needsDragFile(entry))
        try replace(file)
        let items = try await CaptureGalleryClipboard([entry]).prepare()
        XCTAssertEqual(items.count, 1)
        XCTAssertNotNil((items.first as? NSPasteboardItem)?.data(forType: .png))
        XCTAssertTrue(CapturePreviewActions.shareItem(entry) is NSImage)
        XCTAssertTrue(CaptureDragFiles.needsDragFile(entry))
        XCTAssertEqual(try Data(contentsOf: file), Data([9, 8, 7]))
    }

    func testChangedMP4NeverSharesCopiesOrDragsItsPoster() async throws {
        let file = try fixtureFile("Clip.mp4")
        let movie = try sample(.videoRecording, file: file)
        XCTAssertEqual(movie.playableVideoURL, file)
        let prepared = CaptureGalleryClipboard([movie])
        let items = try await prepared.prepare()
        XCTAssertEqual(items.first as? URL, file)
        XCTAssertTrue(prepared.matches([movie]))
        try replace(file)
        XCTAssertFalse(prepared.matches([movie]))
        XCTAssertNil(movie.playableVideoURL)
        XCTAssertNil(CapturePreviewActions.shareItem(movie))
        XCTAssertTrue(CaptureItemActions.dragProvider(movie).registeredTypeIdentifiers.isEmpty)
        XCTAssertTrue(try XCTUnwrap(CaptureSelectionSnapshot([movie])).missingRecording)
        do {
            _ = try await CaptureGalleryClipboard([movie, try sample()]).prepare()
            XCTFail("An unverified movie must abort the batch.")
        } catch CaptureError.captureFailed(let message) {
            XCTAssertTrue(message.contains("unverified"))
        }
    }

    func testBatchRevalidatesEveryPreparedURLAndTheEntryObjectBeforeCommit() async throws {
        let file = try fixtureFile("Shot.png")
        let saved = try sample(file: file), unsaved = try sample()
        let request = CaptureGalleryClipboard([saved, unsaved])
        let items = try await request.prepare()
        XCTAssertEqual(items.first as? URL, file)
        XCTAssertTrue(request.matches([saved, unsaved]))
        XCTAssertFalse(request.matches([try sample(id: saved.id, file: file), unsaved]))
        try replace(file)
        XCTAssertFalse(request.matches([saved, unsaved]))
    }

    func testUnverifiedLegacyVideoKeepsItsFolderHintOnly() throws {
        let file = try fixtureFile("Older.mp4")
        let legacy = CaptureHistoryEntry(id: UUID(), kind: .videoRecording, capturedAt: Date(), windowTitle: nil,
                                         fileURL: file, pointSize: .zero, scale: 1, pixelWidth: 2, pixelHeight: 2,
                                         cacheURL: file.appendingPathExtension("poster"))
        XCTAssertEqual(legacy.currentSavedCopy, .unverified)
        XCTAssertEqual(legacy.fileURL, file)
        XCTAssertNil(legacy.playableVideoURL)
        XCTAssertNil(CapturePreviewActions.shareItem(legacy))
        XCTAssertNil(CaptureReadingKey(legacy).verifiedSize)
        XCTAssertEqual(QuickAccessOverlayController.TrashTarget(legacy), .unavailable)
        let removal = CaptureRemovalReview(single: legacy)
        XCTAssertTrue(removal.message.contains("no verified MP4"))
        XCTAssertFalse(removal.message.contains("Save As"))
        XCTAssertFalse(removal.stillMatches([try sample(.videoRecording, id: legacy.id, file: file)]))
    }

    func testOnlyKnownFilesOrNeverSavedScreenshotsAreOverlayTrashTargets() throws {
        typealias Target = QuickAccessOverlayController.TrashTarget
        let file = try fixtureFile("Saved.png")
        let entry = try sample(file: file)
        XCTAssertEqual(Target(try sample()), .historyOnly)
        XCTAssertEqual(Target(try sample(.videoRecording)), .unavailable)
        XCTAssertEqual(Target(entry), .file(file, identity: try XCTUnwrap(entry.fileIdentity), revision: entry.imageRevision))
        try replace(file)
        XCTAssertEqual(Target(entry), .unavailable)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(Target(entry), .unavailable)
        XCTAssertEqual(entry.savedCopy, .missing)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: file.appendingPathExtension("old"))
        XCTAssertEqual(Target(entry), .unavailable)
        XCTAssertNil(entry.currentCaptureURL)
    }

    func testOverlayTrashRequiresTheCorrectReceiptAndUnchangedCapture() throws {
        let file = try fixtureFile("Saved.png")
        let entry = try sample(file: file)
        let target = QuickAccessOverlayController.TrashTarget(entry)
        let moved = file.appendingPathExtension("moved")
        let other = try fixtureFile("Other.png")
        // A synthetic move within the fixture, not the system Trash.
        try FileManager.default.moveItem(at: file, to: moved)
        XCTAssertFalse(target.confirmsRecycle(of: entry, moved: [:]))
        XCTAssertFalse(target.confirmsRecycle(of: entry, moved: [other: moved]))
        XCTAssertFalse(target.confirmsRecycle(of: entry, moved: [file: other]))
        XCTAssertTrue(target.confirmsRecycle(of: entry, moved: [file: moved]))
        entry.replaceImage(entry.image, scale: 1)
        XCTAssertFalse(target.confirmsRecycle(of: entry, moved: [file: moved]))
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
