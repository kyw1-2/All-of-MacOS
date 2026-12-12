import XCTest
@testable import AllOfMacOS

final class WeatherMenuPressTests: XCTestCase {
    func testPressDuringTrackingOnlyDismisses() {
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: false, mouseDownAt: 10, lastTracking: nil), .open)
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: true, mouseDownAt: 12, lastTracking: nil), .dismiss)
    }

    func testOutsideDismissalCannotReopenFromTheSamePress() {
        let interval = 10.0...12.0
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: false, mouseDownAt: 11.99, lastTracking: interval), .ignore)
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: false, mouseDownAt: 12, lastTracking: interval), .ignore)
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: false, mouseDownAt: 12.001, lastTracking: interval), .open,
                       "A new press should not need a debounce delay")
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: true, mouseDownAt: 11.99, lastTracking: interval), .ignore,
                       "A stale press should not close a later presentation")
    }

    func testKeyboardOrAccessibilityActivationDoesNotRequireAPointer() {
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: false, mouseDownAt: nil, lastTracking: 10...12), .open)
        XCTAssertEqual(MenuBarWeather.menuPress(tracking: true, mouseDownAt: nil, lastTracking: 10...12), .dismiss)
    }
}
