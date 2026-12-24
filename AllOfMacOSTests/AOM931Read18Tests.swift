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
}
