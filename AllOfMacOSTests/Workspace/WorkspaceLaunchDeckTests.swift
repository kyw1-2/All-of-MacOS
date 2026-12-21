import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceLaunchDeckTests: XCTestCase {
    func testUnreadableHistoryOnlyOpensClipboardForReview() throws {
        for loading in [false, true] {
            let notice = try XCTUnwrap(WorkspaceStorageNotice(status: .unreadableArchive, loading: loading))
            XCTAssertEqual(notice, .review)
            XCTAssertEqual(notice.actionTitle, "Open Clipboard")
            var opened = 0
            notice.perform(openClipboard: { opened += 1 }, retry: { XCTFail("Unreadable history cannot be retried") })
            XCTAssertEqual(opened, 1)
            XCTAssertNil(WorkspaceStorageNotice(status: .ok, loading: loading))
        }
    }

    func testRetryIsOnlyOfferedForAnIdleTransientFailure() throws {
        let locked = try XCTUnwrap(WorkspaceStorageNotice(status: .transientFailure, loading: false))
        let reading = try XCTUnwrap(WorkspaceStorageNotice(status: .transientFailure, loading: true))
        XCTAssertEqual(locked.actionTitle, "Try Again")
        XCTAssertEqual(reading.actionTitle, "Open Clipboard")
        var retried = 0
        var opened = 0
        locked.perform(openClipboard: { opened += 1 }, retry: { retried += 1 })
        reading.perform(openClipboard: { opened += 1 }, retry: { retried += 1 })
        XCTAssertEqual(retried, 1)
        XCTAssertEqual(opened, 1)
    }

    func testCustomOrderAndHiddenCommandsSurviveColumnChanges() throws {
        let name = "WorkspaceLaunchDeckTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let layout = AOMWorkspaceLayout(defaults: defaults)
        layout.move(.windowSwitcher, before: .captureArea)
        layout.setHidden(WorkspaceQuickActionKind.recordScreen.layoutID, true)
        let restored = AOMWorkspaceLayout(defaults: defaults)
        let expected: [WorkspaceQuickActionKind] = [
            .windowSwitcher, .captureArea, .copyText, .clipboardHistory,
            .dropShelf, .captureWindow, .measureScreen, .muteMicrophone
        ]
        XCTAssertEqual(restored.visibleQuickActions, expected)
        // Moving an action one step earlier uses the visible sequence, not
        // the hidden slot.
        restored.move(.clipboardHistory, by: -1)
        XCTAssertEqual(Array(restored.visibleQuickActions.prefix(4)),
                       [.windowSwitcher, .captureArea, .clipboardHistory, .copyText])
        XCTAssertFalse(restored.visibleQuickActions.contains(.recordScreen))
    }
}
