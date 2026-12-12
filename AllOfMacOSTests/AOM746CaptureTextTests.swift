import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 (capture and text actions): captures are object cards with their real
/// metadata and no ring around the page, the Quick Access pill presses without
/// a scale, and Text Actions lists its actions before the bar and the apps.
@MainActor
final class AOM746CaptureTextTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testCaptureCardsAreObjectCardsWithTheirMetadata() throws {
        let capture = try source("AllOfMacOS/Views/CaptureStudioView.swift")
        XCTAssertTrue(capture.contains(".aomObjectCard(selected: isSelected, dimSelection: !isFocused, radius: AOMRadius.object)"))
        XCTAssertFalse(capture.contains(".aomCardStyle(.paper, radius: AOMRadius.card"), "a capture is an object, not a block")
        let footer = try XCTUnwrap(capture.components(separatedBy: "private var footer: some View {").dropFirst().first)
            .components(separatedBy: "private var menuItems")[0]
        XCTAssertTrue(capture.contains("[entry.kind.displayName, pixelSizeText, AOMRelativeTime.string(entry.capturedAt)].aomMetaLine()"),
                      "kind, size and time as one line of three parts")
        XCTAssertTrue(footer.contains("Text(metadataLine)"))
    }

    func testCapturePageAndGridDrawNoRingAroundThemselves() throws {
        let capture = try source("AllOfMacOS/Views/CaptureStudioView.swift")
        XCTAssertFalse(capture.contains(".aomFocusRing(galleryFocused"), "the selected object shows where the keys go")
        XCTAssertTrue(capture.contains(".focusEffectDisabled()\n        .focused($galleryFocused)"), "the page still takes the keyboard")
    }

    func testQuickAccessPressDoesNotScale() throws {
        let overlay = try source("AllOfMacOS/Views/QuickAccessOverlay.swift")
        XCTAssertFalse(overlay.contains(".scaleEffect"), "no scale on press (DESIGN.md rule 6)")
    }

    func testTextActionsListLeadsWithTheActions() throws {
        let page = try source("AllOfMacOS/Views/TextActions/TextActionsPage.swift")
        let actions = try XCTUnwrap(page.range(of: "Section(\"Actions\")"))
        let bar = try XCTUnwrap(page.range(of: "Section(\"Bar and Apps\")"))
        XCTAssertLessThan(actions.lowerBound, bar.lowerBound, "the actions are the content; the bar and apps come after")
    }
}
