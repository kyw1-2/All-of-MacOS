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

    /// Re-review 04-36: the header row says its detail too, and nothing twice.
    func testTheHeaderSaysWhatItsFigureDoesNot() {
        func detail(_ kind: AOMLiveActivity.Kind, _ trailing: String, _ detail: String) -> String {
            AOMLiveActivity(id: "x", kind: kind, symbol: "circle", leading: "x", trailing: trailing, detail: detail).headerDetail
        }
        XCTAssertEqual(detail(.agentWaiting, "Waiting", "Waiting · Terminal 2"), "Terminal 2")
        XCTAssertEqual(detail(.agentWorking, "", "Working · Terminal 2"), "Working · Terminal 2")
        XCTAssertEqual(detail(.recording, "03:12", "03:12"), "")
        XCTAssertEqual(detail(.classSoon, "12m", "Starts in 12 min"), "")
        XCTAssertEqual(detail(.classSoon, "Now", "Now"), "")
        XCTAssertEqual(detail(.focus, "42:10", "Round 3 of 4 · paused"), "Round 3 of 4 · paused")
        XCTAssertEqual(detail(.timer, "9:58", ""), "")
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

    // MARK: The line at now

    /// It crosses blocks, never the name that stands beside one.
    func testTheLineAtNowStandsAsideForAName() {
        func block(_ id: String, _ start: Double, _ end: Double) -> AOMRibbonBlock {
            AOMRibbonBlock(id: id, kind: .event, title: id, start: start, end: end)
        }
        let width = 950.0 // 50 a column
        // "late" has its name on its left, across 22:50; "now" is under way.
        let placed = AOMDayRibbon.place([block("now", 22.5, 23), block("late", 23.6, 24)], width: width) { $0 == "late" ? 90 : 60 }
        let late = placed.first { $0.block.id == "late" }, now = placed.first { $0.block.id == "now" }
        XCTAssertNotEqual(late?.lane, now?.lane)
        XCTAssertEqual(AOMDayRibbon.nowLanes(placed, at: AOMDayRibbon.x(22.8, width: width)), [now!.lane...now!.lane])
        XCTAssertEqual(AOMDayRibbon.nowLanes(placed, at: AOMDayRibbon.x(12, width: width)), [0...1], "in one piece where nothing is in the way")
        XCTAssertTrue(AOMDayRibbon.nowLanes([], at: 10).isEmpty)
    }

    func testADetailGetsShorterByWholeParts() {
        XCTAssertEqual(AOMLiveActivity.shorter("Approval · Terminal 2"), ["Approval · Terminal 2", "Approval"])
        XCTAssertEqual(AOMLiveActivity.shorter("Full Screen"), ["Full Screen"])
    }
}
