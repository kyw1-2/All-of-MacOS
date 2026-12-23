import AppKit
import Combine
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 15): the main window's frame, its sidebar and Settings.
@MainActor
final class AOM92ShellTests: XCTestCase {
    /// 15-33: a small window doesn't overrule the row size of System Settings.
    func testAChosenLargeSidebarStaysLargeInASmallWindow() {
        XCTAssertTrue(AOMSidebar.isShort(height: 640))
        XCTAssertFalse(AOMSidebar.isShort(height: 800))
        XCTAssertTrue(AOMSidebar.usesSmallRows(isShort: true, chosen: .medium))
        XCTAssertTrue(AOMSidebar.usesSmallRows(isShort: true, chosen: .small))
        XCTAssertFalse(AOMSidebar.usesSmallRows(isShort: true, chosen: .large))
        XCTAssertFalse(AOMSidebar.usesSmallRows(isShort: false, chosen: .medium))
    }

    /// 15-31: the group of the selected page folds too, and opens again for the next page chosen in it.
    func testTheGroupOfTheSelectedPageFolds() {
        var folding = AOMSidebarFolding(raw: "make")
        XCTAssertFalse(folding.isOpen(.make))
        XCTAssertTrue(folding.isOpen(.run))
        folding.show(.make)
        XCTAssertTrue(folding.isOpen(.make), "its page was chosen")
        XCTAssertEqual(folding.raw, "make", "still a folded group for the next launch")
        folding.set(.make, open: false)
        XCTAssertFalse(folding.isOpen(.make))
        folding.show(.make)
        XCTAssertTrue(folding.isOpen(.make))
        folding.show(.run)
        XCTAssertFalse(folding.isOpen(.make), "the page chosen now is in another group")
        folding.show(nil)
        XCTAssertNil(folding.opened)
        folding.set(.run, open: false)
        folding.set(.make, open: true)
        XCTAssertEqual(folding.raw, "run")
        XCTAssertEqual(AOMSidebarFolding(raw: "").raw, "")
    }

    /// 15-24: the search command's key follows the capture and clipboard shortcuts too.
    func testTheSearchKeyStepsAsideForAChangedClipboardShortcut() async throws {
        let model = AOMPaletteShortcutModel(), shortcuts = ClipboardShortcuts.shared
        let before = shortcuts.shortcut(for: .pause)
        defer { shortcuts.setShortcut(before, for: .pause) }
        let appState = AppState()
        model.follow(appState)
        let usual = model.shortcut
        shortcuts.setShortcut(usual, for: .pause)
        for _ in 0..<50 where model.shortcut == usual { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotEqual(model.shortcut, usual)
        shortcuts.setShortcut(before, for: .pause)
        for _ in 0..<50 where model.shortcut != usual { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.shortcut, usual)
    }
}
