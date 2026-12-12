import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46: Clipboard and Files. The gallery has no ring around itself (the card
/// carries the selection), its keyboard hints name only the keys it answers,
/// pinboards are dots, and Files lists its tools with their own Open buttons.
@MainActor
final class AOM746ClipFilesTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheGalleryHasNoRingAroundItself() throws {
        let studio = try source("AllOfMacOS/Views/ClipboardStudioView.swift")
        XCTAssertFalse(studio.contains(".aomFocusRing(galleryFocused"), "the selection lives on the card")
        XCTAssertTrue(studio.contains(".aomObjectCard(selected: isSelected, dimSelection: !keyboardHere, radius: AOMRadius.object)"))
        XCTAssertTrue(studio.contains("isSelected: target.selected == entry.id"))
        XCTAssertFalse(studio.contains("strokeBorder(AOMColor.accent, lineWidth: 2)"), "the old card outline is gone")
    }

    func testTheGalleryHintsNameOnlyWhatItAnswers() throws {
        let studio = try source("AllOfMacOS/Views/ClipboardStudioView.swift")
        XCTAssertTrue(studio.contains("ClipboardKeyHints()"))
        XCTAssertTrue(studio.contains("hint(\"return\", \"Copy\")"))
        XCTAssertTrue(studio.contains("hint(\"delete.backward\", \"Delete\")"))
        XCTAssertFalse(studio.contains("Quick Copy"), "no hint for a key the gallery doesn't answer")
        XCTAssertTrue(studio.contains(".onKeyPress(.return) { copyFromSelection() }"))
        XCTAssertTrue(studio.contains(".onKeyPress(characters: .init(charactersIn: \"c\"))"))
        XCTAssertTrue(studio.contains(".aomPageDeleteCommand"))
    }

    func testPinboardsAreDotsInTheFooter() throws {
        let studio = try source("AllOfMacOS/Views/ClipboardStudioView.swift")
        XCTAssertTrue(studio.contains("Circle().fill(clipboardBoardColor(board.color))"))
        XCTAssertFalse(studio.contains("Image(systemName: \"pin.fill\").font(AOMFont.badge)"), "the card header carries the app, not a pin")
        XCTAssertEqual(clipboardBoardColor("Purple"), .purple)
        XCTAssertEqual(clipboardBoardColor("unknown"), .gray)
    }

    func testFilesListsItsToolsWithOwnOpenButtons() throws {
        let tools = try source("AllOfMacOS/Views/Files/FilesToolDirectory.swift")
        XCTAssertTrue(tools.contains("AOMSection(\"Tools\""))
        XCTAssertTrue(tools.contains("Button(\"Open\") { model.run(row.tool) }"))
        for tool in [".dualPane", ".folderCompare", ".fileCompare", ".archives", ".convertMedia", ".remoteFiles"] {
            XCTAssertTrue(tools.contains(tool), tool)
        }
        let page = try source("AllOfMacOS/Views/Files/FilesPage.swift")
        XCTAssertTrue(page.contains("FilesToolDirectory(model: tools)"))
        XCTAssertTrue(page.contains("FilesToolsMenu(model: tools)"), "the complete menu stays in the header")
    }

    func testPasteCardAnatomy() throws {
        let studio = try source("AllOfMacOS/Views/ClipboardStudioView.swift")
        XCTAssertTrue(studio.contains("static let side: CGFloat = 232"), "Paste's 232 pt square")
        XCTAssertTrue(studio.contains("static let headerHeight: CGFloat = 52"))
        XCTAssertTrue(studio.contains(".frame(width: Self.side, height: Self.side)"))
        XCTAssertTrue(studio.contains("\"Hidden\""), "a hidden secret's footer names no size")
        XCTAssertTrue(studio.contains("mask {"), "text fades out at the foot of a card")
        XCTAssertTrue(studio.contains("Copy, Pin and Delete") || studio.contains("Image(systemName: \"trash\")"))
    }

    func testPaneRowsCarryKindSizeAndAgeAndTheSelectionHasItsActions() throws {
        let pane = try source("AllOfMacOS/Views/Files/FilesDualPaneView.swift")
        XCTAssertTrue(pane.contains("static func meta(_ item: FilesPaneModel.Item) -> String"))
        XCTAssertTrue(pane.contains("Button(\"Copy to Other Pane\")"))
        XCTAssertTrue(pane.contains(".buttonStyle(.borderedProminent)"))
        XCTAssertTrue(pane.contains("Button(\"Choose Folder…\")"))
    }

    func testTheRecentFilesListHasNoRingAroundIt() throws {
        let sections = try source("AllOfMacOS/Views/Files/FilesPageSections.swift")
        XCTAssertFalse(sections.contains(".aomFocusRing(focused, radius: AOMRadius.card)"))
        XCTAssertTrue(sections.contains(".focusable(loaded && !files.isEmpty)"))
    }
}
