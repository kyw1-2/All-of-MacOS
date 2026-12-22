import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.2 (the 9.1 review's first finding): the island read the pointer ten
/// times a second for as long as it showed. Now macOS says when the pointer
/// comes to the part that opens it, and an agent at work follows nothing.
final class AOM92IslandTests: XCTestCase {
    private func activity(_ kind: AOMLiveActivity.Kind, trailing: String) -> AOMLiveActivity {
        AOMLiveActivity(id: kind.rawValue, kind: kind, symbol: "circle", leading: "x", trailing: trailing)
    }

    func testAnAgentAtWorkFollowsNoPointer() {
        let working = [activity(.agentWorking, trailing: "")]
        XCTAssertEqual(AOMIslandModel.pointer(.minimal, activities: working), .click)
        XCTAssertEqual(AOMIslandModel.pointer(.transient, activities: working), .click, "a volume key over it changes nothing")
        XCTAssertEqual(AOMIslandModel.pointer(.compact, activities: [activity(.focus, trailing: "42:10")]), .hover)
        XCTAssertEqual(AOMIslandModel.pointer(.transient, activities: [activity(.focus, trailing: "42:10")]), .hover)
        XCTAssertEqual(AOMIslandModel.pointer(.expanded, activities: working), .open)
    }

    func testNothingToOpenListensToNothing() {
        XCTAssertEqual(AOMIslandModel.pointer(.hidden, activities: []), .none)
        XCTAssertEqual(AOMIslandModel.pointer(.transient, activities: []), .none, "a value change alone opens nothing")
    }

    /// The window that listens takes clicks where it lies, so it is the notch
    /// to the point, and the pill where there is no notch.
    func testTheListeningWindowLiesOnTheNotchOnly() {
        let notched = AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 945,
                                              safeTop: 37, leftArea: 664, rightArea: 664)
        let zone = notched.onScreen(notched.hoverZone(.compact, rows: 1))
        XCTAssertEqual(zone, CGRect(x: 664, y: 945, width: 184, height: 37))
        let plain = AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 958,
                                            safeTop: 0, leftArea: 0, rightArea: 0)
        let pill = plain.onScreen(plain.hoverZone(.compact, rows: 1))
        XCTAssertEqual(pill.maxY, 958 - AOMIslandGeometry.pillGap)
        XCTAssertEqual(pill.midX, 756)
        XCTAssertEqual(plain.local(CGPoint(x: pill.minX, y: pill.maxY)), plain.hoverZone(.compact, rows: 1).origin,
                       "onScreen and local are each other's way back")
    }

    @MainActor func testTheSensorFollowsThePointerOnlyWhenAskedTo() {
        var opened = 0
        let sensor = AOMIslandSensor { opened += 1 }
        defer { sensor.orderOut(nil) }
        XCTAssertFalse(sensor.ignoresMouseEvents)
        XCTAssertFalse(sensor.canBecomeKey)
        XCTAssertEqual(sensor.sharingType, .none)
        let place = CGRect(x: 100, y: 100, width: 184, height: 37)
        sensor.listen(place, followsPointer: false)
        XCTAssertEqual(sensor.frame, place)
        XCTAssertTrue(sensor.zone.trackingAreas.isEmpty, "minimal: a click only")
        sensor.listen(place, followsPointer: true)
        XCTAssertEqual(sensor.zone.trackingAreas.count, 1)
        XCTAssertTrue(sensor.zone.trackingAreas[0].options.contains([.mouseEnteredAndExited, .activeAlways]))
        XCTAssertFalse(sensor.zone.trackingAreas[0].options.contains(.mouseMoved), "in and out, nothing between")
        sensor.zone.onPress()
        sensor.zone.onEnter()
        XCTAssertEqual(opened, 2)
    }

    @MainActor func testTheOpenIslandHearsOnlyItsOwnPart() {
        let view = AOMIslandPointerView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        view.followed = CGRect(x: 10, y: 0, width: 300, height: 150)
        XCTAssertEqual(view.trackingAreas.map(\.rect), [CGRect(x: 10, y: 0, width: 300, height: 150)])
        view.updateTrackingAreas()
        XCTAssertEqual(view.trackingAreas.count, 1, "a new layout replaces the area")
        view.followed = nil
        XCTAssertTrue(view.trackingAreas.isEmpty)
    }
}
