import AppKit
import Combine
import XCTest
@testable import AllOfMacOS
@testable import AOMCore

/// What the reviews of 9.1 found in System Tools.
final class AOM92SystemToolsTests: XCTestCase {
    // MARK: Re-review 12-6

    func testTheAdministratorPromptSaysWhoWantsWhat() {
        XCTAssertEqual(SystemToolsCommand.administratorScript([.init(path: "/usr/bin/ditto", arguments: ["/tmp/It's \"A\".app", "/Applications/A.app"])],
                                                              wish: "install “\"A\"” in Applications"),
                       #"do shell script "'/usr/bin/ditto' '/tmp/It'\\''s \"A\".app' '/Applications/A.app'" with prompt "All of MacOS wants to install “\"A\"” in Applications." with administrator privileges"#)
    }

    func testCancelIsNotAFailure() {
        func result(_ status: Int32, _ message: String, timedOut: Bool = false) -> MacMagicSystemToolService.AdministratorResult {
            SystemToolsCommand.administratorResult(.init(status: status, stdout: Data(), stderr: Data(message.utf8), timedOut: timedOut))
        }
        XCTAssertEqual(result(0, ""), .done)
        XCTAssertEqual(result(1, "0:71: execution error: 사용자가 취소했습니다. (-128)\n"), .cancelled)
        XCTAssertEqual(result(1, "0:71: execution error: User canceled. (-128)"), .cancelled)
        XCTAssertEqual(result(1, "0:58: execution error: mdutil: no index on /. (3)\n"), .failed("mdutil: no index on /."))
        XCTAssertEqual(result(1, ""), .failed("macOS refused the request."))
        XCTAssertEqual(result(15, "", timedOut: true), .failed("Stopped after an hour without an answer."))
    }

    @MainActor func testConnectionBurstKeepsFirstProcessOrderAndFullAlertCount() {
        let sockets = (0..<10_000).map {
            ConnectionMap.Connection(proto: "tcp4", local: "here", remoteHost: "example.invalid",
                                     remotePort: String($0 + 1), state: "")
        }
        let rows = [
            ConnectionMap.ProcessRow(name: "A", pid: 7, connections: sockets, started: 42),
            ConnectionMap.ProcessRow(name: "A", pid: 8, connections: sockets),
            ConnectionMap.ProcessRow(name: "B", pid: 9, connections: [sockets[1]])
        ]
        var fresh = ConnectionMap.pairs(rows)
        fresh.remove(ConnectionMap.pairKey("A", sockets[0]))
        let batch = ConnectionMap.newEvents(rows, fresh: fresh)
        XCTAssertEqual(batch.count, 10_000)
        XCTAssertEqual(batch.events.map(\.remote), (2...201).map { "example.invalid:\($0)" })
        XCTAssertTrue(batch.events.allSatisfy { $0.pid == 7 && $0.started == 42 })
    }

    @MainActor func testConnectionViewStopsPollingWhileLockedOrAsleep() {
        let workspace = NotificationCenter(), session = NotificationCenter()
        let screen = AOMScreenUse(workspace: workspace, session: session)
        let map = ConnectionMap()
        map.startViewing(following: screen)
        XCTAssertTrue(map.pollingView)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertFalse(map.pollingView)
        session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertFalse(map.pollingView)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertTrue(map.pollingView)
        map.stopViewing()
        session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertFalse(map.pollingView)
    }

    /// 11-14: the list of connections is published for an open window only, and once.
    @MainActor func testConnectionsArePublishedForAnOpenWindow() {
        let map = ConnectionMap()
        let row = ConnectionMap.ProcessRow(name: "Safari", pid: 7, connections: [.init(proto: "tcp4", local: "a", remoteHost: "1.2.3.4", remotePort: "443", state: "")])
        var changes = 0
        let token = map.objectWillChange.sink { changes += 1 }
        map.take([row])
        XCTAssertTrue(map.processes.isEmpty)
        XCTAssertEqual(changes, 0)
        map.startViewing(following: AOMScreenUse(workspace: NotificationCenter(), session: NotificationCenter()))
        defer { map.stopViewing() }
        map.take([row])
        map.take([row])
        XCTAssertEqual(map.processes, [row])
        XCTAssertEqual(changes, 1)
        map.take(nil)
        map.take(nil)
        XCTAssertEqual(changes, 2, "a problem is said once")
        XCTAssertEqual(map.processes, [row])
        token.cancel()
    }

    /// 12-26: the power source is followed only while Keep Awake can make something of it.
    func testKeepAwakeFollowsThePowerOnlyWhenItMatters() {
        XCTAssertFalse(KeepAwakeRules.followsPower(whileExternalDisplay: false, hasSession: false, batteryFloor: 20))
        XCTAssertFalse(KeepAwakeRules.followsPower(whileExternalDisplay: false, hasSession: true, batteryFloor: 0))
        XCTAssertTrue(KeepAwakeRules.followsPower(whileExternalDisplay: false, hasSession: true, batteryFloor: 20))
        XCTAssertTrue(KeepAwakeRules.followsPower(whileExternalDisplay: true, hasSession: false, batteryFloor: 0))
    }

    private final class CalmFan: SMCWriting {
        var values = ["F0Md": SMCValue(type: "ui8 ", bytes: [0])]
        func read(_ key: String) throws -> SMCValue {
            guard let value = values[key] else { throw HardwareControlError.unavailable(key) }
            return value
        }
        func write(_ key: String, value: SMCValue) throws { values[key] = value }
    }

    /// 12-33: the helper's journal is written when something was taken or given back, not each time it looks.
    func testTheHardwareJournalIsWrittenOnlyForAChange() throws {
        let journal = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92-journal-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: journal) }
        let fan = CalmFan(), session = try SMCWriteSession(smc: fan, journal: journal)
        try session.restore()
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        try session.write("F0Md", SMCValue(type: "ui8 ", bytes: [1]))
        XCTAssertTrue(session.owns("F0Md"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: journal.path)
        try session.restore(keys: ["F1Md"])
        let written = try FileManager.default.attributesOfItem(atPath: journal.path)[.modificationDate] as? Date
        XCTAssertEqual(written, Date(timeIntervalSince1970: 0))
        try session.restore()
        XCTAssertEqual(fan.values["F0Md"], SMCValue(type: "ui8 ", bytes: [0]))
        XCTAssertFalse(session.owns("F0Md"))
        let entries = try PropertyListDecoder().decode([String: SMCWriteSession.Entry].self, from: Data(contentsOf: journal))
        XCTAssertTrue(entries.isEmpty)
    }

    /// 12-15, 12-32: a hardware reading brings only what it is for and leaves the rest as it was.
    func testAHardwareReadingBringsOnlyWhatItIsFor() {
        let battery = HardwareReader().sample(sensors: false, battery: [
            "CurrentCapacity": 80, "MaxCapacity": 100, "Temperature": 3_050, "Voltage": 12_000,
            "InstantAmperage": NSNumber(value: UInt64(bitPattern: -500)), "ExternalConnected": true, "IsCharging": false,
        ])
        XCTAssertTrue(battery.sensors.isEmpty)
        XCTAssertNil(battery.fanCount)
        XCTAssertEqual(battery.batteryPercent, 80)
        XCTAssertEqual(battery.batteryTemperature, 30.5)
        XCTAssertEqual(battery.batteryWatts, -6)
        XCTAssertTrue(battery.onAC)
        var last = HardwareSample()
        last.sensors = [.init(id: "Tp09", name: "CPU sensor", value: 50, unit: "°C")]
        last.fanCount = 0
        last.batteryPercent = 70
        let whole = battery.completed(from: last, having: [.battery, .limit])
        XCTAssertEqual(whole.sensors, last.sensors)
        XCTAssertEqual(whole.fanCount, 0)
        XCTAssertEqual(whole.batteryPercent, 80)
        XCTAssertEqual(HardwareSample().completed(from: last, having: .sensors).batteryPercent, 70)
    }

    /// 12-14: the sensors are read often only near the alert's temperature or with a fan set by hand.
    func testSensorsAreReadOftenOnlyWhenAnAlertIsNear() {
        func interval(_ metric: SensorMenuMetric, alerts: Bool = false, cpu: Double? = nil, byHand: Bool = false, screen: Bool = true) -> TimeInterval? {
            SensorHistory.interval(metric: metric, alerts: alerts, cpu: cpu, threshold: 95, fanByHand: byHand, screenInUse: screen)
        }
        XCTAssertNil(interval(.off))
        XCTAssertEqual(interval(.temperature, cpu: 99), 30)
        XCTAssertNil(interval(.temperature, screen: false))
        XCTAssertEqual(interval(.off, alerts: true, cpu: 60, screen: false), 30, "alerts go on without anybody at the screen")
        XCTAssertEqual(interval(.off, alerts: true, cpu: 85), 8)
        XCTAssertEqual(interval(.off, alerts: true, byHand: true), 8)
        XCTAssertEqual(SensorHistory.parts(metric: .charging, alerts: false), .battery)
        XCTAssertEqual(SensorHistory.parts(metric: .fan, alerts: false), .sensors)
        XCTAssertEqual(SensorHistory.parts(metric: .charging, alerts: true), [.sensors, .battery])
        XCTAssertEqual(SensorHistory.parts(metric: .off, alerts: false), [])
    }

    func testLockedSensorMenuLeavesOnlySafetyProbesRunning() {
        for metric in SensorMenuMetric.allCases {
            XCTAssertEqual(SensorHistory.parts(metric: metric, alerts: false, screenInUse: false), [])
            XCTAssertEqual(SensorHistory.parts(metric: metric, alerts: true, screenInUse: false), .sensors)
        }
    }

    /// 12-21: a file too small to stay in the map is summed without an entry, and the folder reads the same.
    func testSmallFilesAreSummedWithoutAnEntry() {
        let folder = URL(fileURLWithPath: "/tmp/map", isDirectory: true)
        func file(_ index: Int, _ size: Int64) -> StorageNode { StorageNode(name: "f\(index)", url: folder.appendingPathComponent("f\(index)"), kind: .file, size: size, fileCount: 1) }
        let sizes: [Int64] = (0..<12).map { 900 + Int64($0) } + [5, 950, 40, 7, 899, 100]
        var plain = TopItems(keep: 120), quick = TopItems(keep: 120)
        plain.floor = 100
        quick.floor = 100
        var made = 0
        for (index, size) in sizes.enumerated() {
            plain.add(file(index, size))
            quick.addFile(size: size, under: 100) { made += 1; return file(index, size) }
        }
        XCTAssertEqual(made, 15)
        XCTAssertEqual(quick.sortedKept.map(\.name), plain.sortedKept.map(\.name))
        XCTAssertEqual([quick.totalSize, plain.totalSize], [sizes.reduce(0, +), sizes.reduce(0, +)])
        let folders = [quick, plain].map { items -> StorageNode in
            let node = StorageNode(name: "map", url: folder, kind: .folder)
            node.finish(items, unreadable: false, unreadableHere: 0)
            return node
        }
        XCTAssertEqual(folders[0].children.map(\.name), folders[1].children.map(\.name))
        XCTAssertEqual(folders[0].children.last?.kind, .smallerItems(3))
        XCTAssertEqual(folders[0].children.last?.size, 52)
        XCTAssertEqual(folders[0].fileCount, 18)
    }

    /// 12-29: the scan reads when each file was changed, so By Age asks the disk nothing while it draws.
    func testTheStorageMapKnowsWhenItsFilesWereChanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92-map-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("old.bin"), changed = Date(timeIntervalSince1970: 1_000_000)
        try Data(count: 20_000).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: old.path)
        let scan = try XCTUnwrap(StorageMap.scan(folder))
        XCTAssertEqual(scan.root.children.first?.modified, changed)
        XCTAssertEqual(StorageColoring.age(of: scan.root.children.first?.modified), .older)
    }

    /// 12-30: macOS's store tells of network services, and tells nothing after stop.
    func testNetworkServicesAreWatched() throws {
        let watch = try XCTUnwrap(NetworkServiceWatch { XCTFail("nothing may be told after stop") })
        watch.stop()
        watch.stop()
        for key in NetworkServiceWatch.keys {
            let pattern = try NSRegularExpression(pattern: "^" + key + "$")
            let path = "State:/Network/Service/FB2D4BFB-7674-4BF8-8B57-98D4E7E5C8FA/VPN"
            let hits = pattern.numberOfMatches(in: path, range: NSRange(path.startIndex..., in: path))
            XCTAssertEqual(hits, key.hasPrefix("State:") ? 1 : 0)
        }
    }

    /// 12-31: brew's output is an object of its own, so a line of it doesn't draw the lists again.
    @MainActor
    func testHomebrewsOutputDoesNotChangeItsLists() {
        let model = HomebrewModel()
        var redraws = 0
        let following = model.objectWillChange.sink { redraws += 1 }
        for index in 0..<700 { model.log.append("line \(index)", isError: index == 699) }
        model.log.append("   ", isError: false)
        model.log.flush()
        XCTAssertEqual(redraws, 0)
        XCTAssertEqual(model.log.lines.count, HomebrewLog.limit)
        XCTAssertEqual(model.log.lines.last, .init(id: 699, text: "line 699", isError: true))
        model.log.clear()
        XCTAssertTrue(model.log.lines.isEmpty)
        following.cancel()
    }

    /// 12-38: a reading between two gaps is a dot of its own; the others are on a line.
    func testAReadingBetweenGapsStandsAlone() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func sample(_ endAgo: Double) -> SystemStatusMonitor.CPUSample {
            .init(start: now.addingTimeInterval(-endAgo - 2), end: now.addingTimeInterval(-endAgo), percent: 10)
        }
        let points = SystemCPUChart.points([sample(40), sample(20), sample(18), sample(16), sample(0)], now: now)
        XCTAssertEqual(points.map(\.run), [0, 1, 1, 1, 2])
        XCTAssertEqual(points.map(\.isAlone), [true, false, false, false, true])
    }

    /// 12-19: the hotspot's usage is written when bytes came or a day began, and old days go then.
    func testHotspotUsageIsKeptOnlyWhenItChanged() {
        let kept: [String: UInt64] = ["2026-11-20": 5, "2026-12-23": 7, "2026-12-24": 100]
        XCTAssertNil(HotspotSaverLogic.usage(kept, adding: 0, on: "2026-12-24", oldest: "2026-11-24"))
        XCTAssertEqual(HotspotSaverLogic.usage(kept, adding: 20, on: "2026-12-24", oldest: "2026-11-24"),
                       ["2026-11-20": 5, "2026-12-23": 7, "2026-12-24": 120])
        XCTAssertEqual(HotspotSaverLogic.usage(kept, adding: 0, on: "2026-12-25", oldest: "2026-11-25"),
                       ["2026-12-23": 7, "2026-12-24": 100, "2026-12-25": 0])
    }
}
