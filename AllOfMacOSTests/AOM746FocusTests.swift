import XCTest
@testable import AllOfMacOS

/// 7.46: "a blue border appears on everything I click". The ring is the
/// keyboard's: a click never draws one, a navigation key does.
@MainActor
final class AOM746FocusTests: XCTestCase {
    func testAClickHidesTheRingAndANavigationKeyShowsIt() {
        XCTAssertEqual(AOMFocusVisibility.visibility(keyCode: nil, mouseDown: true), false)
        for key: UInt16 in [48, 123, 124, 125, 126, 115, 119, 116, 121] {
            XCTAssertEqual(AOMFocusVisibility.visibility(keyCode: key, mouseDown: false), true, "\(key)")
        }
        XCTAssertNil(AOMFocusVisibility.visibility(keyCode: 0, mouseDown: false), "typing leaves it as it is")
        XCTAssertNil(AOMFocusVisibility.visibility(keyCode: 36, mouseDown: false), "Return acts, it doesn't move focus")
    }

    func testLibraryFocusIsNotAnImplicitSelection() {
        let first = UUID(), second = UUID()
        XCTAssertNil(CaptureLibraryFocus.target(selected: nil, first: nil))
        XCTAssertNil(CaptureLibraryFocus.target(selected: second, first: nil))
        let initial = CaptureLibraryFocus.target(selected: nil, first: first)
        XCTAssertEqual(initial, .placeholder(first))
        let picked = CaptureLibraryFocus.target(selected: first, first: first)
        XCTAssertNotEqual(initial, picked, "the first arrow must reveal the item even if Tab already highlighted it")
        XCTAssertEqual(picked, .selected(first))
        XCTAssertEqual(CaptureLibraryFocus.target(selected: second, first: first)?.id, second)
        XCTAssertEqual(CaptureLibraryFocus.target(selected: second, first: first, isPicking: true), .placeholder(second))
    }
}
