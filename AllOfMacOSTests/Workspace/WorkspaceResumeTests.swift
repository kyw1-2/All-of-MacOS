import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceResumeTests: XCTestCase {
    private func suppression(now: @escaping () -> Date = Date.init) -> TriggerSuppression {
        TriggerSuppression(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "WorkspaceResume"),
                           now: now, schedulesExpiry: false)
    }

    func testResumeAutomationsEndsOnlyTheShownPause() throws {
        let service = suppression()
        service.pauseApp("local.example.one")
        service.pause(for: 30)
        let displayed = try XCTUnwrap(service.globalPause)
        let hero = WorkspaceHeroState.automationsPaused(displayed)
        XCTAssertEqual(hero.sentence, "Automations are paused")
        XCTAssertNotEqual(hero.sentence, WorkspaceHeroState.paused(detail: nil).sentence)
        XCTAssertFalse(hero.canUseInlineSummary)
        XCTAssertTrue(service.resumeGlobalPause(matching: displayed))
        XCTAssertFalse(service.isPaused)
        XCTAssertTrue(service.isPaused(forApp: "local.example.one"))
        XCTAssertFalse(service.resumeGlobalPause(matching: displayed))
    }

    func testSameLookingNewPauseOrRecordingLockInvalidatesResume() throws {
        let service = suppression()
        service.pauseUntilResumed()
        let stale = try XCTUnwrap(service.globalPause)
        service.endIndefinitePause()
        service.pauseUntilResumed()
        XCTAssertFalse(service.resumeGlobalPause(matching: stale))
        let locked = try XCTUnwrap(service.snapshotOfGlobalPause(recordingMacro: true))
        XCTAssertTrue(locked.detail.contains("recording"))
        XCTAssertFalse(service.resumeGlobalPause(matching: locked))
        XCTAssertTrue(service.isPaused)
        let displayed = try XCTUnwrap(service.globalPause)
        service.pauseApp("local.example.two")
        XCTAssertFalse(service.resumeGlobalPause(matching: displayed))
        XCTAssertTrue(service.resumeGlobalPause(matching: try XCTUnwrap(service.globalPause)))
        XCTAssertTrue(service.isPaused(forApp: "local.example.two"))
    }

    func testExpiredTimedPauseLeavesAppExceptionsIntact() throws {
        var now = Date(timeIntervalSinceReferenceDate: 123)
        let service = suppression { now }
        service.pauseApp("local.example.three")
        service.pause(for: 10)
        let displayed = try XCTUnwrap(service.globalPause)
        let stored = service.pause
        now.addTimeInterval(10)
        XCTAssertNil(service.globalPause, "The exact deadline is already expired")
        XCTAssertFalse(service.resumeGlobalPause(matching: displayed))
        XCTAssertEqual(service.pause, stored, "Rendering at expiry must not mutate a published value")
        service.refresh()
        XCTAssertNil(service.pause.until)
        XCTAssertTrue(service.isPaused(forApp: "local.example.three"))
        XCTAssertNil(service.globalPause)
    }

    func testStaleHistoryCommandCannotResumeWhenDisabledOrUnavailable() async {
        let store = ClipboardStore()
        await store.ready()
        store.paused = true
        WorkspaceHistoryState.setCollection(true, in: store, engineOn: false)
        XCTAssertTrue(store.paused)
        store.settings.enabled = false
        WorkspaceHistoryState.setCollection(true, in: store, engineOn: true)
        XCTAssertTrue(store.paused)
        store.settings.enabled = true
        WorkspaceHistoryState.setCollection(true, in: store, engineOn: true)
        XCTAssertFalse(store.paused)
        for var history in [WorkspaceHistoryState(loading: true),
                            WorkspaceHistoryState(storage: .transientFailure),
                            WorkspaceHistoryState(storage: .unreadableArchive)] {
            XCTAssertTrue(history.allowsCollection(false, engineOn: true), "Still allow stopping in-memory collection")
            history.paused = true
            XCTAssertFalse(history.allowsCollection(true, engineOn: true))
        }
    }
}
