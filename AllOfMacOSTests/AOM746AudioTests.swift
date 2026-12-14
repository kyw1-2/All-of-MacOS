import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 (Audio, System Tools, the menu bar panel and Displays): objects, not
/// plates or card rows; a row names its state in words.
@MainActor
final class AOM746AudioTests: XCTestCase, AOMSourceReading {

    func testOutputSymbolsReadTheDeviceName() {
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "AirPods Pro"), "airpods")
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "Kitchen HomePod"), "homepod")
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "Sony Headphones"), "headphones")
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "Built-in Speakers"), "hifispeaker")
    }

    func testMenuBarRowsNameTheirStateInWords() {
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("On", hasSwitch: true), "On")
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("Off", hasSwitch: true), "Off")
        XCTAssertNil(AOMMenuBarCraftPanel.rowDetail("", hasSwitch: false))
    }

}
