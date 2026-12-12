import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceHubUXTests: XCTestCase {
    func testLaptopRailFitsOneToolColumnButNeverReservesHiddenSpace() {
        let minimum = 370 + AOMHomeView.railWidth + AOMSpace.sectionGap
        XCTAssertFalse(WorkspaceHubLayout.showsRail(contentWidth: minimum - 1, railWidth: AOMHomeView.railWidth, hasContent: true))
        XCTAssertTrue(WorkspaceHubLayout.showsRail(contentWidth: minimum, railWidth: AOMHomeView.railWidth, hasContent: true))
        XCTAssertTrue(WorkspaceHubLayout.showsRail(contentWidth: 720, railWidth: AOMHomeView.railWidth, hasContent: true))
        XCTAssertFalse(WorkspaceHubLayout.showsRail(contentWidth: 1180, railWidth: AOMHomeView.railWidth, hasContent: false))
    }

    func testLiveCommandsNameTheirActualEffectAndRejectReversedActions() {
        let focus = WorkspaceCommand(.focusSession, recording: false, focusing: true, muted: false)
        XCTAssertEqual(focus.title, "End Focus Session")
        XCTAssertFalse(focus.matches(recording: false, focusing: false, muted: false))
        XCTAssertTrue(focus.matches(recording: true, focusing: true, muted: true))
        let mic = WorkspaceCommand(.muteMicrophone, recording: false, focusing: false, muted: true)
        XCTAssertEqual(mic.title, "Unmute Microphone")
        XCTAssertFalse(mic.matches(recording: false, focusing: false, muted: false))
        let recording = WorkspaceCommand(.recordScreen, recording: true, focusing: false, muted: false)
        XCTAssertEqual(recording.title, "Stop Recording")
        XCTAssertFalse(recording.matches(recording: false, focusing: false, muted: false))
        let capture = WorkspaceCommand(.captureArea, recording: false, focusing: false, muted: false)
        XCTAssertTrue(capture.matches(recording: true, focusing: true, muted: true))
        XCTAssertEqual(capture.title, WorkspaceQuickActionKind.captureArea.title)
    }

    func testHiddenSuggestionSurvivesReloadWithoutHidingTheTool() throws {
        let suite = "WorkspaceHubUXTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let layout = AOMWorkspaceLayout(defaults: defaults)
        layout.setHidden("suggest.tiling", true)
        let restored = AOMWorkspaceLayout(defaults: defaults)
        XCTAssertTrue(restored.hidden.contains("suggest.tiling"))
        XCTAssertTrue(restored.shows(.tiling))
        restored.reset()
        XCTAssertTrue(restored.isDefault)
    }
}
