import AppKit
import XCTest
@testable import AllOfMacOS

/// Each synthetic index lives under its own temporary folder. No screen,
/// user history, Finder actions or preference mutations are involved.
@MainActor
final class CapturePartialIndexTests: XCTestCase {
    private struct Fixture {
        let folder: URL
        let png: Data
        var manifest: URL { folder.appendingPathComponent("history-v1.json") }
        func image(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).png") }

        func seed(_ ids: [UUID]) throws {
            let rows: [[String: Any]] = ids.enumerated().map { n, id in
                ["id": id.uuidString, "kind": "area", "capturedAt": 123 - n,
                 "scale": 1, "width": 2, "height": 2, "isPinned": true,
                 "windowTitle": "Capture \(n)", "externalFileID": "fixture-\(n)",
                 "externalFilePath": folder.appendingPathComponent("saved-\(n).png").path,
                 "futureMetadata": "opaque-\(n)"]
            }
            try JSONSerialization.data(withJSONObject: rows).write(to: manifest, options: .atomic)
        }

        func rows() throws -> [[String: Any]] {
            let data = try Data(contentsOf: manifest)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        }
    }

    private func withFixture(_ check: (Fixture) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            CaptureHistory.drainPendingWritesForQuit()
            try? FileManager.default.removeItem(at: root)
        }
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        try check(Fixture(folder: root, png: try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))))
    }

    func testMissingSinglePixelCannotReplaceClipboardInStepsOrGallery() async throws {
        let entry = CaptureHistoryEntry(id: UUID(), kind: .area, capturedAt: Date(), windowTitle: nil,
                                        fileURL: nil, pointSize: CGSize(width: 1, height: 1), scale: 1,
                                        pixelWidth: 1, pixelHeight: 1,
                                        cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        do {
            _ = try await PictureSteps.sources(for: [entry, entry])
            XCTFail("Steps used the placeholder")
        } catch CaptureError.unreadable {}
        do {
            _ = try await CaptureGalleryClipboard([entry]).prepare()
            XCTFail("Gallery used the placeholder")
        } catch CaptureError.unreadable {}
    }

    func testCopyTableRejectsTheMissingPicturePlaceholder() async {
        let entry = CaptureHistoryEntry(id: UUID(), kind: .area, capturedAt: Date(), windowTitle: nil,
                                        fileURL: nil, pointSize: CGSize(width: 2, height: 2), scale: 1,
                                        pixelWidth: 2, pixelHeight: 2,
                                        cacheURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let previous = CaptureActions.output
        defer { CaptureActions.output = previous }
        var reason: String?
        CaptureActions.output.notify = { _, detail in reason = detail }
        await CaptureActions.openTable(entry) { _ in XCTFail("Started table recognition without a picture") }
        XCTAssertEqual(reason, CaptureError.unreadable.localizedDescription)
    }

    func testPendingRecordsSurviveReopensAndRemovalOfAnAvailableRow() throws {
        try withFixture { f in
            let removed = UUID(), held = UUID(), kept = UUID(), absent = UUID()
            try f.seed([removed, held, kept, absent])
            for id in [removed, kept] { try f.png.write(to: f.image(id)) }
            let pendingBytes = Data("waiting for image".utf8)
            try pendingBytes.write(to: f.image(held))
            let original = try Data(contentsOf: f.manifest)
            let first = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(try Data(contentsOf: f.manifest), original)
            XCTAssertEqual(first.entries.map(\.id), [removed, kept])
            XCTAssertEqual(first.unavailableCount, 2)
            XCTAssertEqual(first.residentPixelBytes, 0)
            first.removeFromHistory([removed])
            first.applyRetention()
            CaptureHistory.drainPendingWritesForQuit()
            let written = try f.rows()
            XCTAssertEqual(written.compactMap { $0["id"] as? String }, [held, kept, absent].map(\.uuidString))
            XCTAssertEqual(written.first?["futureMetadata"] as? String, "opaque-1")
            XCTAssertEqual(written.last?["externalFileID"] as? String, "fixture-3")
            let second = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(second.entries.map(\.id), [kept])
            XCTAssertEqual(second.unavailableCount, 2)
            XCTAssertEqual(try Data(contentsOf: f.image(held)), pendingBytes)
            for id in [held, absent] { try f.png.write(to: f.image(id), options: .atomic) }
            let recovered = CaptureHistory(directory: f.folder)
            XCTAssertEqual(recovered.unavailableCount, 0)
            XCTAssertEqual(recovered.entries.map(\.id), [held, kept, absent])
            XCTAssertTrue(recovered.entries.allSatisfy(\.isPinned))
            XCTAssertEqual(recovered.entries.first?.windowTitle, "Capture 1")
            XCTAssertEqual(recovered.entries.first?.fileIdentity, "fixture-1")
            XCTAssertEqual(recovered.entries.last?.fileURL?.lastPathComponent, "saved-3.png")
        }
    }

    func testClearOnlyAppliesToAvailableCapturesAndDoesNotReviveThem() throws {
        try withFixture { f in
            let pending = UUID(), available = UUID()
            try f.seed([pending, available])
            try f.png.write(to: f.image(available))
            let history = CaptureHistory(directory: f.folder)
            let review = CaptureRemovalReview(all: history.entries, unavailableCount: history.unavailableCount)
            XCTAssertEqual(review.action, "Clear Available")
            XCTAssertTrue(review.message.contains("Unavailable records will be kept"))
            history.removeAll()
            history.applyRetention()
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(try f.rows().compactMap { $0["id"] as? String }, [pending.uuidString])
            try f.png.write(to: f.image(pending))
            let reopened = CaptureHistory(directory: f.folder)
            XCTAssertEqual(reopened.entries.map(\.id), [pending])
        }
    }

    func testUnchangedShelfRetentionDoesNotReplaceTheIndex() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let history = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            let entry = try XCTUnwrap(history.entries.first)
            XCTAssertTrue(entry.isPinned)
            let marker = Date(timeIntervalSince1970: 1_600_000_000)
            try FileManager.default.setAttributes([.modificationDate: marker], ofItemAtPath: f.manifest.path)
            history.applyRetention()
            CaptureHistory.drainPendingWritesForQuit()
            let stamp = try f.manifest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            XCTAssertEqual(stamp, marker)
            let copy = f.folder.appendingPathComponent("new.png")
            try f.png.write(to: copy)
            history.attachFile(copy, to: id)
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(try f.rows().first?["externalFilePath"] as? String, copy.path)
        }
    }

    func testTemporarilyAbsentCommittedImageIsNotLostOnNextWrite() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let before = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            try FileManager.default.moveItem(at: f.image(id), to: f.folder.appendingPathComponent("waiting"))
            before.applyRetention()
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(try f.rows().first?["id"] as? String, id.uuidString)
            let waiting = CaptureHistory(directory: f.folder)
            XCTAssertEqual(waiting.unavailableCount, 1)
            XCTAssertTrue(waiting.entries.isEmpty)
            try f.png.write(to: f.image(id))
            XCTAssertEqual(CaptureHistory(directory: f.folder).entries.first?.id, id)
        }
    }

    func testEditingAStalePartialIndexDoesNotOverwriteAnotherCommit() throws {
        try withFixture { f in
            let pending = UUID()
            try f.seed([pending])
            let stale = CaptureHistory(directory: f.folder)
            XCTAssertEqual(stale.unavailableCount, 1)
            try f.seed([pending, UUID()])
            let newer = try Data(contentsOf: f.manifest)
            stale.applyRetention()
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(try Data(contentsOf: f.manifest), newer)
        }
    }

    func testARejectedManifestRemovalKeepsTheReferencedPicture() throws {
        try withFixture { f in
            let visible = UUID(), pending = UUID()
            try f.seed([visible, pending])
            try f.png.write(to: f.image(visible))
            let stale = CaptureHistory(directory: f.folder)
            try f.seed([visible, pending, UUID()])
            let committed = try Data(contentsOf: f.manifest)
            stale.removeFromHistory([visible])
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(try Data(contentsOf: f.manifest), committed)
            XCTAssertEqual(try Data(contentsOf: f.image(visible)), f.png)
            XCTAssertEqual(CaptureHistory(directory: f.folder).entries.map(\.id), [visible])
        }
    }

    /// 9.17: a capture removed while the index couldn't be written stays removed.
    func testARemovedCaptureDoesNotComeBackAfterAFailedIndex() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let history = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            let original = try Data(contentsOf: f.manifest)
            try FileManager.default.removeItem(at: f.manifest)
            try FileManager.default.createDirectory(at: f.manifest, withIntermediateDirectories: false)
            let image = try XCTUnwrap(history.entries.first).image
            let added = history.add(CaptureResult(image: image, globalRect: CGRect(x: 0, y: 0, width: 2, height: 2), scale: 1, kind: .area), url: nil)
            CaptureHistory.drainPendingWritesForQuit()
            history.remove(added)
            CaptureHistory.drainPendingWritesForQuit()
            try FileManager.default.removeItem(at: f.manifest)
            try original.write(to: f.manifest)
            XCTAssertEqual(CaptureHistory(directory: f.folder).entries.map(\.id), [id])
            CaptureHistory.drainPendingWritesForQuit()
        }
    }

    func testFailedIndexDoesNotOrphanANewCaptureOrRelinkAnEdit() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let history = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            let original = try Data(contentsOf: f.manifest)
            try FileManager.default.removeItem(at: f.manifest)
            try FileManager.default.createDirectory(at: f.manifest, withIntermediateDirectories: false)
            let edited = try XCTUnwrap(history.entries.first)
            XCTAssertNotNil(edited.fileURL)
            let image = edited.image
            XCTAssertTrue(history.replaceImage(of: edited, with: image, scale: 2))
            let added = history.add(CaptureResult(image: image, globalRect: CGRect(x: 0, y: 0, width: 2, height: 2), scale: 1, kind: .area), url: nil)
            CaptureHistory.drainPendingWritesForQuit()
            try FileManager.default.removeItem(at: f.manifest)
            try original.write(to: f.manifest)
            let reopened = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(reopened.entries.map(\.id), [added.id, id])
            XCTAssertNil(reopened.entries.last?.fileURL)
            XCTAssertEqual(reopened.entries.last?.scale, 2)
            XCTAssertTrue(FileManager.default.fileExists(atPath: f.image(added.id).path))
            reopened.removeAll()
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertTrue(CaptureHistory(directory: f.folder).entries.isEmpty)
        }
    }

    func testFailedClearKeepsPixelsUntilAnIndexRetryCommits() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let history = CaptureHistory(directory: f.folder)
            CaptureHistory.drainPendingWritesForQuit()
            let saved = f.folder.appendingPathComponent("saved-index")
            try FileManager.default.moveItem(at: f.manifest, to: saved)
            try FileManager.default.createDirectory(at: f.manifest, withIntermediateDirectories: false)
            history.removeAll()
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertEqual(try Data(contentsOf: f.image(id)), f.png)
            try FileManager.default.removeItem(at: f.manifest)
            try FileManager.default.moveItem(at: saved, to: f.manifest)
            history.writeAgain()
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertTrue(try f.rows().isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: f.image(id).path))
        }
    }

    func testRetiredPreviewCannotRestartDragPreparation() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let history = CaptureHistory(directory: f.folder)
            let preview = try XCTUnwrap(history.entries.first)
            XCTAssertTrue(CaptureDragFiles.needsDragFile(preview))
            history.remove(preview)
            XCTAssertFalse(CaptureDragFiles.needsDragFile(preview))
            XCTAssertEqual(preview.image.width, 2)
        }
    }

    func testClosingAnOverlayAfterHistoryRemovalCannotRestoreIt() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let history = CaptureHistory(directory: f.folder)
            let open = try XCTUnwrap(history.entries.first)
            let detached = CaptureHistoryEntry(image: open.image, kind: .area, capturedAt: Date(), windowTitle: nil,
                                               fileURL: nil, pointSize: open.pointSize, scale: 1)
            XCTAssertTrue(CaptureCoordinator.canRestore(open))
            history.removeFromHistory([id])
            XCTAssertFalse(CaptureCoordinator.canRestore(open))
            XCTAssertTrue(CaptureCoordinator.canRestore(detached))
        }
    }

    func testCommittedClearWaitsForTheLastPreview() throws {
        try withFixture { f in
            let id = UUID()
            try f.seed([id])
            try f.png.write(to: f.image(id))
            let history = CaptureHistory(directory: f.folder)
            var reader = history.entries.first
            history.removeAll()
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertTrue(try f.rows().isEmpty)
            XCTAssertEqual(reader?.id, id)
            XCTAssertEqual(try Data(contentsOf: f.image(id)), f.png)
            reader = nil
            CaptureHistory.drainPendingWritesForQuit()
            XCTAssertFalse(FileManager.default.fileExists(atPath: f.image(id).path))
        }
    }
}
