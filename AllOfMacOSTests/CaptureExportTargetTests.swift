import AppKit
import Combine
import XCTest
@testable import AllOfMacOS

/// Simulate the interval between encoding and completion. The only input is a
/// two-pixel fixture under a fresh directory; no save panel or export runs.
@MainActor
final class CaptureExportTargetTests: XCTestCase {
    private func fixture(_ check: (CaptureHistory, CaptureHistoryEntry, URL) throws -> Void) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer {
            CaptureHistory.drainPendingWritesForQuit()
            try? FileManager.default.removeItem(at: temp)
        }

        // Pin the synthetic record so its lifetime is independent of retention settings.
        let id = UUID()
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try image.write(to: temp.appendingPathComponent("\(id.uuidString).png"))
        let row: [String: Any] = ["id": id.uuidString, "kind": "area", "capturedAt": 123,
                                  "scale": 1, "width": 2, "height": 2, "isPinned": true]
        try JSONSerialization.data(withJSONObject: [row]).write(to: temp.appendingPathComponent("history-v1.json"))
        let history = CaptureHistory(directory: temp)
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.id, id)
        try check(history, entry, temp)
    }

    func testSaveLastCaptureKeepsNewerSaveAs() async throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let capture = CaptureResult(image: try XCTUnwrap(context.makeImage()), globalRect: .zero, scale: 1, kind: .area)
        let history = CaptureHistory.shared
        let entry = history.add(capture, url: nil)
        let previous = CaptureActions.output
        defer { CaptureActions.output = previous; history.remove(entry) }
        XCTAssertTrue(history.mostRecent === entry)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let chosen = folder.appendingPathComponent("chosen.png")
        CaptureActions.output.notify = { _, _ in }
        CaptureActions.output.writeImage = { _ in
            await MainActor.run { history.attachFile(chosen, to: entry.id) }
            return folder.appendingPathComponent("earlier.png")
        }
        let success: Bool = await withCheckedContinuation { continuation in
            CaptureActions.saveLastCapture { continuation.resume(returning: $0) }
        }
        XCTAssertFalse(success)
        XCTAssertEqual(entry.fileURL, chosen)
    }

    func testSuccessfulAttachPublishesImmediatelyAndPersistsOnlyTheAssociation() throws {
        try fixture { history, entry, temp in
            let target = history.exportTarget(for: entry)
            let url = temp.appendingPathComponent("chosen.jpg")
            let bytes = Data([1, 2, 3])
            try bytes.write(to: url)
            var changes = 0
            let observer = history.objectWillChange.sink { changes += 1 }
            defer { observer.cancel() }
            XCTAssertTrue(history.attachFile(url, ifCurrent: target))
            XCTAssertEqual(changes, 1, "The inspector must not wait for the disk receipt.")
            XCTAssertEqual(entry.fileURL, url)
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(CaptureHistory(directory: temp).entries.first?.fileURL?.path, url.path)
        }
    }

    func testEditedPixelsRejectTheOldCompletionAndPreserveTheExport() throws {
        try fixture { history, entry, temp in
            let target = history.exportTarget(for: entry)
            let url = temp.appendingPathComponent("older.jpg")
            let bytes = Data([3, 2, 1])
            try bytes.write(to: url)
            entry.replaceImage(entry.image, scale: 1)
            XCTAssertFalse(history.attachFile(url, ifCurrent: target))
            XCTAssertNil(entry.fileURL)
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
    }

    func testASecondSaveCannotReplaceANewerFileAssociationAtTheSameRevision() throws {
        try fixture { history, entry, temp in
            let first = history.exportTarget(for: entry)
            let second = history.exportTarget(for: entry)
            let url = temp.appendingPathComponent("new.jpg")
            XCTAssertTrue(history.attachFile(url, ifCurrent: second))
            XCTAssertFalse(history.attachFile(temp.appendingPathComponent("old.jpg"), ifCurrent: first))
            XCTAssertEqual(entry.fileURL, url)
            let pending = history.exportTarget(for: entry)
            entry.fileURL = nil
            XCTAssertFalse(history.attachFile(url, ifCurrent: pending))
            XCTAssertNil(entry.fileURL)
        }
    }

    func testNewerSaveAtSamePathWinsOverAnOlderCompletion() throws {
        try fixture { history, entry, temp in
            let chosen = temp.appendingPathComponent("saved.png")
            try Data([1]).write(to: chosen)
            entry.fileURL = chosen
            let previous = entry.fileIdentity
            let pending = history.exportTarget(for: entry)
            try FileManager.default.moveItem(at: chosen, to: chosen.appendingPathExtension("old"))
            try Data([2]).write(to: chosen)
            history.attachFile(chosen, to: entry.id)
            XCTAssertNotEqual(entry.fileIdentity, previous)
            XCTAssertFalse(history.attachFile(temp.appendingPathComponent("earlier.jpg"), ifCurrent: pending))
            XCTAssertEqual(entry.currentCaptureURL, chosen)
        }
    }

    func testSameIDReplacementAndMissingRowDoNotReceiveAttachmentButStandalonePreviewStillWorks() throws {
        try fixture { history, entry, temp in
            let target = history.exportTarget(for: entry)
            let file = temp.appendingPathComponent("result.jpg")
            let replacement = CaptureHistory(directory: temp)
            XCTAssertEqual(replacement.entries.first?.id, entry.id)
            XCTAssertFalse(replacement.attachFile(file, ifCurrent: target))
            XCTAssertNil(replacement.entries.first?.fileURL)
            replacement.remove(entry)
            XCTAssertEqual(replacement.entries.first?.id, entry.id, "a detached overlay must not delete a replacement row")
            let empty = CaptureHistory(directory: temp.appendingPathComponent("empty", isDirectory: true))
            XCTAssertFalse(empty.attachFile(file, ifCurrent: target))
            XCTAssertNil(entry.fileURL)
            let standalone = CaptureHistoryEntry(image: entry.image, kind: .area, capturedAt: Date(),
                                                 windowTitle: nil, fileURL: nil)
            XCTAssertTrue(empty.attachFile(file, ifCurrent: empty.exportTarget(for: standalone)))
            XCTAssertEqual(standalone.fileURL, file)
            XCTAssertTrue(empty.entries.isEmpty)
        }
    }
}
