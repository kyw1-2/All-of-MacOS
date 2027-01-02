import AOMCore
import Combine
import Foundation
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendSystemDiagnostics20270102Tests: XCTestCase {
    func testPartialCPUCounterWrapCannotProduceMoreThanOneHundredPercent() {
        let before = SystemStatus.CPUTicks(user: 1000, system: 20, idle: 100, nice: 0)
        let after = SystemStatus.CPUTicks(user: 1200, system: 20, idle: 50, nice: 0)
        // Old aggregate-only calculation gives 133.33%; idle reset instead.
        XCTAssertNil(SystemStatus.cpuUsage(from: before, to: after))
        let normal = SystemStatus.CPUTicks(user: 1200, system: 70, idle: 350, nice: 0)
        XCTAssertEqual(SystemStatus.cpuUsage(from: before, to: normal), 50)
        XCTAssertNil(SystemStatus.cpuUsage(from: normal, to: normal))
    }

    func testFailedCPUReadRetiresPercentageAndBaseline() async {
        let calls = AOMLocked(0)
        let monitor = SystemStatusMonitor(read: { previous, _ in
            let call = calls.withValue { $0 += 1; return $0 }
            let ticks: SystemStatus.CPUTicks? = call == 3 ? nil : .init(user: UInt64(call), system: 0, idle: UInt64(call), nice: 0)
            return .init(snapshot: previous, ticks: ticks, readAt: Date(timeIntervalSince1970: Double(call)))
        })
        await monitor.sample().value
        await monitor.sample().value
        XCTAssertEqual(monitor.cpuPercent, 50)
        XCTAssertEqual(monitor.snapshot.cpuSamples.count, 1)
        await monitor.sample().value
        XCTAssertNil(monitor.cpuPercent, "a failed observation isn't the old percentage")
        await monitor.sample().value
        XCTAssertNil(monitor.cpuPercent, "no interval crosses the unknown sample")
        await monitor.sample().value
        XCTAssertEqual(monitor.cpuPercent, 50)
        XCTAssertEqual(monitor.snapshot.cpuSamples.count, 2)
    }

    func testFutureDatedHistoryIsNotRetainedAfterClockCorrection() {
        let now = Date(timeIntervalSince1970: 10)
        let future = SystemStatusMonitor.CPUSample(start: now, end: now.addingTimeInterval(1), percent: 50)
        XCTAssertTrue(SystemStatusMonitor.appending(nil, to: [future], now: now).isEmpty)
    }

}
