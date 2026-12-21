import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceHubUXTests: XCTestCase {

    func testHiddenToolsAndSavedSingleColumnDoNotLeaveHoles() {
        for count in 0...6 {
            XCTAssertEqual(WorkspaceHubLayout.toolColumns(width: 1180, count: count, singleColumn: true), 1)
        }
        XCTAssertEqual(WorkspaceHubLayout.toolColumns(width: 1180, count: 1, singleColumn: false), 1)
        XCTAssertEqual(WorkspaceHubLayout.toolColumns(width: 1180, count: 2, singleColumn: false), 2)
        XCTAssertEqual(WorkspaceHubLayout.toolColumns(width: 1180, count: 3, singleColumn: false), 3)
        XCTAssertEqual(WorkspaceHubLayout.toolColumns(width: 1180, count: 4, singleColumn: false), 2)
    }

    /// 9.0: every settings pane has a tile of its own colours and a symbol
    /// that exists.
    func testSettingsSidebarHasATileForEveryDestination() {
        for category in SettingsCategory.allCases {
            XCTAssertNotNil(category.identity.tint, "\(category.title) has no tile")
            XCTAssertNotNil(NSImage(systemSymbolName: category.identity.symbol, accessibilityDescription: nil), category.title)
        }
    }

    func testLiveCommandsNameTheirActualEffectAndRejectReversedActions() {
        let mic = WorkspaceCommand(.muteMicrophone, recording: false, muted: true)
        XCTAssertEqual(mic.title, "Unmute Microphone")
        XCTAssertFalse(mic.matches(recording: false, muted: false))
        XCTAssertTrue(mic.matches(recording: true, muted: true))
        let recording = WorkspaceCommand(.recordScreen, recording: true, muted: false)
        XCTAssertEqual(recording.title, "Stop Recording")
        XCTAssertFalse(recording.matches(recording: false, muted: false))
        let capture = WorkspaceCommand(.captureArea, recording: false, muted: false)
        XCTAssertTrue(capture.matches(recording: true, muted: true))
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
