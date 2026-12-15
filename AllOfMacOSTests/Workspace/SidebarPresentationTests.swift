import XCTest
@testable import AllOfMacOS

final class SidebarPresentationTests: XCTestCase {
    func testNarrowWindowTemporarilyCollapsesAndCanBeReopened() {
        for preferred in [true, false] {
            var sidebar = AOMSidebarPresentation()
            XCTAssertEqual(sidebar.isVisible(preferred: preferred), preferred)

            sidebar.resize(narrow: true)
            XCTAssertFalse(sidebar.isVisible(preferred: preferred))
            sidebar.setTemporaryVisibility(true)
            sidebar.resize(narrow: true) // a second layout at the same width
            XCTAssertTrue(sidebar.isVisible(preferred: preferred))

            sidebar.resize(narrow: false)
            XCTAssertEqual(sidebar.isVisible(preferred: preferred), preferred)
            sidebar.resize(narrow: true)
            XCTAssertFalse(sidebar.isVisible(preferred: preferred))
        }
    }

    func testLayoutUsesOuterContentWidthAndIgnoresEmptyFrames() {
        XCTAssertTrue(AOMSidebarPresentation.isNarrow(width: AOMSize.windowMinWidth))
        XCTAssertFalse(AOMSidebarPresentation.isNarrow(width: 0))
        XCTAssertFalse(AOMSidebarPresentation.isNarrow(width: 1_320))
    }
}
