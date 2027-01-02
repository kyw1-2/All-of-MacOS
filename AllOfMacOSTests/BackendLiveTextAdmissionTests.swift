import AOMCore
@testable import AllOfMacOS
import XCTest

final class BackendLiveTextAdmissionTests: XCTestCase {
    func testDeadlineDoesNotFreeAnUncooperativeAnalyzerSlot() async throws {
        let admission = TextAnalysisAdmission(limit: 1)
        let release = AOMLocked<CheckedContinuation<String?, Never>?>(nil)
        let (starts, started) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            await TextAnalysisDeadline<String>.run(seconds: 30, admission: admission) {
                await withCheckedContinuation { continuation in
                    release.value = continuation
                    started.yield()
                }
            }
        }
        for await _ in starts { break }
        first.cancel()
        let firstReply = await first.value
        XCTAssertNil(firstReply)
        XCTAssertEqual(admission.count, 1)
        let rejected = await TextAnalysisDeadline<String>.run(seconds: 1, admission: admission) {
            XCTFail("must not launch another analyzer before the old one returns")
            return "new"
        }
        XCTAssertNil(rejected)
        try XCTUnwrap(release.value).resume(returning: "old")
        // The release is in the losing task's defer, not the caller's.
        let deadline = Date().addingTimeInterval(2)
        while admission.count != 0 && Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(admission.count, 0)
        let fresh = await TextAnalysisDeadline<String>.run(seconds: 1, admission: admission) { "fresh" }
        XCTAssertEqual(fresh, "fresh")
    }
}
