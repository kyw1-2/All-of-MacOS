import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ConnectedCaptureTests: XCTestCase {
    private func capture(width: Int, kind: CaptureKind = .area) throws -> CaptureResult {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureResult(image: try XCTUnwrap(context.makeImage()), globalRect: .zero, scale: 1, kind: kind)
    }

    func testRecordingFinishFeedsShelfOnlyAfterHistoryCommit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            CaptureHistory.drainPendingWritesForQuit()
            try? FileManager.default.removeItem(at: root)
        }
        let shelf = FilesShelfStore(directory: root)
        let history = CaptureHistory(directory: root.appendingPathComponent("history", isDirectory: true))
        let movie = root.appendingPathComponent("take.mp4")
        let result = try capture(width: 2, kind: .videoRecording)
        for succeeds in [false, true] {
            let runner = ActionSequenceRunner(perform: { action, done in
                if action.actionType == .recordScreen {
                    ScreenRecordingService.finishTake({
                        await Task.yield()
                        XCTAssertTrue(shelf.items.isEmpty)
                        guard succeeds else { throw CaptureError.cancelled }
                        try Data([1, 2]).write(to: movie)
                        history.add(result, url: movie)
                        return movie
                    }, completion: done)
                } else {
                    guard let url = history.mostRecent?.playableVideoURL else { XCTFail(); done(false); return }
                    shelf.add([url])
                    done(true)
                }
            })
            let ok: Bool = await withCheckedContinuation { reply in
                runner.run([TriggerAction(actionType: .recordScreen), TriggerAction(actionType: .copyLastCapture)]) {
                    reply.resume(returning: $0)
                }
            }
            XCTAssertEqual(ok, succeeds)
            XCTAssertEqual(shelf.items.map(\.path), succeeds ? [movie.path] : [])
        }
    }

    func testPendingCaptureFeedsOCRAndProtectsNewerCopy() async throws {
        let coordinator = CaptureCoordinator.shared
        let board = NSPasteboard.withUniqueName()
        let previous = CaptureActions.output
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = CaptureHistory(directory: root)
        defer {
            CaptureActions.output = previous
            board.releaseGlobally()
            CaptureHistory.drainPendingWritesForQuit()
            try? FileManager.default.removeItem(at: root)
        }
        CaptureActions.output.clipboardRevision = { CaptureClipboardRevision(board) }
        CaptureActions.output.notify = { _, _ in }
        CaptureActions.output.recognize = { image, _ in "width \(image.width)" }
        CaptureActions.output.copyText = { text in
            board.clearContents()
            return board.setString(text, forType: .string)
        }
        let picture = try capture(width: 7)
        for interrupted in [false, true] {
            coordinator.beginResult()
            let ok: Bool = await withCheckedContinuation { reply in
                CaptureActions.copyTextFromLastCapture { reply.resume(returning: $0) }
                let entry = history.add(picture, url: nil)
                if interrupted {
                    board.clearContents()
                    board.setString("newer", forType: .string)
                }
                coordinator.endResult(entry)
            }
            XCTAssertEqual(ok, !interrupted)
            XCTAssertEqual(board.string(forType: .string), interrupted ? "newer" : "width 7")
            XCTAssertEqual(history.mostRecent?.image.width, 7)
        }
        coordinator.beginResult()
        var saved: Bool?
        CaptureActions.output.writeImage = { _ in XCTFail(); throw CaptureError.cancelled }
        CaptureActions.saveLastCapture { saved = $0 }
        XCTAssertNil(saved)
        coordinator.endResult(nil)
        XCTAssertEqual(saved, false)
    }

    func testIndexedCaptureCopiesTheSameTextAndLeavesBlankResultsAlone() async throws {
        let board = NSPasteboard.withUniqueName()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        let store = ClipboardStore(directory: root, pasteboard: board)
        await store.ready()
        for (index, text) in ["  one\ntwo\n", " \n "].enumerated() {
            store.imageRecognitionOverride = { _ in ClipboardImageText.Recognition(text: text, lines: []) }
            let picture = try capture(width: 4 + index)
            let entry = await store.createImageItem(picture.image)
            let id = try XCTUnwrap(entry?.id)
            await store.finishImageIndexing()
            let before = board.changeCount
            if index == 0 {
                try store.copyRecognizedText(entryID: id)
            } else {
                XCTAssertThrowsError(try store.copyRecognizedText(entryID: id)) { error in
                    XCTAssertEqual(error.localizedDescription, TextCaptureController.nothingFound)
                }
                XCTAssertEqual(board.changeCount, before)
            }
            XCTAssertEqual(board.string(forType: .string), "one\ntwo")
        }
        await store.flush()
    }

    func testConvertedCaptureReachesShelfAsCompleteCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("picture.png")
        let image = try capture(width: 12).image
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: source)
        let shelf = FilesShelfStore(directory: root)
        shelf.add([source])
        let jpeg = try XCTUnwrap(MediaConverter.imagePresets.first { $0.fileExtension == "jpg" })
        let saved = try await MediaConverter.convert(source, preset: jpeg)
        let row = try XCTUnwrap(shelf.add([saved]).first)
        XCTAssertEqual(shelf.items.count, 2)
        XCTAssertEqual(row.url.deletingLastPathComponent().path, root.path)
        XCTAssertEqual(try NSBitmapImageRep(data: Data(contentsOf: row.url))?.pixelsWide, 12)
        XCTAssertEqual(try Data(contentsOf: source), png)
    }
}
