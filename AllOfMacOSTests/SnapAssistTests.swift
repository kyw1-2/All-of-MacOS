import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4: the other half after a snap.
final class SnapAssistTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 25, width: 1440, height: 855)

    func testAHalfLeavesTheOtherHalf() {
        XCTAssertEqual(SnapAssistPlan.remainder(of: screen, beside: CGRect(x: 0, y: 25, width: 720, height: 855)),
                       CGRect(x: 720, y: 25, width: 720, height: 855))
        XCTAssertEqual(SnapAssistPlan.remainder(of: screen, beside: CGRect(x: 720, y: 25, width: 720, height: 855)),
                       CGRect(x: 0, y: 25, width: 720, height: 855))
        XCTAssertEqual(SnapAssistPlan.remainder(of: screen, beside: CGRect(x: 0, y: 25, width: 1440, height: 427)),
                       CGRect(x: 0, y: 452, width: 1440, height: 428))
        XCTAssertEqual(SnapAssistPlan.remainder(of: screen, beside: CGRect(x: 0, y: 25, width: 480, height: 855))?.width, 960)
    }

    func testTheGapIsKept() {
        let window = CGRect(x: 8, y: 33, width: 708, height: 839)
        XCTAssertEqual(SnapAssistPlan.remainder(of: screen, beside: window), CGRect(x: 724, y: 33, width: 708, height: 839))
    }

    /// An app that won't get as narrow as half the display.
    func testAWindowWiderThanItsHalfLeavesWhatIsLeft() {
        XCTAssertEqual(SnapAssistPlan.remainder(of: screen, beside: CGRect(x: 0, y: 25, width: 900, height: 855))?.width, 540)
        XCTAssertNil(SnapAssistPlan.remainder(of: screen, beside: CGRect(x: 0, y: 25, width: 1200, height: 855)), "too narrow for a window")
    }

    func testNothingBesideAQuarterAFullOrAFreeWindow() {
        for window in [CGRect(x: 0, y: 25, width: 720, height: 427), screen, CGRect(x: 480, y: 25, width: 480, height: 855),
                       CGRect(x: 300, y: 200, width: 600, height: 400)] {
            XCTAssertNil(SnapAssistPlan.remainder(of: screen, beside: window), "\(window)")
        }
    }

    func testTheSecondHalfOfTwoAsksNothing() {
        let right = CGRect(x: 720, y: 25, width: 720, height: 855)
        XCTAssertTrue(SnapAssistPlan.isFilled(right, windowsFrontToBack: [CGRect(x: 0, y: 25, width: 720, height: 855), right]))
        XCTAssertTrue(SnapAssistPlan.isFilled(right, windowsFrontToBack: [right.insetBy(dx: 8, dy: 8)]))
        // Something else stands in front of it.
        XCTAssertFalse(SnapAssistPlan.isFilled(right, windowsFrontToBack: [CGRect(x: 900, y: 200, width: 400, height: 300), right]))
        XCTAssertFalse(SnapAssistPlan.isFilled(right, windowsFrontToBack: [screen]), "a window behind both halves")
        XCTAssertFalse(SnapAssistPlan.isFilled(right, windowsFrontToBack: []))
    }

    func testTheGrid() {
        let card = CGSize(width: 188, height: 164)
        func grid(_ count: Int, _ width: CGFloat, _ height: CGFloat) -> [Int] {
            let grid = SnapAssistPlan.grid(count: count, in: CGSize(width: width, height: height), card: card, gap: 12)
            return [grid.columns, grid.rows]
        }
        XCTAssertEqual(grid(1, 680, 780), [1, 1])
        XCTAssertEqual(grid(5, 680, 780), [3, 2])
        XCTAssertEqual(grid(12, 680, 780), [3, 4])
        XCTAssertEqual(grid(30, 680, 780), [3, 4], "more scroll")
        XCTAssertEqual(grid(6, 300, 780), [1, 4])
        XCTAssertEqual(grid(6, 1400, 340), [3, 2])
    }
}
