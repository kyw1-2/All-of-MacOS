import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.19 idle-cost pass: timers that ran all day for nothing now wake only as
/// often as their state needs.
@MainActor
final class AOM819IdleCostTests: XCTestCase {
    func testFileWatcherBacksOffWhileTheFolderIsMissing() {
        // A watched folder catches the file appearing, so a missing file polls slowly.
        XCTAssertEqual(FileWatcherPolling.interval(fileArmed: true, parentArmed: true), 30)
        XCTAssertEqual(FileWatcherPolling.interval(fileArmed: false, parentArmed: true), 30)
        // A missing folder starts at 1 s and doubles to a 30 s ceiling.
        XCTAssertEqual(FileWatcherPolling.interval(fileArmed: false, parentArmed: false, missedChecks: 0), 1)
        XCTAssertEqual(FileWatcherPolling.interval(fileArmed: false, parentArmed: false, missedChecks: 1), 2)
        XCTAssertEqual(FileWatcherPolling.interval(fileArmed: false, parentArmed: false, missedChecks: 3), 8)
        XCTAssertEqual(FileWatcherPolling.interval(fileArmed: false, parentArmed: false, missedChecks: 40), 30)
        XCTAssertEqual(FileWatcherPolling.interval(fileArmed: false, parentArmed: false, missedChecks: -1), 1)
    }

    @available(macOS 14.2, *)
    func testAudioBackstopWakesOnlyAsOftenAsItsStateNeeds() {
        // A session that plays keeps the watchdog's 2 s pace.
        XCTAssertEqual(AppAudioEngine.backstopDelay(enabled: true, sleeping: false, playing: true, sinceSync: 0), 2)
        // None, or only silent ones (9.2): the next tick is the next 20 s
        // sweep, never sooner than 2 s.
        XCTAssertEqual(AppAudioEngine.backstopDelay(enabled: true, sleeping: false, playing: false, sinceSync: 0), 20)
        XCTAssertEqual(AppAudioEngine.backstopDelay(enabled: true, sleeping: false, playing: false, sinceSync: 15), 5)
        XCTAssertEqual(AppAudioEngine.backstopDelay(enabled: true, sleeping: false, playing: false, sinceSync: 19.5), 2)
        XCTAssertEqual(AppAudioEngine.backstopDelay(enabled: true, sleeping: false, playing: false, sinceSync: 600), 2)
        // 9.2: without a session, a minute.
        XCTAssertEqual(AppAudioEngine.backstopDelay(enabled: true, sleeping: false, playing: false, sessions: false, sinceSync: 0), 60)
        // App Audio off or asleep: no tick at all.
        XCTAssertNil(AppAudioEngine.backstopDelay(enabled: false, sleeping: false, playing: false, sinceSync: 0))
        XCTAssertNil(AppAudioEngine.backstopDelay(enabled: true, sleeping: true, playing: true, sinceSync: 0))
    }

    func testPermissionWatchdogIdlesSlowlyWhileGranted() {
        XCTAssertGreaterThanOrEqual(PermissionWatchdog.grantedInterval, 60)
    }

    func testTagCountsAreCachedPerRevisionAndFollowEdits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom819-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder.appendingPathComponent("Clipboard", isDirectory: true))
        await store.ready()
        let item = try XCTUnwrap(store.createTextItem("receipt 42"))
        XCTAssertTrue(store.tagCounts.isEmpty)
        store.setTags(entryID: item.id, tags: ["receipt"])
        XCTAssertEqual(store.tagCounts.first?.tag, "receipt")
        XCTAssertEqual(store.tagCounts.first?.count, 1)
    }
}
