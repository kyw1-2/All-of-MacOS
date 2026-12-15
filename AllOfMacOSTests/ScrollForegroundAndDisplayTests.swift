import AOMCore
import CoreGraphics
import XCTest
@testable import AllOfMacOS

/// Synthetic impulses/events only. No event tap, preference writes, display
/// reads or posted system events.
final class ScrollForegroundAndDisplayTests: XCTestCase {
    func testAnExcludedForegroundDoesNotReceiveThePriorSmoothedImpulse() {
        var fence = ScrollSmoothingFence()
        var impulse = WheelSmoothing()
        let policy = ScrollAppPolicy(smoothExceptions: ["com.example.DAW"])
        let allowed = ScrollSmoothingFence.Foreground(pid: 7, bundleID: "com.example.editor")
        let excluded = ScrollSmoothingFence.Foreground(pid: 11, bundleID: "com.example.DAW")
        func begin(_ x: Double) {
            if fence.begin(policy: policy) { impulse.add(x: x, y: 0, at: 0) }
        }
        func emit(at time: TimeInterval) -> Double {
            fence.canEmit(policy: policy) ? impulse.step(at: time).x : 0
        }

        fence.observe(allowed)
        begin(30)
        XCTAssertGreaterThan(emit(at: 0.01), 0)
        XCTAssertGreaterThan(impulse.remainingX, 0, "The previous gesture still has a queued tail")
        XCTAssertTrue(fence.observe(excluded))
        XCTAssertEqual(emit(at: 0.02), 0)
        XCTAssertFalse(fence.begin(policy: policy))
        XCTAssertTrue(fence.observe(allowed))
        XCTAssertEqual(emit(at: 0.03), 0, "Returning to A must not reopen the old A burst")
    }

    func testProcessReplacementAndAnExceptionEditBothFencePendingEmits() {
        var fence = ScrollSmoothingFence()
        let first = ScrollSmoothingFence.Foreground(pid: 1, bundleID: "com.example.player")
        let next = ScrollSmoothingFence.Foreground(pid: 2, bundleID: first.bundleID)
        let open = ScrollAppPolicy()
        let closed = ScrollAppPolicy(smoothExceptions: ["com.example.player"])
        XCTAssertFalse(fence.begin(policy: open), "Never eat raw input with no foreground identity")
        fence.observe(first)
        XCTAssertTrue(fence.begin(policy: open))
        XCTAssertFalse(fence.observe(first), "Duplicate activation does not cut a valid burst")
        XCTAssertTrue(fence.canEmit(policy: open))
        XCTAssertFalse(fence.canEmit(policy: closed), "An exception edit is checked before a timer emits")
        XCTAssertTrue(fence.observe(next))
        XCTAssertFalse(fence.canEmit(policy: open), "The same bundle under a new PID is not the original owner")
        XCTAssertTrue(fence.begin(policy: open))
        fence.observe(nil)
        XCTAssertFalse(fence.canEmit(policy: open))
    }

    func testWheelTimerUsesEventDisplayQuartzBoundsNotFocusOrArrayOrder() {
        let left = WheelFrameInterval.Display(bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
                                              maximumFramesPerSecond: 144)
        let primary = WheelFrameInterval.Display(bounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                 maximumFramesPerSecond: 60)
        let above = WheelFrameInterval.Display(bounds: CGRect(x: 0, y: -800, width: 1280, height: 800),
                                               maximumFramesPerSecond: 120)
        let displays = [primary, above, left]
        let target = WheelFrameInterval.display(at: CGPoint(x: -174, y: 230), in: displays)
        XCTAssertEqual(target, left)
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: target?.maximumFramesPerSecond ?? 0),
                       1.0 / 144, accuracy: 1e-9)
        XCTAssertEqual(WheelFrameInterval.display(at: CGPoint(x: 100, y: -125), in: displays), above)
        XCTAssertNil(WheelFrameInterval.display(at: CGPoint(x: 2100, y: 230), in: displays))
        XCTAssertNil(WheelFrameInterval.display(at: CGPoint(x: Double.nan, y: 0), in: displays))
    }

    func testHorizontalSelectionKeepsVerticalPointAndFixedFields() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                          wheel1: 10, wheel2: 30, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 10)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 30)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0.25)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0.75)
        ScrollWheelReverser.reverse(event, flip: .wheel(reverseVertical: false, horizontal: .reversed))
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 10)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2), -30)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), 0.25, accuracy: 1e-5)
        XCTAssertEqual(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), -0.75, accuracy: 1e-5)
    }
}
