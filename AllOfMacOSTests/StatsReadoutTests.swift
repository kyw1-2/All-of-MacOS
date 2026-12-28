import XCTest
@testable import AllOfMacOS

@MainActor
final class StatsReadoutTests: XCTestCase {
    func testOnlyOptedInStatsNeedFastUpdates() {
        let stats = AOMMenuBarStatus.Pinned.allCases.filter(\.isStat)
        XCTAssertEqual(stats, [.cpu, .memory, .cpuAndMemory, .network])
        let now = Date(timeIntervalSinceReferenceDate: 90_000)
        for pin in AOMMenuBarStatus.Pinned.allCases {
            let needs = AOMMenuBarStatus.needs(live: nil, pinned: pin, countdowns: [], now: now)
            XCTAssertEqual(needs.stats, stats.contains(pin), pin.rawValue)
            XCTAssertNil(needs.next, "\(pin.rawValue) comes with its own change")
        }
        XCTAssertEqual(AOMMenuBarStatus.Pinned(rawValue: "weather"), .weather)
    }

    /// 9.10: a point up or down isn't worth drawing the status item again.
    func testAFigureThatHardlyMovesWaits() {
        func cpu(_ value: Double) -> StatsReadout.Value? { StatsReadout.usage(.cpu, cpu: value, memory: nil) }
        func draws(_ next: StatsReadout.Value?, _ shown: StatsReadout.Value?, _ held: Int = 0) -> Bool {
            StatsReadout.isWorthDrawing(next, over: shown, held: held)
        }
        XCTAssertFalse(draws(cpu(31), cpu(30)))
        XCTAssertFalse(draws(cpu(28), cpu(30)))
        XCTAssertTrue(draws(cpu(33), cpu(30)))
        XCTAssertTrue(draws(cpu(31), cpu(30), 4), "ten seconds at most")
        XCTAssertFalse(draws(cpu(30), cpu(30), 9))
        XCTAssertTrue(draws(cpu(30), nil))
        XCTAssertTrue(draws(nil, cpu(30)))
        let links: StatsReadout.Counters = ["en0": (0, 0)]
        let slow = StatsReadout.network(from: links, to: ["en0": (2_000, 0)], elapsed: 1)
        let other = StatsReadout.network(from: links, to: ["en0": (2_100, 0)], elapsed: 1)
        XCTAssertNotNil(slow)
        XCTAssertTrue(draws(other, slow), "a rate has no small step")
    }

    func testFirstIntervalAndStopping() {
        let reader = StatsReadout()
        XCTAssertTrue(reader.configure(.cpu))
        XCTAssertFalse(reader.configure(.cpu))
        XCTAssertNil(reader.value)
        XCTAssertTrue(reader.waiting)
        XCTAssertTrue(reader.configure(.cpuAndMemory))
        XCTAssertTrue(reader.waiting)
        XCTAssertTrue(reader.configure(.none))
        XCTAssertFalse(reader.configure(.weather))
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

    func testAdapterSelectionExcludesTunnelDuplicatesAndRetainsFallback() {
        let raw: StatsReadout.Counters = ["en1": (100, 0), "en0": (30, 10), "utun3": (100, 0)]
        let selected = StatsReadout.links(raw)
        XCTAssertEqual(selected.keys.sorted(), ["en0", "en1"])
        let after = StatsReadout.links(["en1": (110, 0), "en0": (40, 10), "utun4": (200, 0)])
        let reading = StatsReadout.network(from: selected, to: after, elapsed: 2)
        XCTAssertEqual(reading?.text, "↓10 B/s ↑0 B/s")
        XCTAssertEqual(reading?.spoken, "Download 10 B/s, upload 0 B/s across en0, en1")
        XCTAssertEqual(StatsReadout.links(["ppp0": (10, 20)])["ppp0"]?.received, 10)
        XCTAssertTrue(StatsReadout.links([:]).isEmpty)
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
        XCTAssertEqual(value?.spoken, "Download 1.5 MB/s, upload 20 KB/s across en0")
    }
}
