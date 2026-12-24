import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4: the Mac drawn on System Tools, its sentence, and the fans' curve.
@MainActor
final class AOM94MacTests: XCTestCase {
    func testEveryPartHasItsPlaceInEveryMac() {
        for kind in AOMMacKind.allCases {
            let places = AOMMacPlan.places(kind), bodies = AOMMacPlan.bodies(kind)
            XCTAssertEqual(Set(places.keys), Set(AOMMacPart.allCases).subtracting(kind == .laptop ? [] : [.battery]))
            let whole = CGRect(origin: .zero, size: AOMMacPlan.size).insetBy(dx: -0.01, dy: -0.01)
            for rect in [bodies.screen, bodies.body] + bodies.stand { XCTAssertTrue(whole.contains(rect), "\(kind)") }
            for (part, place) in places {
                let home = part == .display ? bodies.screen : bodies.body
                XCTAssertTrue(home.contains(place), "\(kind) \(part)")
                XCTAssertGreaterThanOrEqual(place.height, 44, "Two lines of 12 pt: \(kind) \(part)")
                for (other, there) in places where other != part { XCTAssertFalse(place.intersects(there), "\(kind) \(part) \(other)") }
            }
        }
        XCTAssertEqual(AOMMacKind.of(hasBattery: true, hasBuiltInDisplay: false), .laptop, "With its lid closed")
        XCTAssertEqual(AOMMacKind.of(hasBattery: false, hasBuiltInDisplay: true), .allInOne)
        XCTAssertEqual(AOMMacKind.of(hasBattery: false, hasBuiltInDisplay: false), .desktop)
    }

    func testAPartShowsItsOwnToolsOnce() {
        let all = SystemToolCatalog.all.filter { !$0.retired }
        for part in AOMMacPart.allCases {
            let tools = part.tools(in: all)
            XCTAssertFalse(tools.isEmpty, part.rawValue)
            XCTAssertEqual(Set(tools.map(\.id)).count, tools.count, part.rawValue)
        }
        XCTAssertTrue(AOMMacPart.disk.tools(in: all).contains { $0.id == .freeUpSpace })
        XCTAssertTrue(AOMMacPart.network.tools(in: all).contains { $0.id == .wifi })
        XCTAssertTrue(AOMMacPart.memory.tools(in: all).contains { $0.id == .killApps })
    }

    func testOnlyWhatNeedsThePersonIsOrange() {
        let meters: [AOMMacPart: AOMPanelStatus.Meter] = [
            .cpu: AOMPanelStatus.cpu(12), .disk: AOMPanelStatus.disk(.init(available: 60, total: 1_000)),
            .battery: AOMPanelStatus.battery(.init(percent: 8, charging: false, limit: nil))
        ]
        let health = AOMMacHealth.assess(.init(diskFree: 0.06, uptime: 16 * 86_400))
        XCTAssertEqual(AOMMacPlan(kind: .laptop, meters: meters, health: health).care, [.disk, .battery])
        XCTAssertEqual(AOMMacPlan(kind: .desktop, meters: meters, health: health).care, [.disk], "A Mac without a battery has none to warn of")
        XCTAssertTrue(AOMMacPlan(kind: .laptop, meters: [.cpu: AOMPanelStatus.cpu(12)], health: .assess(.init(uptime: 40 * 86_400))).care.isEmpty)
    }

    func testHeatIsSaidByFansOrByDegrees() {
        let fans = AOMMacPlan.heat(.init(celsius: 47, rpm: 2_160), thermal: .nominal)
        XCTAssertEqual([fans.title, fans.note], ["Fans", "47 °C · Normal"])
        XCTAssertTrue(fans.value.hasSuffix("RPM"))
        XCTAssertEqual(AOMMacPlan.heat(.init(celsius: 47, rpm: 0), thermal: .nominal).value, "Off")
        let still = AOMMacPlan.heat(.init(celsius: 61.6), thermal: .serious)
        XCTAssertEqual([still.title, still.value, still.note], ["Heat", "62 °C", "Hot"])
        XCTAssertEqual(still.level, .high)
        XCTAssertEqual(AOMMacPlan.heat(.init(), thermal: .fair).value, "Warm")
    }

    // MARK: The sentence

    func testTheMacIsOneSentence() {
        func says(_ reading: AOMMacHealth.Reading) -> String { AOMMacHealth.assess(reading).sentence }
        XCTAssertEqual(says(.init(diskFree: 0.4, uptime: 3 * 86_400)), "Up for 3 days. Everything is fine.")
        XCTAssertEqual(says(.init(uptime: 86_400)), "Up for 1 day. Everything is fine.")
        XCTAssertEqual(says(.init()), "Restarted within a day. Everything is fine.")
        XCTAssertEqual(says(.init(uptime: 16 * 86_400)), "Up for 16 days. A restart would help, the rest is fine.")
        XCTAssertEqual(says(.init(diskFree: 0.08, uptime: 16 * 86_400)), "Up for 16 days. The startup disk is filling up, and a restart would help.")
        XCTAssertEqual(says(.init(diskFree: 0.03, memoryPressure: 2, batteryHealth: 75, uptime: 5 * 86_400)),
                       "Up for 5 days. The startup disk is almost full, and 2 other things need a look.")
        XCTAssertEqual(says(.init(thermal: 2, uptime: 2 * 86_400)), "Up for 2 days. The Mac is running hot, the rest is fine.")
    }

    func testTheScoreIsWorkedOutInOneLine() {
        XCTAssertEqual(AOMMacHealth.assess(.init(diskFree: 0.08, uptime: 16 * 86_400)).arithmetic, "100 − 22 storage − 4 uptime = 74")
        XCTAssertEqual(AOMMacHealth.assess(.init()).arithmetic, "100 of 100, nothing taken off")
    }

    // MARK: The fans' curve

    func testTheCurveKeepsItsLimits() {
        let heat = AOMMacHeat(celsius: 50, rpm: 1_900, slowest: 1_350, fastest: 5_700)
        let rules = FanCurveGraph.rules(heat, curve: .standard), points = FanCurveGraph.points(.standard)
        XCTAssertEqual(rules.floor, 1_350)
        XCTAssertEqual(rules.y.upperBound, 6_000)
        XCTAssertEqual(FanCurveGraph.curve(points), .standard)
        for index in 0..<5 {
            for target in [AOMCurvePoint(x: 0, y: 0), .init(x: 200, y: 90_000), .init(x: 60, y: 100)] {
                for all in [false, true] {
                    let next = FanCurveGraph.curve(rules.moved(points, index, to: target, all: all))
                    XCTAssertTrue(next.isValid, "\(index) \(target) \(all): \(next.points)")
                    XCTAssertGreaterThanOrEqual(next.points.map(\.rpm).min() ?? 0, 1_350)
                }
            }
        }
        XCTAssertEqual(FanCurveGraph.floor(.init()), 500, "Where the Mac doesn't say")
        XCTAssertLessThanOrEqual(FanCurveGraph.speeds(rules).count, 7)
        XCTAssertEqual(FanCurveGraph.rules(.init(fastest: 60_000), curve: .standard).y.upperBound, 20_000)
    }
}
