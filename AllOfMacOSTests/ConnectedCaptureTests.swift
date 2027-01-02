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
}
