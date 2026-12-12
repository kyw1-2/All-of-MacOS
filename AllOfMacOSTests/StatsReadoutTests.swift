import XCTest
@testable import AllOfMacOS

@MainActor
final class StatsReadoutTests: XCTestCase {
    func testOnlyOptedInStatsNeedFastUpdates() {
        let stats = AOMMenuBarStatus.Pinned.allCases.filter(\.isStat)
        XCTAssertEqual(stats, [.cpu, .memory, .cpuAndMemory, .network])
        for pin in stats {
            XCTAssertTrue(AOMMenuBarStatus.needsTimer(live: nil, pinned: pin))
        }
        XCTAssertEqual(AOMMenuBarStatus.Pinned(rawValue: "weather"), .weather)
    }

    func testFirstIntervalAndStopping() {
        let reader = StatsReadout()
        reader.configure(.cpu)
        XCTAssertNil(reader.value)
        XCTAssertTrue(reader.waiting)
        reader.configure(.none)
        XCTAssertFalse(reader.waiting)
        reader.refresh()
        XCTAssertNil(reader.value)
    }

    func testCombinedReadingNeedsBothMeasurements() {
        let ram = SystemStatus.Memory(used: 6, total: 8, pressureLevel: nil)
        XCTAssertNil(StatsReadout.usage(.cpuAndMemory, cpu: nil, memory: ram))
        XCTAssertNil(StatsReadout.usage(.cpuAndMemory, cpu: 50, memory: nil))
        XCTAssertEqual(StatsReadout.usage(.cpuAndMemory, cpu: 17.8, memory: ram)?.text, "CPU 18% RAM 75%")
        XCTAssertEqual(StatsReadout.usage(.cpu, cpu: 0, memory: nil)?.text, "CPU 0%")
        XCTAssertEqual(StatsReadout.usage(.memory, cpu: nil, memory: ram)?.text, "RAM 75%")
    }

    func testNetworkNeedsComparableCountersAndUsesElapsedTime() {
        let before: StatsReadout.Counters = ["en0": (100, 200)]
        XCTAssertNil(StatsReadout.network(from: [:], to: before, elapsed: 2))
        XCTAssertNil(StatsReadout.network(from: before, to: ["en1": (100, 200)], elapsed: 2))
        XCTAssertNil(StatsReadout.network(from: before, to: ["en0": (20, 50)], elapsed: 2))
        XCTAssertNil(StatsReadout.network(from: before, to: before, elapsed: 60))
        XCTAssertEqual(StatsReadout.network(from: before, to: before, elapsed: 2)?.text, "↓0 B/s ↑0 B/s")
        let value = StatsReadout.network(from: before, to: ["en0": (3_000_100, 40_200)], elapsed: 2)
        XCTAssertEqual(value?.text, "↓1.5 MB/s ↑20 KB/s")
        XCTAssertEqual(value?.spoken, "Download 1.5 MB/s, upload 20 KB/s")
    }
}
