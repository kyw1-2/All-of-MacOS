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
