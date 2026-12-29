import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class SystemDemand913Tests: XCTestCase {
    func testSingleTileAndMultipleReadersAskForTheUnionNotAllProbes() async {
        let seen = AOMLocked<[SystemStatusMonitor.Metrics]>([])
        let monitor = SystemStatusMonitor(scopedRead: { previous, _, metrics in
            seen.withValue { $0.append(metrics) }
            return .init(snapshot: previous, ticks: nil)
        })
        monitor.follow("memory", true, metrics: .memory)
        await monitor.sample().value
        monitor.follow("disk", true, metrics: .disk)
        await monitor.sample().value
        monitor.follow("whole", true)
        await monitor.sample().value
        monitor.follow("whole", false)
        await monitor.sample().value
        monitor.follow("memory", false)
        await monitor.sample().value
        monitor.follow("disk", false)
        XCTAssertEqual(seen.value, [.memory, [.memory, .disk], .all, [.memory, .disk], .disk])
        XCTAssertFalse(monitor.isReading)
    }
}
