import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class SystemDemand913Tests: XCTestCase {
    func testNetworkTimersNeedBothVisibleWindowAndUnlockedScreen() {
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session, locked: true)
        let traffic = AppTraffic(), network = NetworkThroughput()
        traffic.start(following: screen)
        network.start(following: screen)
        XCTAssertFalse(traffic.isReading || network.isReading)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertTrue(traffic.isReading && network.isReading)
        session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        XCTAssertFalse(traffic.isReading || network.isReading)
        traffic.stop()
        network.stop()
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertFalse(traffic.isReading || network.isReading)
    }

    func testStatusMonitorResumesOnlyForRemainingViewers() async {
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session, locked: true)
        let seen = AOMLocked<[SystemStatusMonitor.Metrics]>([])
        let monitor = SystemStatusMonitor(scopedRead: { previous, _, metrics in
            seen.withValue { $0.append(metrics) }
            return .init(snapshot: previous, ticks: nil)
        })
        monitor.start(following: screen)
        monitor.follow("disk", true, metrics: .disk)
        XCTAssertFalse(monitor.isReading)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertTrue(monitor.isReading)
        await monitor.sample().value
        XCTAssertEqual(seen.value, [.disk])
        session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        XCTAssertFalse(monitor.isReading)
        monitor.follow("disk", false)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertFalse(monitor.isReading)
    }

    func testManualStatusRefreshWaitsForFreshCompleteRead() async {
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: NotificationCenter())
        let calls = AOMLocked<[Bool]>([])
        let started = expectation(description: "first pass reading")
        let refreshed = expectation(description: "fresh pass reading")
        let release = DispatchSemaphore(value: 0)
        let releaseRefresh = DispatchSemaphore(value: 0)
        let monitor = SystemStatusMonitor(scopedRead: { previous, slow, _ in
            let count = calls.withValue { values in values.append(slow); return values.count }
            if count == 1 {
                started.fulfill()
                _ = release.wait(timeout: .now() + 3)
            } else if count == 2 {
                refreshed.fulfill()
                _ = releaseRefresh.wait(timeout: .now() + 3)
            }
            var next = previous
            next.uptime = Double(count)
            return .init(snapshot: next, ticks: nil)
        })
        monitor.start(following: screen)
        defer { monitor.stop() }
        let first = monitor.sample()
        await fulfillment(of: [started], timeout: 3)
        monitor.refreshReadings()
        monitor.refreshReadings()
        release.signal()
        await first.value
        await fulfillment(of: [refreshed], timeout: 3)
        // Join the second pass while it is definitely in flight rather than
        // accidentally starting a third after a fast second pass.
        let second = monitor.sample()
        releaseRefresh.signal()
        await second.value
        XCTAssertEqual(calls.value, [true, true], "manual checks share a new complete read")
        XCTAssertEqual(monitor.snapshot.uptime, 2)
    }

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
