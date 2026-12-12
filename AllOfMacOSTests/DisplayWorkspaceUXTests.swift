import XCTest
@testable import AllOfMacOS

/// Pure UI policy tests: no physical displays or screen capture are involved.
final class DisplayWorkspaceUXTests: XCTestCase {
    func testThePathFollowsHowCombinedBrightnessWrites() {
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: true, native: true, ddc: false), .backlight)
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: false, native: false, ddc: false), .software)
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: false, native: false, ddc: true), .combined)
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: false, native: true, ddc: true), .combined)
    }

    func testSoftwareDimmingCannotPromiseZeroOrInventNativeReadings() {
        XCTAssertEqual(DisplayBrightnessPath.software.percent(0), 10)
        XCTAssertEqual(DisplayBrightnessPath.software.percent(nil), 100)
        XCTAssertEqual(DisplayBrightnessPath.combined.percent(0), 0)
        XCTAssertEqual(DisplayBrightnessPath.backlight.percent(0.377), 38)
        XCTAssertEqual(DisplayBrightnessPath.backlight.percent(1.2), 100)
        XCTAssertNil(DisplayBrightnessPath.backlight.percent(nil))
        XCTAssertNil(DisplayBrightnessPath.combined.percent(.nan))
        XCTAssertNil(DisplayBrightnessPath.software.percent(.infinity))
    }
}
