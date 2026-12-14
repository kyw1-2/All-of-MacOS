import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.38: the code-and-design review of the 7.38 candidate — what splitting
/// the slowest SwiftUI bodies dropped, Compare's first change, the menu bar
/// sample, guide text contrast, Workspace's resume row, the snapshot frame
/// contract and the signed release's early check.
@MainActor
final class AOM738Tests: XCTestCase {
    // MARK: AOMCore — the mixer's gain ramp across the module boundary

    func testTheGainRampReachesItsTargetIn240EvenSteps() {
        var ramp = AudioGainRamp(0)
        ramp.setTarget(1)
        var previous: Float = 0
        for step in 1...240 {
            let value = ramp.next()
            XCTAssertEqual(value - previous, 1 / 240, accuracy: 1e-5, "step \(step)")
            previous = value
        }
        XCTAssertEqual(ramp.current, 1, accuracy: 1e-5)
        XCTAssertEqual(ramp.next(), ramp.current, "holds once it arrives")
        ramp.setTarget(1)
        XCTAssertEqual(ramp.next(), ramp.current, "the same target starts no ramp")
    }
}
