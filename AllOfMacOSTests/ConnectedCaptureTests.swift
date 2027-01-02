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
}
