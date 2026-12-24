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


    // MARK: Search

    /// A file's name comes with its Korean syllables taken apart.
    func testAKoreanFileNameIsFoundHoweverItsLettersAreWritten() throws {
        let name = "보고서 최종.hwp"
        let apart = name.decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(apart.unicodeScalars), Array(name.unicodeScalars))
        for query in ["보고", "최종", "ㅂㄱㅅ", "ㅊㅈ", "보고서 최종.hwp", "hwp"] {
            let score = try XCTUnwrap(PaletteFuzzy.score(query, name), query)
            XCTAssertEqual(PaletteFuzzy.score(query, apart), score, query)
            let typedApart = query.decomposedStringWithCanonicalMapping
            XCTAssertEqual(PaletteFuzzy.score(typedApart, name), score, query)
        }
        XCTAssertNil(PaletteFuzzy.score("회의", apart))
        let prepared = try XCTUnwrap(PaletteFuzzy.Query("ㅂㄱ"))
        XCTAssertEqual(PaletteFuzzy.score(prepared, text: apart), PaletteFuzzy.score(prepared, PaletteFuzzy.Candidate(apart)))
    }
}
