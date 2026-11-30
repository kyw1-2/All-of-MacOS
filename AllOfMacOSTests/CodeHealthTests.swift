import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 7.32 code health (docs/design-7.32.md § 4): the rewrites that cut type-check
/// time keep their meaning.
@MainActor
final class CodeHealthTests: XCTestCase {
    func testEveryGestureStillDrawsTheSamePreview() {
        XCTAssertEqual(TrackpadGesture.allCases.map(GesturePreviewKind.of).count, TrackpadGesture.allCases.count)
        XCTAssertEqual(GesturePreviewKind.of(.twoFingerSwipeUp), .swipe(2, .up))
        XCTAssertEqual(GesturePreviewKind.of(.twoFingerSwipeFromLeftEdge), .swipe(2, .right), "edge swipes move inward")
        XCTAssertEqual(GesturePreviewKind.of(.oneFingerSwipeUpOnRightEdge), .swipe(1, .up))
        XCTAssertEqual(GesturePreviewKind.of(.oneFingerSwipeRightOnTopEdge), .swipe(1, .right))
        XCTAssertEqual(GesturePreviewKind.of(.oneFingerSwipeLeftOnBottomEdge), .swipe(1, .left))
        XCTAssertEqual(GesturePreviewKind.of(.forceClick), .position(.middleTop))
        XCTAssertEqual(GesturePreviewKind.of(.cornerForceClickBottomRight), .position(.bottomRight))
        XCTAssertEqual(GesturePreviewKind.of(.threeFingerClick), .tap(3, click: true))
        XCTAssertEqual(GesturePreviewKind.of(.fourFingerDoubleTap), .doubleTap(4))
        XCTAssertEqual(GesturePreviewKind.of(.threeFingerPinchIn), .pinch(inward: true))
        XCTAssertEqual(GesturePreviewKind.of(.fiveFingerRotateRight), .rotate(clockwise: true))
        XCTAssertEqual(GesturePreviewKind.of(.tipTapMiddle), .tipTap(.middle))
        XCTAssertEqual(GesturePreviewKind.of(.circleCounterClockwise), .circle(clockwise: false))
        XCTAssertEqual(GesturePreviewKind.of(.drawTriangle), .triangle)
        XCTAssertEqual(GesturePreviewKind.of(.leftEdgeSlideDown), .edgeDrag(.left, .down))
        XCTAssertEqual(GesturePreviewKind.of(.releaseLastFingerAfter4), .tap(4, click: false))
    }

    func testTypedTraitHelpersMeanTheOldTernaries() {
        XCTAssertEqual(AccessibilityTraits.aomSelected(true, base: .isButton), [.isButton, .isSelected])
        XCTAssertEqual(AccessibilityTraits.aomSelected(false, base: .isButton), .isButton)
        XCTAssertEqual(AccessibilityTraits.aomSelected(true), .isSelected)
        XCTAssertEqual(AccessibilityTraits.aomSelected(false), [])
        XCTAssertEqual(AccessibilityTraits.aomIf(true, .updatesFrequently), .updatesFrequently)
        XCTAssertEqual(AccessibilityTraits.aomIf(false, .isButton), [])
    }
}
