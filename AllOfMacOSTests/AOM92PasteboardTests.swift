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
}
