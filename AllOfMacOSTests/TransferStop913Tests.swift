import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class TransferStop913Tests: XCTestCase {
    @MainActor func testStopDuringATransientFailureDoesNotRetryOrCountSuccess() async {
        let line = AOMJobLine()
        var attempts: [Int] = []
        let result = await RemoteTransfer.each([1, 2, 3], line: line, next: { _ in }) { item in
            attempts.append(item)
            if item == 2, attempts.count == 2 {
                line.stop()
                throw RemoteError.http(503, "")
            }
        }
        XCTAssertEqual(attempts, [1, 2])
        XCTAssertEqual(result.done, [1])
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertTrue(result.isStopped)
    }

    func testCancelledTaskCannotBeginAnotherTransfer() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                try await RemoteTransfer.retrying { XCTFail("A stopped transfer started") }
                XCTFail("A stopped transfer reported success")
            } catch { XCTAssertTrue(error is CancellationError) }
        }
        await task.value
    }
}
