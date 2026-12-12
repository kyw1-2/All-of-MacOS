import AOMSelectionMath
import CoreGraphics
import XCTest

/// Use the same package surface as the overlay, not @testable access to the leaf.
final class SelectionMathTests: XCTestCase {
    // A display left of the primary one, with a nonzero vertical offset.
    private let bounds = CGRect(x: -320, y: 64, width: 256, height: 160)

    func testStoredRatiosIncludeTheCustomFlagAndRejectInvalidInput() throws {
        let custom = try XCTUnwrap(SelectionAspectRatio.custom(width: 16, height: 9))
        let choices = [SelectionAspectRatio.freeform] + SelectionAspectRatio.presets + [custom]
        XCTAssertEqual(choices.map(\.id), [
            "freeform", "1:1", "4:3", "3:2", "16:10", "16:9", "21:9", "9:16", "3:4", "2:3", "custom:16:9"
        ])
        for choice in choices {
            XCTAssertEqual(SelectionAspectRatio(storageValue: choice.storageValue), choice)
        }
        XCTAssertNil(SelectionAspectRatio.freeform.value)
        XCTAssertEqual(custom.menuTitle, "Custom (16:9)")
        for invalid in ["", "custom:0:1", "nan:1", "1:inf", "1:101", "-1:2", "1:2:3"] {
            XCTAssertNil(SelectionAspectRatio(storageValue: invalid), invalid)
        }
    }

    func testEightHandlePositionsAndEdgePriority() {
        let rect = CGRect(x: -240, y: 100, width: 160, height: 80)
        XCTAssertEqual(SelectionHandle.allCases.count, 8)
        for handle in SelectionHandle.allCases {
            XCTAssertEqual(SelectionHandle.hit(handle.position(in: rect), in: rect), handle)
        }
        XCTAssertEqual(SelectionHandle.hit(CGPoint(x: -239, y: 118), in: rect), .left)
        XCTAssertNil(SelectionHandle.hit(CGPoint(x: -160, y: 140), in: rect))
        let tiny = CGRect(x: 0, y: 0, width: 10, height: 10)
        XCTAssertEqual(SelectionHandle.hit(CGPoint(x: 4, y: 1), in: tiny), .topLeft)
    }

    func testSnapGuidesDeduplicateRectEdgesAndRespectThreshold() {
        let rect = CGRect(x: -300, y: 100, width: 20, height: 18)
        let guides = SelectionGeometry.SnapGuides(rects: [rect, rect])
        XCTAssertEqual(guides, SelectionGeometry.SnapGuides(xs: [-280, -300], ys: [118, 100]))
        XCTAssertEqual(SelectionGeometry.snapped(CGPoint(x: -294, y: 94), to: guides), CGPoint(x: -300, y: 100))
        let beyond = CGPoint(x: -293, y: 93)
        XCTAssertEqual(SelectionGeometry.snapped(beyond, to: guides), beyond)
    }

    func testCenterDragPreservesRatioAndReverseDragStaysOnDisplay() {
        let centered = SelectionGeometry.dragRect(anchor: CGPoint(x: -192, y: 96), current: CGPoint(x: -64, y: 120),
                                                  ratio: 2, fromCenter: true, bounds: bounds)
        XCTAssertEqual(centered, CGRect(x: -256, y: 64, width: 128, height: 64))
        let reverse = SelectionGeometry.dragRect(anchor: CGPoint(x: -128, y: 128), current: CGPoint(x: -400, y: 28),
                                                 ratio: nil, fromCenter: false, bounds: bounds)
        XCTAssertEqual(reverse, CGRect(x: -320, y: 64, width: 192, height: 64))
    }

    func testEdgeResizeKeepsPerpendicularCenterAndHonorsMinimumSide() {
        let rect = CGRect(x: -256, y: 96, width: 64, height: 32)
        let wider = SelectionGeometry.resize(rect, handle: .right, to: CGPoint(x: -128, y: 100),
                                             ratio: 2, fromCenter: false, bounds: bounds)
        XCTAssertEqual(wider, CGRect(x: -256, y: 80, width: 128, height: 64))
        let shorter = SelectionGeometry.resize(rect, handle: .top, to: CGPoint(x: -220, y: 140),
                                               ratio: nil, fromCenter: false, bounds: bounds)
        XCTAssertEqual(shorter, CGRect(x: -256, y: 124, width: 64, height: 4))
        let nearTop = CGRect(x: -160, y: 64, width: 64, height: 16)
        XCTAssertEqual(SelectionGeometry.applying(ratio: 1, to: nearTop, within: bounds),
                       CGRect(x: -160, y: 64, width: 64, height: 64))
    }

    func testArrowNudgesAndRetinaDimensionsUsePointsOnlyOnce() {
        let rect = CGRect(x: -160, y: 130, width: 64, height: 32)
        XCTAssertEqual(AllInOneSelection.nudged(rect, keyCode: 123, large: false, within: bounds),
                       rect.offsetBy(dx: -1, dy: 0))
        XCTAssertEqual(AllInOneSelection.nudged(rect, keyCode: 125, large: true, within: bounds),
                       rect.offsetBy(dx: 0, dy: 10))
        XCTAssertNil(AllInOneSelection.nudged(rect, keyCode: 53, large: false, within: bounds))
        let changed = AllInOneSelection.resized(rect, pixelWidth: 256, pixelHeight: 96, scale: 2, within: bounds)
        XCTAssertEqual(changed, CGRect(x: -192, y: 130, width: 128, height: 48))
        XCTAssertEqual(AllInOneSelection.nudged(changed, keyCode: 124, large: true, within: bounds), changed)
        XCTAssertEqual(SelectionGeometry.lockedSize(width: 100, height: 200, current: rect.size, ratio: 2),
                       CGSize(width: 100, height: 50))
        XCTAssertEqual(SelectionGeometry.lockedSize(width: 64, height: 96, current: rect.size, ratio: 2),
                       CGSize(width: 192, height: 96))
    }
}
