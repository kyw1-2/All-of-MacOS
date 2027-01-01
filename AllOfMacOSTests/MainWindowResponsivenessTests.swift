import XCTest
import Combine
import os
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class MainWindowResponsivenessTests: XCTestCase {
    func testUnityAndInvalidSoftwareGainNeverQueryHardware() {
        for value in [1.0, 2, Double.nan, Double.infinity, -Double.infinity] {
            XCTAssertEqual(AudioOutputService.resolvedSoftwareGain(value) {
                XCTFail("Unity must not query HAL capabilities")
                return true
            }, 1)
        }
    }

    func testAttenuationPreservesUnsupportedAndMuteBehavior() {
        XCTAssertEqual(AudioOutputService.resolvedSoftwareGain(0.4) { true }, 0.4)
        XCTAssertEqual(AudioOutputService.resolvedSoftwareGain(0.4) { false }, 1)
        XCTAssertEqual(AudioOutputService.resolvedSoftwareGain(-1) { true }, 0)
        XCTAssertEqual(AudioOutputService.resolvedSoftwareGain(0) { false }, 1)
    }

    /// 3.4.43: 3.4.42 deadlocked in applicationWillTerminate. The flush waited
    /// for its I/O queue while that queue's `defaults.set` posted a change
    /// notification to a `queue: .main` observer, which waited for main.
    func testFlushWithMainQueueDefaultsObserverCompletesAndPersists() throws {
        let suite = "com.kyw.allofmacos.tests.statistics.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var changes = 0
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                              object: defaults, queue: .main) { _ in changes += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        let stats = GestureStatistics(defaults: defaults)
        stats.recordFire("swipe")
        stats.flushPendingWrites()
        stats.recordFire("swipe")
        stats.flushPendingWrites()
        XCTAssertGreaterThan(changes, 0)
        XCTAssertEqual(GestureStatistics(defaults: defaults).totalFired, 2)
    }

    func testStatisticsDoNotFlushOverDamagedOrUnreadableFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "Statistics.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = root.appendingPathComponent("stats.json")
        let old = Data(#"{"total":5,"fired":2,"start":0,"recentEvents":[],"summary":{"tap":{"gesture":"tap","totalCount":5,"firedCount":2,"lastDetected":1}}}"#.utf8)
        try old.write(to: file)
        let prior = GestureStatistics(defaults: defaults, fileURL: file)
        XCTAssertEqual(prior.totalFired, 2)
        XCTAssertEqual(prior.lastFired("tap"), Date(timeIntervalSinceReferenceDate: 1))
        let broken = old.dropLast()
        try broken.write(to: file)
        let next = GestureStatistics(defaults: defaults, fileURL: file)
        next.recordFire("new")
        next.flushPendingWrites()
        let names = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let aside = try XCTUnwrap(names.first { $0.lastPathComponent.contains("unreadable") })
        XCTAssertEqual(try Data(contentsOf: aside), broken)
        XCTAssertEqual(GestureStatistics(defaults: defaults, fileURL: file).totalFired, 1)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let blocked = GestureStatistics(defaults: defaults, fileURL: file)
        try FileManager.default.removeItem(at: file)
        try old.write(to: file)
        blocked.flushPendingWrites()
        XCTAssertEqual(try Data(contentsOf: file), old)
    }

    /// 07-7: a gesture nothing listens to is counted, and written with the
    /// next one that matters.
    func testAGestureNothingListensToWritesNothing() throws {
        let suite = "com.kyw.allofmacos.tests.statistics.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let stats = GestureStatistics(defaults: defaults)
        for _ in 0..<3 { stats.recordDetection("Two-Finger Tap", isBound: false) }
        XCTAssertFalse(stats.hasSaveScheduled)
        XCTAssertEqual(stats.totalGestures, 3)
        XCTAssertEqual(stats.events.count, 3)
        stats.recordDetection("Three-Finger Tap")
        XCTAssertTrue(stats.hasSaveScheduled)
        XCTAssertGreaterThanOrEqual(GestureStatistics.saveInterval, 30)
        stats.flushPendingWrites()
        XCTAssertFalse(stats.hasSaveScheduled)
        XCTAssertEqual(GestureStatistics(defaults: defaults).totalGestures, 4)
    }

    /// 3.4.44: the key-remap give-back at quit stored the owned pairs with
    /// `UserDefaults.set` on its own queue while main waited in `queue.sync`,
    /// the same shape as the 3.4.42 hang. The store must now run on main,
    /// after hidutil, with a `queue: .main` defaults observer present.
    func testKeyRemapGiveBackStoresOnMainWithMainQueueObserver() throws {
        let suite = "com.kyw.allofmacos.tests.remap.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var changes = 0
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                              object: defaults, queue: .main) { _ in changes += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        var owned = [HIDKeyMapping.pair(0x39, 0x6D)]
        var storedOnMain = true
        var calls: [String] = []
        let service = InputRemapService(hidutil: { arguments in
            calls.append(arguments[1]); return arguments[1] == "--get" ? "" : "ok"
        }, loadOwned: { owned }, saveOwned: { pairs in
            storedOnMain = storedOnMain && Thread.isMainThread
            owned = pairs
            defaults.set(try? JSONEncoder().encode(pairs), forKey: "AOMKeyRemapOwnedPairs")
        })
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertTrue(service.giveBackOwnedMappings(timeout: 2))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1)
        XCTAssertTrue(storedOnMain)
        XCTAssertEqual(owned, [])
        XCTAssertEqual(calls, ["--get", "--set"])
        XCTAssertGreaterThan(changes, 0)
    }

    /// A hidutil that never returns must not keep Quit waiting, and the owned
    /// pairs stay recorded so the next launch can still take them back.
    func testKeyRemapGiveBackIsBoundedAndKeepsOwnedPairsOnTimeout() {
        let pairs = [HIDKeyMapping.pair(0x39, 0x6D)]
        var owned = pairs
        // 9.3.1: held until the test is over. It slept for 1 s against a limit
        // of 0.8 s, which a busy Mac can pass by itself.
        let letGo = DispatchSemaphore(value: 0)
        defer { letGo.signal(); letGo.signal() } // --get and --set
        let service = InputRemapService(hidutil: { _ in _ = letGo.wait(timeout: .now() + 10); return "" },
                                        loadOwned: { owned }, saveOwned: { owned = $0 })
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(service.giveBackOwnedMappings(timeout: 0.2))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 5)
        XCTAssertEqual(owned, pairs)
    }

    /// 3.4.44: idle wake-up budgets for the two always-on pollers.
    func testAlwaysOnPollersStayWithinWakeBudget() {
        // 7.24.1: 0.5 s in the background; ⌘C / ⌘X add reads within 300 ms.
        XCTAssertEqual(ClipboardStore.pollInterval(recording: true), 0.5)
        XCTAssertEqual(ClipboardStore.copyFollowUps, [0.04, 0.12, 0.3])
        XCTAssertEqual(ClipboardStore.pollInterval(recording: false), 60)
        // 9.2: with nobody there, six times less often.
        XCTAssertEqual(ClipboardStore.pollInterval(recording: true, idle: 29), 0.5)
        XCTAssertEqual(ClipboardStore.pollInterval(recording: true, idle: 31), 3)
        XCTAssertEqual(ClipboardStore.pollInterval(recording: true, idle: 0, screenInUse: false), 3)
        XCTAssertEqual(ClipboardStore.pollInterval(recording: false, idle: 900, screenInUse: false), 60)
        XCTAssertGreaterThanOrEqual(SecureInputHotKeys.pollInterval, 0.5)
    }

    /// 3.4.44: the master-switch observation fires for its own key only and
    /// delivers on main asynchronously, so a background writer never waits.
    func testAutomationGateObservationIgnoresOtherKeysAndDeliversOnMain() throws {
        let suite = "com.kyw.allofmacos.tests.gate.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var calls = 0
        var onMain = true
        let observation = AutomationGate.observe(defaults) { calls += 1; onMain = onMain && Thread.isMainThread }
        defer { observation.invalidate() }
        let written = expectation(description: "background write returns")
        DispatchQueue.global().async {
            defaults.set(1, forKey: "AOMUnrelatedKey")
            defaults.set(false, forKey: AutomationGate.masterSwitchKey)
            written.fulfill()
        }
        wait(for: [written], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(onMain)
    }

    /// 3.4.44: opening with a missing app on the main thread used to report success.
    func testFolderRulesOpenWithMissingAppFailsOnMain() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("aom-open-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let missing = URL(fileURLWithPath: "/Applications/AOM Missing \(UUID().uuidString).app")
        XCTAssertFalse(FolderRulesLive.open(file, with: missing))
        XCTAssertTrue(FolderRulesLive.isLaunchableApp(URL(fileURLWithPath: "/System/Applications/TextEdit.app")))
    }

    func testSystemReadLeavesMainActorFreeAndDropsStoppedResult() async {
        let started = expectation(description: "background read started")
        let release = DispatchSemaphore(value: 0)
        let monitor = SystemStatusMonitor { previous, _ in
            XCTAssertFalse(Thread.isMainThread)
            started.fulfill()
            _ = release.wait(timeout: .now() + 3)
            var next = previous
            next.uptime = 123
            return .init(snapshot: next, ticks: nil)
        }
        let first = monitor.sample()
        let duplicate = monitor.sample()
        await fulfillment(of: [started], timeout: 5)
        // This executes on MainActor while the reader remains blocked.
        XCTAssertEqual(monitor.snapshot.uptime, 0)
        monitor.stop()
        release.signal()
        await first.value
        await duplicate.value
        XCTAssertEqual(monitor.snapshot.uptime, 0)
    }

    func testSystemSamplingRefreshesSlowFieldsEveryFifthInterval() async {
        let monitor = SystemStatusMonitor { previous, slow in
            var next = previous
            next.uptime += 1
            if slow { next.disk = .init(available: Int64(next.uptime), total: 100) }
            return .init(snapshot: next, ticks: .init(user: UInt64(next.uptime), system: 0, idle: UInt64(next.uptime), nice: 0))
        }
        for _ in 0..<5 { await monitor.sample().value }
        XCTAssertEqual(monitor.disk?.available, 1)
        XCTAssertEqual(monitor.cpuPercent, 50)
        await monitor.sample().value
        XCTAssertEqual(monitor.disk?.available, 6)
        monitor.stop()
        await monitor.sample().value
        XCTAssertEqual(monitor.disk?.available, 7)
    }

    /// A divider at the top of a section card is the pane's edge, not a
    /// separator between rows; only that one is left out.
    func testSectionCardHidesOnlyTheDividerAtItsTop() {
        XCTAssertTrue(AOMSectionCardSpace.isAtTop(CGRect(x: 12, y: 0, width: 300, height: 0.5)))
        XCTAssertTrue(AOMSectionCardSpace.isAtTop(CGRect(x: 12, y: 0.25, width: 300, height: 0.5)))
        XCTAssertFalse(AOMSectionCardSpace.isAtTop(CGRect(x: 12, y: 36, width: 300, height: 0.5)))
    }

    /// The Audio page's Sound effects row reads the alert volume with
    /// AppleScript; that read must run on the alert-volume queue, never on
    /// the main thread, and comes back in the write path's units (percent).
    func testAlertVolumeReadRunsOffTheMainThreadInPercent() async {
        let ranOnMain = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        let percent = await AudioOutputService.loadSystemAlertVolumePercent(read: {
            ranOnMain.withLock { $0 = Thread.isMainThread }
            return 42
        })
        XCTAssertEqual(ranOnMain.withLock { $0 }, false)
        XCTAssertEqual(percent, 42)
        let clamped = await AudioOutputService.loadSystemAlertVolumePercent(read: { 140 })
        XCTAssertEqual(clamped, 100)
        let failed = await AudioOutputService.loadSystemAlertVolumePercent(read: { nil })
        XCTAssertNil(failed)
    }

    /// A row slider draws ticks only up to eleven steps; denser ones slide
    /// freely and round to the step (no dotted rule under the track).
    func testRowSliderTicksOnlyWhenSparseAndRoundsOtherwise() {
        XCTAssertTrue(AOMRowSlider.drawsTicks(range: 0...1, step: 0.1))      // 11 ticks
        XCTAssertFalse(AOMRowSlider.drawsTicks(range: 1...20, step: 1))      // 20
        XCTAssertFalse(AOMRowSlider.drawsTicks(range: 0.05...1, step: 0.05)) // 20
        XCTAssertEqual(AOMRowSlider.snapped(7.4, range: 1...20, step: 1), 7)
        XCTAssertEqual(AOMRowSlider.snapped(25, range: 1...20, step: 1), 20)
        XCTAssertEqual(AOMRowSlider.snapped(0.12, range: 0.05...1, step: 0.05), 0.1, accuracy: 1e-9)
    }
}
