import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 24: displays, scenes, the tool windows and the drag to snap.
/// Pure parts only; no display, window or setting is touched.
@MainActor
final class AOM931Read24Tests: XCTestCase {
    /// The pointer at the very top of a display has the frame's `maxY`.
    func testAWindowThrownToTheTopEdgeStaysOnItsDisplay() throws {
        let lower = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let upper = CGRect(x: 0, y: 900, width: 1920, height: 1080)
        let top = CGPoint(x: 720, y: 900)
        for frames in [[lower], [lower, upper], [upper, lower]] {
            let place = try XCTUnwrap(CustomSnapZoneMonitor.place(of: top, in: frames))
            XCTAssertEqual(frames[place.screen], lower)
            let drop = try XCTUnwrap(WindowGeometry.screenEdgeDropPoint(place.point, screen: lower,
                                                                        visible: CGRect(x: 0, y: 60, width: 1440, height: 816)))
            XCTAssertEqual(drop.y, 0)
            XCTAssertEqual(CustomSnapZone.matching([CustomSnapZone.Layout.maximize.zone()], x: drop.x, y: drop.y)?.name, "Maximize")
        }
        let above = try XCTUnwrap(CustomSnapZoneMonitor.place(of: CGPoint(x: 720, y: 901), in: [lower, upper]))
        XCTAssertEqual(above.screen, 1)
        XCTAssertEqual(above.point, CGPoint(x: 720, y: 901))
        XCTAssertNil(CustomSnapZoneMonitor.place(of: CGPoint(x: -5, y: 400), in: [lower, upper]))
    }

    /// Drag to unsnap gives a snapped window its old size under the pointer.
    func testASnappedWindowThatGetsItsOldSizeBackIsStillADrag() {
        let half = CGRect(x: 0, y: 25, width: 720, height: 875)
        let watch = SnapDragWatch(window: half, press: CGPoint(x: 360, y: 35), began: 10)
        XCTAssertEqual(watch.verdict(CGRect(x: -80, y: 55, width: 900, height: 600), pointer: CGPoint(x: 370, y: 65), at: 10.1), .moved)
        XCTAssertEqual(watch.verdict(CGRect(x: 270, y: 25, width: 900, height: 600), pointer: CGPoint(x: 720, y: 0), at: 10.4), .moved,
                       "along the menu bar")
        // Pulled by an edge, by a corner, and by an edge with ⌥ held.
        for pulled in [CGRect(x: 0, y: 25, width: 900, height: 875), CGRect(x: 0, y: 125, width: 720, height: 775),
                       CGRect(x: 0, y: 25, width: 600, height: 700), CGRect(x: 100, y: 125, width: 620, height: 775),
                       CGRect(x: 100, y: 25, width: 520, height: 875)] {
            XCTAssertFalse(SnapDragWatch.cameAlong(from: half, to: pulled), "\(pulled)")
        }
        XCTAssertFalse(SnapDragWatch.cameAlong(from: half, to: half))
    }

    func testASceneTakesOnlyThisRestoresWords() {
        XCTAssertEqual(SceneRunner.outcome(ok: true, said: "Restored 3 · skipped 0 · failed 0."),
                       .done("Restored 3 · skipped 0 · failed 0."))
        XCTAssertEqual(SceneRunner.outcome(ok: false, said: "Restored 2 · skipped 1 · failed 0."),
                       .done("Restored 2 · skipped 1 · failed 0."))
        XCTAssertEqual(SceneRunner.outcome(ok: false, said: "Restored 0 · skipped 3 · failed 0."),
                       .failed("Restored 0 · skipped 3 · failed 0."))
        XCTAssertEqual(SceneRunner.outcome(ok: false, said: "Windows are still being moved."), .failed("Windows are still being moved."))
        // It never began.
        guard case .failed = SceneRunner.outcome(ok: false, said: nil) else { return XCTFail("nothing was moved") }
    }

    func testASecondWindowOfAKindIsBesideTheFirst() {
        let kept = NSPoint(x: 200, y: 800)
        XCTAssertEqual(AOMToolWindows.free(kept, among: []), kept)
        XCTAssertEqual(AOMToolWindows.free(kept, among: [NSPoint(x: 700, y: 800)]), kept)
        XCTAssertEqual(AOMToolWindows.free(kept, among: [kept]), NSPoint(x: 224, y: 776))
        XCTAssertEqual(AOMToolWindows.free(kept, among: [NSPoint(x: 224, y: 776), kept]), NSPoint(x: 248, y: 752))
    }

    func testTheRoomsLightDoesNotClearAChosenBrightness() {
        let before = DisplayBrightnessReading(path: .backlight, level: 54)
        XCTAssertNil(DisplayBrightnessReading(path: .backlight, level: 56).invalidation(since: before))
        XCTAssertNotNil(DisplayBrightnessReading(path: .backlight, level: 70).invalidation(since: before), "changed by hand")
        XCTAssertNotNil(DisplayBrightnessReading(path: .backlight, level: nil).invalidation(since: before))
        // A monitor over DDC doesn't move by itself.
        XCTAssertNotNil(DisplayBrightnessReading(path: .combined, level: 56)
            .invalidation(since: DisplayBrightnessReading(path: .combined, level: 54)))
    }

    func testAWarmthChosenUnderTheNightScheduleSaysWhenItComes() {
        let schedule = WarmthSchedule(enabled: true, nightStartMinute: 20 * 60, nightEndMinute: 7 * 60)
        XCTAssertEqual(DisplayWarmthController.waitingChoice(manual: DisplayWarmth.neutralKelvin, schedule: schedule, minute: 22 * 60),
                       "Off from 07:00, when the night schedule ends")
        XCTAssertNil(DisplayWarmthController.waitingChoice(manual: DisplayWarmth.nightKelvin, schedule: schedule, minute: 22 * 60))
        XCTAssertNil(DisplayWarmthController.waitingChoice(manual: DisplayWarmth.neutralKelvin, schedule: schedule, minute: 12 * 60))
        XCTAssertNil(DisplayWarmthController.waitingChoice(manual: DisplayWarmth.neutralKelvin, schedule: WarmthSchedule(), minute: 22 * 60))
    }
}
