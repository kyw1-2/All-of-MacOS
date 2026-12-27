@testable import AllOfMacOS
import AOMCore
import SwiftUI
import XCTest

/// 9.6.1: the menu bar panel's Now without an empty place.
final class AOM961Tests: XCTestCase {
    private func battery(_ percent: Int, charging: Bool = false, power: Bool = false, minutes: Int? = nil) -> SystemStatus.Battery {
        .init(percent: percent, isCharging: charging, onPower: power, cycleCount: nil, healthPercent: nil, minutesRemaining: minutes)
    }

    func testTheBatterySaysHowLongItLasts() {
        XCTAssertEqual(AOMGlance.battery(battery(76, minutes: 250)).note, "4 h 10 min left")
        XCTAssertEqual(AOMGlance.battery(battery(76)).note, "On battery")
        XCTAssertEqual(AOMGlance.battery(battery(15, charging: true, power: true, minutes: 90)).note, "Charging")
        XCTAssertEqual(AOMGlance.battery(battery(80, power: true)).note, "Plugged in")
        XCTAssertEqual([15, 20, 21].map { AOMGlance.battery(battery($0)).isHigh }, [true, true, false])
        XCTAssertFalse(AOMGlance.battery(battery(15, power: true)).isHigh, "on power it is no worry")
        XCTAssertEqual([0, 45, 60, 135].map(AOMGlance.duration), ["1 min", "45 min", "1 h", "2 h 15 min"])
    }

    func testTheThirdFigureIsTheOneThatMatters() {
        let disk = SystemStatus.Disk(available: 214_000_000_000, total: 494_000_000_000)
        func memory(_ pressure: Int) -> SystemStatus.Memory { .init(used: 5_000_000_000, total: 8_000_000_000, pressureLevel: pressure) }
        func line(_ percent: Int?, _ mine: SystemStatus.Battery?, pressure: Int = 1) -> [String] {
            AOMGlance.line(battery: mine, disk: disk, memory: memory(pressure),
                           device: percent.map { .init(name: "Mouse", symbol: "computermouse", percent: $0) }).map(\.id)
        }
        XCTAssertEqual(line(nil, battery(50)), ["battery", "storage", "memory"])
        XCTAssertEqual(line(60, battery(50)), ["battery", "storage", "device"])
        XCTAssertEqual(line(60, battery(50), pressure: 2), ["battery", "storage", "memory"], "short memory before a full device")
        XCTAssertEqual(line(10, battery(50), pressure: 2), ["battery", "storage", "device"])
        XCTAssertEqual(line(60, nil), ["storage", "memory", "device"], "a Mac without a battery has room for both")
    }

    @MainActor func testTheEmptiestConnectedDeviceIsShown() {
        func device(_ name: String, _ connected: Bool, _ levels: [(String, Int)]) -> BluetoothBatteries.Device {
            .init(name: name, address: name, kind: "Mouse", connected: connected, levels: levels.map { .init(part: $0.0, percent: $0.1) })
        }
        let all = [device("Buds", true, [("Left", 70), ("Right", 64), ("Case", 5)]), device("Mouse", true, [("", 80)]),
                   device("Away", false, [("", 3)]), device("Silent", true, [])]
        XCTAssertEqual(AOMGlance.emptiest(all)?.name, "Buds")
        XCTAssertEqual(AOMGlance.emptiest(all)?.percent, 64, "the case doesn't stand for what is worn")
        XCTAssertEqual(AOMGlance.emptiest([device("Case", true, [("Case", 5)])])?.percent, 5)
        XCTAssertNil(AOMGlance.emptiest(Array(all.suffix(2))))
    }

    /// A row for rain only where an hour has a chance of it.
    @MainActor func testTheHoursTakeARowForRainOnlyWhenThereIsSome() {
        func height(_ rain: Int) -> CGFloat {
            let hours = (9..<22).map { WeatherHour(time: String(format: "2026-12-27T%02d:00", $0), temperature: 3, rain: $0 == 12 ? rain : 0, code: 0, isDay: true) }
            let reading = WeatherReading(cityID: 1, temperature: 3, code: 0, isDay: true, fetchedAt: Date(), unit: .celsius)
            return NSHostingView(rootView: AOMHourStrip(reading: reading, hours: hours).frame(width: 320)).fittingSize.height
        }
        XCTAssertEqual(height(0), height(19), accuracy: 0.5)
        XCTAssertGreaterThan(height(20), height(0) + 8)
    }
}
