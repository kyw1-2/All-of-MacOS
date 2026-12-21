import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceHubUXTests: XCTestCase {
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
        restored.reset()
        XCTAssertTrue(restored.isDefault)
    }
}
