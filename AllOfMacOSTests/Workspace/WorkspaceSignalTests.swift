import Combine
import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceSignalTests: XCTestCase {
    func testClipboardTicksDoNotInvalidateEitherViewUntilDisplayedMinuteChanges() async {
        let store = ClipboardStore()
        await store.ready()
        store.paused = true
        store.pauseRemainingSeconds = 120
        let status = WorkspaceValueProjection(clipboard: store, recorder: ScreenRecordingService.shared)
        let badge = WorkspaceValueProjection<AOMSidebarSignal?>(initial: nil,
            publisher: WorkspaceHistoryState.changes(store), project: AOMSidebarSignal.history)
        XCTAssertEqual(status.value.clipboardPauseMinutes, 2)
        XCTAssertEqual(badge.value?.text, "Paused")
        var statusChanges = 0
        var badgeChanges = 0
        let first = status.objectWillChange.sink { statusChanges += 1 }
        let second = badge.objectWillChange.sink { badgeChanges += 1 }
        defer { first.cancel(); second.cancel() }
        for second in (61..<120).reversed() { store.pauseRemainingSeconds = second }
        for _ in 0..<100 { store.objectWillChange.send() }
        XCTAssertEqual(statusChanges, 0)
        XCTAssertEqual(badgeChanges, 0)
        store.pauseRemainingSeconds = 60
        XCTAssertEqual(statusChanges, 1)
        XCTAssertEqual(status.value.clipboardPauseMinutes, 1)
        XCTAssertEqual(badgeChanges, 0)
        store.settings.enabled = false
        XCTAssertEqual(badgeChanges, 1)
        XCTAssertEqual(badge.value?.text, "History off")
        XCTAssertEqual(status.value.history.status(engineOn: true), .historyOff)
        XCTAssertEqual(status.value.history.status(engineOn: false), .pausedWithAOM)
        store.resume()
        XCTAssertEqual(badgeChanges, 1, "Resume cannot silently turn history back on")
    }

    func testStorageFailuresReachTheSidebarBeforeTheHistoryPauseNotice() {
        var history = WorkspaceHistoryState(paused: true, storage: .transientFailure)
        XCTAssertEqual(AOMSidebarSignal.history(history)?.text, "Locked")
        XCTAssertFalse(history.status(engineOn: true).isSaving)
        history.storage = .unreadableArchive
        XCTAssertEqual(AOMSidebarSignal.history(history)?.text, "Review")
        history.storage = .ok
        XCTAssertEqual(AOMSidebarSignal.history(history)?.text, "Paused")
        history.paused = false
        XCTAssertNil(AOMSidebarSignal.history(history))
        XCTAssertTrue(history.status(engineOn: true).isSaving)
    }

    func testRecordingAndAudioBadgesRepresentActiveRoutesNotSavedEffects() {
        XCTAssertNil(AOMSidebarSignal.recording(active: false, paused: true))
        XCTAssertEqual(AOMSidebarSignal.recording(active: true, paused: true)?.text, "Paused")
        XCTAssertEqual(AOMSidebarSignal.recording(active: true, paused: false)?.detail, "Recording screen")
        let audio = AOMSidebarSignal.audio
        XCTAssertEqual(audio(false, true, true, true)?.text, "Mixing off")
        XCTAssertEqual(audio(true, true, true, true)?.text, "Direct")
        XCTAssertEqual(audio(true, false, true, true)?.text, "AirPlay")
        XCTAssertEqual(audio(true, false, false, true)?.text, "Effects")
        XCTAssertNil(audio(true, false, false, false))
    }
}
