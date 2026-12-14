import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.42.2: the 7.42.1 menu bar and shortcuts report — what runs beside AOM's
/// icon, a panel whose order shows (options in place, Stop and Save first,
/// two named footer actions), and keys that do what the screen shows.
@MainActor
final class AOM7422Tests: XCTestCase {
    // MARK: Decision 2 — one running state and one chosen value

    func testIdleTheIconStandsAlone() {
        XCTAssertNil(AOMMenuBarStatus.live(.init()))
        XCTAssertEqual(AOMMenuBarStatus.title(live: nil, pinned: nil), "")
    }

    func testRecordingWinsThenMicThenPauseThenMeeting() {
        var inputs = AOMMenuBarStatus.Inputs(recordingSeconds: 272, micMuted: true, triggersPaused: true,
                                             meetingMinutes: 12)
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .recording(minutes: 4, paused: false))
        XCTAssertEqual(AOMMenuBarStatus.live(inputs)?.text, "REC 04m")
        inputs.recordingSeconds = nil
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .micMuted)
        inputs.micMuted = false
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .triggersPaused)
        inputs.triggersPaused = false
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .meeting(minutes: 12))
        inputs.meetingMinutes = nil
        XCTAssertNil(AOMMenuBarStatus.live(inputs))
    }

    func testAStateWithItsOwnIconIsNotRepeated() {
        let inputs = AOMMenuBarStatus.Inputs(micMuted: true, micShownElsewhere: true,
                                             meetingMinutes: 12, meetingShownElsewhere: true)
        XCTAssertNil(AOMMenuBarStatus.live(inputs), "the muted-mic icon and the meeting countdown are already in the menu bar")
    }

    func testThePinnedValueFollowsWhatRuns() {
        XCTAssertEqual(AOMMenuBarStatus.title(live: .recording(minutes: 4, paused: false), pinned: "3°"), " REC 04m | 3°")
        XCTAssertEqual(AOMMenuBarStatus.title(live: nil, pinned: "3°"), " 3°")
        XCTAssertEqual(AOMMenuBarStatus.title(live: .focus(minutes: 18, paused: false), pinned: nil), " 18m")
        XCTAssertEqual(AOMMenuBarStatus.Live.recording(minutes: 4, paused: true).text, "REC ❚❚ 04m", "paused is a mark and a word")
    }

    // MARK: Decision 1 — the panel's order

    func testTheHeaderSaysWhenGesturesArePaused() {
        XCTAssertEqual(AOMMenuBarCraftPanel.stateText(engineOn: true, triggersPaused: false), "Running")
        XCTAssertEqual(AOMMenuBarCraftPanel.stateText(engineOn: true, triggersPaused: true), "Running · gestures paused")
        XCTAssertEqual(AOMMenuBarCraftPanel.stateText(engineOn: false, triggersPaused: true), "Paused")
    }

    // MARK: Welcome shortcuts

    func testAKeyAnotherShortcutHoldsMovesWithoutTwoOwners() {
        let capture = WelcomeShortcutTarget.capture(.captureArea)
        let history = WelcomeShortcutTarget.clipboard(.history)
        let savedCapture = capture.current, savedHistory = history.current
        defer { capture.set(savedCapture); history.set(savedHistory) }
        let key = KeyboardShortcut(keyCode: 9, modifiers: [.command, .shift, .option])
        history.set(key)
        capture.set(nil)
        XCTAssertEqual(WelcomeShortcutTarget.owner(of: key, except: capture), history)
        XCTAssertNil(WelcomeShortcutTarget.owner(of: key, except: history), "a row doesn't conflict with itself")
        XCTAssertTrue(WelcomeShortcutTarget.move(key, to: capture, from: history))
        XCTAssertEqual(capture.current, key)
        XCTAssertNil(history.current, "the old holder let go")
        XCTAssertNil(WelcomeShortcutTarget.owner(of: key, except: capture))
    }
}
