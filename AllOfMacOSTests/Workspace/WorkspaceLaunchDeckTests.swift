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

    func testWorkspaceCannotAuthorizeArchiveReplacement() throws {
        let file = AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views/HomeDashboardView.swift")
        let home = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(home.contains(".recoverStorage("))
        XCTAssertTrue(home.contains("notice.perform(openClipboard: { appState.selectedMainTab = .clipboard }"))
        XCTAssertTrue(home.contains("await clipboard.retrySavingNow()"))
    }

    func testDefaultDeckHasFourLaptopRowsAndThreeWideRows() {
        let count = WorkspaceQuickActionKind.allCases.count + 1 // the preview pin
        let margins = AOMSize.sidebarIdeal + 2 * AOMSpace.pageMargin + 1
        let laptop = WorkspaceHubLayout.commandColumns(width: AOMSize.windowMinWidth - margins, count: count)
        let wide = WorkspaceHubLayout.commandColumns(width: 1320 - margins, count: count)
        XCTAssertEqual(laptop, 3)
        XCTAssertEqual(wide, 4)
        XCTAssertEqual((count + laptop - 1) / laptop, 4)
        XCTAssertEqual((count + wide - 1) / wide, 3)
    }

    func testActionWidthBudgetIncludesTheGroupInsetsAndEveryGap() {
        let minimum = 3 * (AOMSize.toolCardMin + AOMSpace.x5) + 2 * AOMSpace.x1 + 2 * AOMSpace.x2
        XCTAssertEqual(WorkspaceHubLayout.commandColumns(width: minimum - 1, count: 10), 2)
        XCTAssertEqual(WorkspaceHubLayout.commandColumns(width: minimum, count: 10), 3)
        XCTAssertEqual(WorkspaceHubLayout.commandColumns(width: 0, count: 0), 1)
        XCTAssertEqual(WorkspaceHubLayout.commandColumns(width: 1180, count: 1), 1)
        XCTAssertEqual(WorkspaceHubLayout.commandColumns(width: 1180, count: 2), 2)
        XCTAssertEqual(WorkspaceHubLayout.commandColumns(width: 1180, count: 80), 4)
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
            .windowSwitcher, .captureArea, .captureWindow, .copyText,
            .clipboardHistory, .measureScreen, .dropShelf, .focusSession, .muteMicrophone
        ]
        XCTAssertEqual(restored.visibleQuickActions, expected)
        let fourColumns = WorkspaceHubLayout.commandColumns(width: 1043, count: expected.count)
        let threeColumns = WorkspaceHubLayout.commandColumns(width: 703, count: expected.count)
        // The same command starts a different row on resize. Moving it one
        // step earlier still uses the visible sequence, not the hidden slot.
        XCTAssertEqual(restored.visibleQuickActions[fourColumns], .clipboardHistory)
        XCTAssertEqual(restored.visibleQuickActions[threeColumns], .copyText)
        restored.move(.copyText, by: -1)
        XCTAssertEqual(Array(restored.visibleQuickActions.prefix(4)),
                       [.windowSwitcher, .captureArea, .copyText, .captureWindow])
        XCTAssertFalse(restored.visibleQuickActions.contains(.recordScreen))
    }
}
