@testable import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.4: the person's windows drawn small, and where one let go of goes.
final class AOM94DeskTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 37, width: 1512, height: 875)

    func testAnEdgeTakesAHalfAndACornerAQuarter() {
        func name(_ x: Double, _ y: Double) -> String? { AOMDeskGeometry.landing(at: CGPoint(x: x, y: y))?.name }
        XCTAssertEqual(name(0.02, 0.5), "Left Half")
        XCTAssertEqual(name(0.98, 0.5), "Right Half")
        XCTAssertEqual(name(0.5, 0.01), "Maximize")
        XCTAssertEqual(name(0.5, 0.99), "Bottom Half")
        XCTAssertEqual(name(0.02, 0.1), "Top Left")
        XCTAssertEqual(name(0.95, 0.02), "Top Right")
        XCTAssertEqual(name(0.2, 0.98), "Bottom Left")
        XCTAssertEqual(name(0.97, 0.9), "Bottom Right")
        XCTAssertNil(name(0.5, 0.5), "in the middle it keeps its size")
    }

    func testAPersonsOwnZoneComesFirst() {
        let reading = (name: "Reading", drop: CGRect(x: 0, y: 0.3, width: 0.1, height: 0.4), area: CGRect(x: 0, y: 0, width: 0.4, height: 1))
        XCTAssertEqual(AOMDeskGeometry.landing(at: CGPoint(x: 0.02, y: 0.5), zones: [reading])?.area.width, 0.4)
        XCTAssertEqual(AOMDeskGeometry.landing(at: CGPoint(x: 0.02, y: 0.1), zones: [reading])?.name, "Top Left")
    }

    func testAWindowLetGoStaysOnItsDisplay() {
        let far = AOMDeskGeometry.placed(CGSize(width: 800, height: 600), middle: CGPoint(x: 1_500, y: 30), in: visible)
        XCTAssertEqual(far, CGRect(x: 712, y: 37, width: 800, height: 600))
        XCTAssertEqual(AOMDeskGeometry.placed(CGSize(width: 4_000, height: 600), middle: CGPoint(x: 700, y: 400), in: visible).width, 1512)
    }

    func testAPlaceAndItsShareGoBothWays() {
        let half = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let frame = AOMDeskGeometry.frame(half, in: visible)
        XCTAssertEqual(frame, CGRect(x: 756, y: 37, width: 756, height: 875))
        XCTAssertEqual(AOMDeskGeometry.normalized(frame, in: visible), half)
        XCTAssertTrue(AOMDeskGeometry.stands(frame.insetBy(dx: 4, dy: 4), in: half, of: visible), "an app rounds its size")
        XCTAssertFalse(AOMDeskGeometry.stands(frame.offsetBy(dx: -200, dy: 0), in: half, of: visible))
    }

    func testTheFrontWindowIsDrawnLastAndOtherSpacesAreLeftOut() {
        let a = CGRect(x: 0, y: 0, width: 300, height: 300), b = CGRect(x: 50, y: 50, width: 300, height: 300)
        let order = AOMDeskGeometry.order([(pid: 1, frame: a), (pid: 2, frame: b), (pid: 3, frame: a)], server: [(pid: 2, frame: b), (pid: 1, frame: a)])
        XCTAssertEqual(order, [0, 1])
        XCTAssertEqual(AOMDeskGeometry.order([(pid: 1, frame: a), (pid: 1, frame: a)], server: [(pid: 1, frame: a), (pid: 1, frame: a)]).sorted(), [0, 1],
                       "two alike are two")
    }

    func testEveryQuickPlaceIsNamed() {
        XCTAssertEqual(Set(AOMLiveDesk.quick).count, 6)
        XCTAssertGreaterThanOrEqual(ModernWindowSnappingView.deskHeight(for: 0), 260)
    }
}

/// 9.4: the zones of a display as one drawing.
final class AOM94ZoneGridTests: XCTestCase {
    private func columns(_ edges: [Double]) -> [CGRect] {
        zip(edges, edges.dropFirst()).map { CGRect(x: $0, y: 0, width: $1 - $0, height: 1) }
    }

    func testABorderMovesBothSidesWithNoGap() throws {
        let zones = columns([0, 0.3, 0.7, 1])
        let borders = AOMZoneGrid.borders(zones)
        XCTAssertEqual(borders.map(\.position), [0.3, 0.7])
        let moved = AOMZoneGrid.moved(try XCTUnwrap(borders.first), to: 0.25, in: zones)
        XCTAssertEqual(moved[0].maxX, 0.25, accuracy: 1e-9)
        XCTAssertEqual(moved[1].minX, 0.25, accuracy: 1e-9)
        XCTAssertEqual(moved[1].maxX, 0.7, accuracy: 1e-9)
        XCTAssertEqual(moved[2], zones[2])
        let far = AOMZoneGrid.moved(borders[0], to: 0.9, in: zones)
        XCTAssertEqual(far[1].width, AOMZoneGrid.smallest, accuracy: 1e-9, "a zone never closes")
    }

    func testAHalfBesideTwoQuartersHasOneUprightBorder() {
        let zones = [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)]
        let borders = AOMZoneGrid.borders(zones)
        XCTAssertEqual(borders.filter(\.isUpright).count, 1)
        XCTAssertEqual(borders.filter(\.isUpright).first?.after, [1, 2])
        XCTAssertEqual(borders.filter { !$0.isUpright }.count, 1)
        let quarters = [CGRect(x: 0, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                        CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)]
        XCTAssertEqual(AOMZoneGrid.borders(quarters).filter(\.isUpright).count, 2, "the two halves of a cross move apart")
    }

    /// The editor's own measure: three columns without a number typed.
    func testTwoClicksMakeThreeColumns() throws {
        let whole = CustomSnapZone.made(CGRect(x: 0, y: 0, width: 1, height: 1))
        let guides = AOMZoneGrid.guides([], isUpright: true)
        let first = AOMZoneGrid.snapped(0.34, to: guides, reach: 0.02), second = AOMZoneGrid.snapped(0.66, to: guides, reach: 0.02)
        let (left, rest) = try XCTUnwrap(whole.divided(at: CGPoint(x: first, y: 0.5), isUpright: true))
        let (middle, right) = try XCTUnwrap(rest.divided(at: CGPoint(x: second, y: 0.5), isUpright: true))
        XCTAssertEqual([left, middle, right].map(\.name), ["Left Third", "Center Third", "Right Third"])
        XCTAssertTrue([left, middle, right].allSatisfy(\.isValid))
        XCTAssertNil(left.divided(at: CGPoint(x: 0.01, y: 0.5), isUpright: true), "too thin a slice is none")
    }

    func testANameAndADropAreaOfOnesOwnStay() throws {
        var mine = CustomSnapZone.made(CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(mine.name, "Left Half")
        XCTAssertEqual(mine.moved(to: CGRect(x: 0, y: 0, width: 0.4, height: 1)).name, "40 × 100 %")
        mine.name = "Notes"
        mine.drop = CGRect(x: 0, y: 0.8, width: 0.1, height: 0.1)
        let moved = mine.moved(to: CGRect(x: 0, y: 0, width: 0.4, height: 1))
        XCTAssertEqual(moved.name, "Notes")
        XCTAssertEqual(moved.drop, mine.drop)
    }

    func testTheChosenZoneIsDrawnWithItsOwnLayout() {
        let zones = CustomSnapZone.Collection.complete.layouts.filter { $0 != .nextDisplay }.map { $0.zone().target }
        let third = CustomSnapZone.Collection.complete.layouts.firstIndex(of: .leftThird) ?? 0
        let company = AOMZoneGrid.company(of: third, in: zones)
        XCTAssertTrue(company.contains(third))
        for a in company { for b in company where a < b { XCTAssertFalse(AOMZoneGrid.overlap(zones[a], zones[b])) } }
        XCTAssertGreaterThan(company.count, 1)
    }

    func testOnTheLineBetweenTwoZonesAWindowTakesBoth() {
        let zones = columns([0, 0.25, 0.75, 1]).map { CustomSnapZone.made($0) }
        let reach = CGSize(width: 0.01, height: 0.02)
        XCTAssertEqual(CustomSnapZone.between(zones, x: 0.252, y: 0.05, reach: reach)?.zone.target, CGRect(x: 0, y: 0, width: 0.75, height: 1))
        XCTAssertNil(CustomSnapZone.between(zones, x: 0.5, y: 0.05, reach: reach))
        // The sets AOM ships behave as they did: none of their drop areas meet.
        let stock = CustomSnapZone.Layout.allCases.map { $0.zone() }
        for x in stride(from: 0.0, through: 1, by: 0.005) {
            for y in stride(from: 0.0, through: 1, by: 0.005) {
                XCTAssertNil(CustomSnapZone.between(stock, x: x, y: y, reach: reach))
            }
        }
    }

    func testEdgesOrMineTakesNothingAway() {
        let stock = CustomSnapZone.Collection.essentials.layouts.map { $0.zone() }
        XCTAssertEqual(CustomSnapZone.Kind.of(stock), .edges)
        let own = CustomSnapZone.Kind.own.chosen(in: stock, most: 32)
        XCTAssertEqual(own.filter(\.isEnabled).count, 2, "two columns to begin with")
        XCTAssertEqual(Set(own.map(\.id)).intersection(stock.map(\.id)).count, 3)
        XCTAssertEqual(CustomSnapZone.Kind.of(own), .own)
        let both = CustomSnapZone.Kind.both.chosen(in: own, most: 32)
        XCTAssertEqual(CustomSnapZone.Kind.of(both), .both)
        XCTAssertEqual(both.count, 5)
        XCTAssertEqual(CustomSnapZone.Kind.both.chosen(in: stock, most: 3), stock, "a full list stays as it is")
    }
}
