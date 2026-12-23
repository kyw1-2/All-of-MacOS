import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 04-5, 14-3): what Text Actions did to the clipboard on the
/// way to a selection.
@MainActor
final class AOM92PasteboardTests: XCTestCase {
    private func board(_ items: [[String: Data]]) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("AOM92-\(UUID().uuidString)"))
        addTeardownBlock { @MainActor in board.releaseGlobally() }
        PasteboardSnapshot(items: items).restore(to: board)
        return board
    }

    func testAClipboardIsPutAsideUpToALimit() {
        let text = NSPasteboard.PasteboardType.string.rawValue, custom = "com.example.aom-test"
        let board = board([[text: Data("hello".utf8), custom: Data(count: 1_000)], [text: Data("again".utf8)]])
        let whole = PasteboardSnapshot.capture(board)
        XCTAssertEqual(whole.items.count, 2)
        XCTAssertEqual(whole.items[0][custom]?.count, 1_000)
        XCTAssertEqual(PasteboardSnapshot.bounded(board), whole)
        XCTAssertEqual(PasteboardSnapshot.whole(board), whole)
        XCTAssertNil(PasteboardSnapshot.bounded(board, limit: 500), "larger than that isn't copied aside")
        let other = self.board([])
        XCTAssertTrue(whole.restore(to: other))
        XCTAssertEqual(PasteboardSnapshot.capture(other), whole)
    }

    func testOnlyADragThatBeganOnTextPressesCopy() {
        func mayCopy(_ gesture: TextSelectionMonitor.Gesture.Kind?, automatic: Bool = true, text: Bool = false, role: String? = "AXWindow",
                     optedIn: Bool = false) -> Bool {
            TextActionsGate.mayUseCopyFallback(automatic: automatic, gesture: gesture, bundleID: "com.openai.codex",
                                               startedOnText: text, startRole: role, optedIn: optedIn)
        }
        XCTAssertFalse(mayCopy(.drag), "a window was moved")
        XCTAssertFalse(mayCopy(.drag, role: "AXScrollBar", optedIn: true))
        XCTAssertTrue(mayCopy(.drag, text: true, role: "AXStaticText"))
        XCTAssertFalse(mayCopy(.drag, role: nil), "the app doesn't say, and nobody asked for Copy")
        XCTAssertTrue(mayCopy(.drag, role: nil, optedIn: true))
        XCTAssertTrue(mayCopy(.keyboard))
        XCTAssertTrue(mayCopy(nil, automatic: false), "the shortcut asks by hand")
        XCTAssertFalse(mayCopy(.doubleClick, text: true))
    }

    /// 13-15: the copy made in the background is the same one.
    func testAClipboardIsCopiedInTheBackground() async {
        let board = board([[NSPasteboard.PasteboardType.string.rawValue: Data("hello".utf8), "com.example.aom-test": Data(count: 1_000)]])
        let copy = await withCheckedContinuation { continuation in PasteboardSnapshot.capture(board) { continuation.resume(returning: $0) } }
        XCTAssertEqual(copy, PasteboardSnapshot.capture(board))
        XCTAssertEqual(copy?.size, 1_005)
    }

    /// 14-2: a press on a control of the app's own is the end of the look.
    func testAPressOnAControlSelectsNothing() {
        XCTAssertTrue(TextActionsGate.isControl(role: "AXButton", inPage: false))
        XCTAssertTrue(TextActionsGate.isControl(role: "AXScrollBar", inPage: false))
        XCTAssertFalse(TextActionsGate.isControl(role: "AXButton", inPage: true), "a page's button can be a card of text")
        for role in TextActionsGate.textRoles.union(["AXWebArea", "AXGroup", "AXWindow", "AXComboBox", "AXLink", "AXCell"]) {
            XCTAssertFalse(TextActionsGate.isControl(role: role, inPage: false), role)
        }
        XCTAssertFalse(TextActionsGate.isControl(role: nil, inPage: false))
    }
}
