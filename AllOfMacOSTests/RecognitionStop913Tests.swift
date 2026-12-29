import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class RecognitionStop913Tests: XCTestCase {
    func testStopInterruptsAnActivePassAndDropsALateResult() async {
        let (starts, started) = AsyncStream.makeStream(of: Void.self)
        let finish = DispatchSemaphore(value: 0)
        let stopped = AOMLocked(0)
        let task = Task {
            try await TextRecognitionEngine.runVision(qos: .utility, cancel: {
                stopped.withValue { $0 += 1 }
                finish.signal()
            }) {
                started.yield()
                XCTAssertEqual(finish.wait(timeout: .now() + 3), .success)
                return "late result"
            }
        }
        for await _ in starts { break }
        task.cancel()
        do { _ = try await task.value; XCTFail("Stopped pass returned a result") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(stopped.value, 1)
    }

    func testCancelledPassDoesNotStart() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await TextRecognitionEngine.runVision(qos: .utility, cancel: {}) {
                XCTFail("Cancelled pass started")
            }
        }
        do { try await task.value; XCTFail("Stopped pass finished") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
