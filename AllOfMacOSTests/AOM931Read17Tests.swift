import AppKit
import ApplicationServices
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: the launcher's second third, read line by line.
@MainActor
final class AOM931Read17Tests: XCTestCase {
    // MARK: Menus and menu bar items

    /// A command that opens a dialog answers when the dialog is closed: the
    /// press got there and isn't sent again. An old element fails at once.
    func testAMenuItemIsChosenOnce() {
        XCTAssertEqual(PaletteMenuReader.outcome(.success, waited: 0.01), .success)
        XCTAssertEqual(PaletteMenuReader.outcome(.cannotComplete, waited: PaletteMenuReader.pressSeconds), .success)
        XCTAssertEqual(PaletteMenuReader.outcome(.cannotComplete, waited: 0.01), .cannotComplete)
        XCTAssertEqual(PaletteMenuReader.outcome(.invalidUIElement, waited: PaletteMenuReader.pressSeconds), .invalidUIElement)
    }

    /// An app answers when its menu is closed again; that isn't a failure.
    func testAMenuThatStaysOpenWasOpened() {
        XCTAssertTrue(PaletteMenuBarItems.opened(.success))
        XCTAssertTrue(PaletteMenuBarItems.opened(.cannotComplete))
        XCTAssertFalse(PaletteMenuBarItems.opened(.actionUnsupported))
        XCTAssertFalse(PaletteMenuBarItems.opened(.invalidUIElement))
    }
}
