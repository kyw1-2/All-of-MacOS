import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: the launcher's last third, read line by line.
@MainActor
final class AOM931Read18Tests: XCTestCase {
    private typealias Palette = QuickCommandPalette
    private typealias Item = QuickCommandPalette.PaletteItem

    // MARK: Screens

    /// Back in the folder above, its own list is read again; one that is still
    /// there (after a question or Send To) is left as it is.
    func testAFolderIsReadAgainOnceAnotherOneWasOpened() {
        let documents = URL(fileURLWithPath: "/Users/Shared/Documents")
        let inside = URL(fileURLWithPath: "/Users/Shared/Documents/Reports")
        XCTAssertEqual(Palette.folderToRead(.folder(documents), kept: inside), documents)
        XCTAssertEqual(Palette.folderToRead(.folder(documents), kept: nil), documents)
        XCTAssertNil(Palette.folderToRead(.folder(documents), kept: documents))
        XCTAssertNil(Palette.folderToRead(.clipboard, kept: inside))
        XCTAssertNil(Palette.folderToRead(nil, kept: inside))
    }

    // MARK: Rows

    /// Being read or asking for something typed isn't unavailable.
    func testARowThatWaitsSaysSo() {
        func row(_ verb: String, id: String = "r", accessory: String? = nil) -> Item {
            Item(id: id, title: "Row", subtitle: "", icon: "circle", section: .commands,
                 primary: .init(title: verb) {}, accessory: accessory, isDimmed: true)
        }
        XCTAssertEqual(row("Waiting").accessory, "Waiting")
        XCTAssertEqual(row("Wait").disabledLabel, "Waiting")
        XCTAssertEqual(row("Copy").accessory, "Unavailable")
        XCTAssertEqual(row("Protected", id: "proc.1").accessory, "Protected")
        XCTAssertEqual(row("Wait", accessory: "Currency").accessory, "Currency", "its own word stays")
    }

    // MARK: Snippets

    /// The clipboard is put aside only for a paste. That is safe because a
    /// text that is typed when the clipboard could be put back is typed the
    /// same way when it can't.
    func testOnlyAPasteNeedsTheClipboardAside() {
        let long = String(repeating: "word ", count: 60)
        let texts: [(String, Int?)] = [
            ("Hi", nil), ("Hi there", 5), ("a\nb", nil), ("a\nb", 1), (long, nil), (long, 10), (long, 100), (long + "\n" + long, 250),
            (String(repeating: "x", count: 40), nil), (String(repeating: "x", count: 41), nil), (String(repeating: "x", count: 200), 24),
        ]
        var pasted = 0
        for (text, after) in texts {
            let render = SnippetRender(text: text, charactersAfterCursor: after, cursorUTF16: after.map { text.utf16.count - $0 })
            let route = SnippetTemplate.route(for: render)
            if route == .paste { pasted += 1; continue }
            XCTAssertEqual(route, SnippetTemplate.route(for: render, canRestoreClipboard: false), text)
        }
        XCTAssertEqual(pasted, 7)
    }

    // MARK: Keys

    /// fn is macOS's mark on these keys, not one the person held.
    func testAnArrowIsNotShownWithFn() {
        let left = Palette.pressedKeys(123, [.control, .option, .function])
        XCTAssertEqual(left.modifiers, [.control, .option])
        XCTAssertFalse(left.displayString.contains("fn"))
        XCTAssertTrue(Palette.pressedKeys(14, [.function]).modifiers.contains(.function), "with a letter it is held")
        XCTAssertEqual(Palette.pressedKeys(46, [.command, .shift]).displayString, "⇧⌘M")
    }
}
