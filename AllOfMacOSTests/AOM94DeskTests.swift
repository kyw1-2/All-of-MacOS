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
