@testable import AllOfMacOS
@testable import AOMCore
import XCTest

/// 9.10: what the menu bar panel's System and Tools pages gained.
@MainActor
final class AOM910PanelTests: XCTestCase {
    // MARK: Busiest

    private func part(_ group: String, _ cpu: Double, _ bytes: UInt64 = 1) -> AOMBusyApp.Part { .init(group: group, cpu: cpu, bytes: bytes) }

    /// An app and its helpers are one, and a share is of the whole processor.
    func testHelpersCountWithTheirApp() {
        let busy = AOMBusyApp.busiest([part("/Applications/B.app", 40, 100), part("tool", 80, 5), part("/Applications/B.app", 120, 50)],
                                      cores: 8, count: 4) { $0 }
        XCTAssertEqual(busy.map(\.id), ["/Applications/B.app", "tool"])
        XCTAssertEqual(busy[0].cpu, 20)
        XCTAssertEqual(busy[0].bytes, 150)
        XCTAssertTrue(busy[0].isApp)
        XCTAssertFalse(busy[1].isApp)
    }

    /// Equal shares keep one order, and the idle ones don't fill the list.
    func testTheListIsStableAndShort() {
        let parts = ["d", "b", "a", "c", "e"].map { part($0, 0) }
        XCTAssertEqual(AOMBusyApp.busiest(parts, cores: 8, count: 4) { $0 }.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(AOMBusyApp.busiest(parts.reversed(), cores: 8, count: 4) { $0 }.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(AOMBusyApp.busiest([], cores: 0, count: 4) { $0 }, [])
        XCTAssertEqual(AOMBusyApp(id: "a", name: "a", cpu: 0.2, bytes: 0).cpuWords, "<1%")
        XCTAssertEqual(AOMBusyApp(id: "a", name: "a", cpu: 6.4, bytes: 0).cpuWords, "6%")
    }

    // MARK: Figures

    func testTheFiguresFillTheirLines() {
        XCTAssertEqual(AOMMacFact.sample.map(\.title), ["Battery left", "Mac uses", "Processor", "Battery health", "Charge cycles", "On for"])
        XCTAssertEqual(AOMMacFact.shown(AOMMacFact.sample).count, 6)
        XCTAssertEqual(AOMMacFact.shown(Array(AOMMacFact.sample.prefix(5))).count, 3)
    }

    /// A Mac without a battery tells what it knows, and nothing it doesn't.
    func testAMacWithoutABattery() {
        let facts = AOMMacFact.all(battery: nil, power: nil, degrees: nil, uptime: 7_200)
        XCTAssertEqual(facts.map(\.title), ["On for"])
        XCTAssertTrue(AOMMacFact.all(battery: nil, power: nil, degrees: 101, uptime: 0)[0].isHigh)
    }

    // MARK: Devices

    func testConnectedDevicesTheEmptiestFirst() {
        XCTAssertEqual(AOMGlance.devices(AOMGlance.sampleDevices).map(\.percent), [18, 64])
        XCTAssertEqual(AOMGlance.emptiest(AOMGlance.sampleDevices)?.name, "AirPods Pro")
    }

    // MARK: Tiles

    /// Each tile has a name of its own; the unknown one shows its id.
    func testEverySwitchIsATile() {
        for toggle in AOMPanelSwitch.allCases { XCTAssertTrue(AOMTileLayout.standard.contains(toggle.rawValue), toggle.rawValue) }
        for id in ["copyText", "focus", "lock"] { XCTAssertTrue(AOMTileLayout.available.contains(id), id) }
        XCTAssertEqual(AOMTileLayout.standard.tiles.count, 17)
        // A command a tile already does takes no second place under the tiles.
        for id in ["qa.copyText", "focus.awake", "qa.captureArea"] { XCTAssertTrue(AOMTileLayout.standard.covers(command: id), id) }
    }

    /// Before macOS has answered a press can't turn anything over.
    func testASwitchWaitsForMacOS() {
        let unread = AOMSwitchTileHost.state(.wifi, isOn: nil) {}
        XCTAssertFalse(unread.isEnabled)
        XCTAssertEqual(unread.word, "Reading")
        XCTAssertEqual(AOMSwitchTileHost.state(.wifi, isOn: true) {}.word, "On")
        XCTAssertFalse(AOMSwitchTileHost.state(.darkMode, isOn: true, isChanging: true) {}.isEnabled)
    }

    func testFocusSaysWhatAPressDoes() {
        XCTAssertEqual(AOMFocusTileHost.state(isRunning: false, awaitsNextRound: false, minutesLeft: nil) {}.word, "Start")
        XCTAssertEqual(AOMFocusTileHost.state(isRunning: true, awaitsNextRound: true, minutesLeft: nil) {}.word, "Next round")
        XCTAssertEqual(AOMFocusTileHost.state(isRunning: true, awaitsNextRound: false, minutesLeft: 12) {}.word, "12 min")
    }
}
