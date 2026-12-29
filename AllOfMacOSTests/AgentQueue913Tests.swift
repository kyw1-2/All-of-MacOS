import XCTest
@testable import AllOfMacOS
@testable import AOMCore

final class AgentQueue913Tests: XCTestCase {
    func testStopDropsQueuedReadsAndReenableUsesOnlyTheNewSession() async {
        let queue = DispatchQueue(label: "fixture.agent.reader")
        let old = AgentLimitsMonitor.ReadQueue(queue: queue)
        let calls = AOMLocked<[Int]>([])
        queue.suspend()
        for id in 0..<100 { old.async { calls.withValue { $0.append(id) } } }
        old.stop()
        old.async { calls.withValue { $0.append(-1) } }
        let next = AgentLimitsMonitor.ReadQueue(queue: queue)
        next.async { calls.withValue { $0.append(100) } }
        queue.resume()
        await withCheckedContinuation { done in queue.async { done.resume() } }
        XCTAssertEqual(calls.value, [100])
    }
}
