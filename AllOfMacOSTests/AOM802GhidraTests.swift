import AOMCore
import CoreGraphics
import Foundation
import XCTest
@testable import AllOfMacOS

/// 8.0.2: improvements drawn from the Ghidra reference set (see each test's MARK).
@MainActor
final class AOM802GhidraTests: XCTestCase {
    // MARK: E1 scroll hot path (Mos CVDisplayLink)

    func testSmoothingTicksAtTheDisplayRate() {
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 60), 1.0 / 60, accuracy: 1e-9)
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 144), 1.0 / 144, accuracy: 1e-9)
        // An unknown rate keeps the old 120 Hz; nonsense rates are clamped.
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 0), 1.0 / 120, accuracy: 1e-9)
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 10), 1.0 / 48, accuracy: 1e-9)
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 1000), 1.0 / 240, accuracy: 1e-9)
    }

    // MARK: N3 per-app smoothing exceptions (Mos per-app list)

    func testSmoothingAndReversingKeepSeparateAppExceptions() {
        let policy = ScrollAppPolicy(reverseExceptions: ["com.example.game"], smoothExceptions: ["com.example.daw"])
        XCTAssertTrue(policy.needsFrontmostApp)
        XCTAssertFalse(policy.allowsReverse(in: "com.example.game"))
        XCTAssertTrue(policy.allowsSmoothing(in: "com.example.game"))
        XCTAssertTrue(policy.allowsReverse(in: "com.example.daw"))
        XCTAssertFalse(policy.allowsSmoothing(in: "com.example.daw"))
        // An unknown frontmost app is never an exception.
        XCTAssertTrue(policy.allowsReverse(in: nil))
        XCTAssertTrue(policy.allowsSmoothing(in: nil))
        XCTAssertFalse(ScrollAppPolicy().needsFrontmostApp)
    }

    // MARK: E2 horizontal wheel mode (Scroll Reverser HorizontalMode)

    func testHorizontalWheelModeIsIndependentOfVertical() {
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: true, horizontal: .matchVertical),
                       ScrollAxisFlip(vertical: true, horizontal: true))
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: false, horizontal: .matchVertical),
                       ScrollAxisFlip(vertical: false, horizontal: false))
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: true, horizontal: .natural),
                       ScrollAxisFlip(vertical: true, horizontal: false))
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: false, horizontal: .reversed),
                       ScrollAxisFlip(vertical: false, horizontal: true))
        XCTAssertFalse(ScrollAxisFlip.wheel(reverseVertical: false, horizontal: .natural).any)
    }

    func testReversingOnlyTheHorizontalAxisLeavesVerticalAlone() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                          wheel1: 3, wheel2: 2, wheel3: 0))
        ScrollWheelReverser.reverse(event, flip: ScrollAxisFlip(vertical: false, horizontal: true))
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), 3)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis2), -2)
    }
}
