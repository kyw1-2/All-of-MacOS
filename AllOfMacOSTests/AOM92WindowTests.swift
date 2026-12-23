import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 09): placing windows, displays and scenes.
@MainActor
final class AOM92WindowTests: XCTestCase {
    func testActionsUnderTheCursorNeedNoWindowOfTheAppInFront() {
        let actions = ActionType.allCases.filter { "\($0)".hasSuffix("WindowUnderCursor") && $0.category == .windowManagement
            && $0 != .togglePinWindowUnderCursor }
        XCTAssertEqual(Set(actions), Set(WindowManager.underPointer.keys))
        for action in actions { XCTAssertFalse(action.needsFocusedWindow, action.rawValue) }
    }

    func testABatchOfWindowsGoesAppByApp() {
        func saved(_ pid: pid_t, _ x: CGFloat) -> WindowManager.Saved {
            .init(target: .init(window: AXUIElementCreateApplication(pid), pid: pid), frame: CGRect(x: x, y: 0, width: 10, height: 10))
        }
        let groups = WindowManager.byApp([saved(7, 1), saved(3, 2), saved(7, 3), saved(9, 4), saved(3, 5)])
        XCTAssertEqual(groups.map { $0.map(\.frame.minX) }, [[1, 3], [2, 5], [4]])
        XCTAssertTrue(WindowManager.byApp([]).isEmpty)
    }

    func testOnlyOtherMonitorsAreAskedAgain() {
        func monitor(_ id: CGDirectDisplayID, _ uuid: String) -> DisplayTarget {
            DisplayTarget(id: uuid, displayID: id, name: "Studio", isBuiltIn: false)
        }
        let two = [monitor(1, "A"), monitor(2, "B")]
        XCTAssertTrue(DisplayMediaKeys.same(two, two.reversed()), "the main display changed")
        XCTAssertFalse(DisplayMediaKeys.same(two, [two[0]]))
        XCTAssertFalse(DisplayMediaKeys.same(two, [monitor(1, "A"), monitor(3, "B")]), "a new number is a new port")
        XCTAssertFalse(DisplayMediaKeys.same(two, [monitor(1, "A"), monitor(2, "C")]))
    }

    func testASceneOpensItsAppsTogether() {
        var scene = SceneProfile(name: "Work")
        scene.launchApps = ["a", "b", "c"].map { SceneApp(bundleID: $0, name: $0) }
        scene.layoutName = "Two up"
        scene.keepAwakeMinutes = 30
        scene.quitApps = ["d", "e"].map { SceneApp(bundleID: $0, name: $0) }
        let steps = ScenePlanner.steps(scene), groups = ScenePlanner.groups(steps)
        XCTAssertEqual(groups.map(\.count), [3, 1, 1, 2])
        XCTAssertEqual(groups.flatMap { $0 }, steps, "in the same order")
        XCTAssertTrue(ScenePlanner.groups([]).isEmpty)
    }

    func testOnlyANormalWindowCountsAsOne() {
        func window(_ pid: pid_t, layer: Int = 0, height: CGFloat = 400) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": 300, "Height": height] as [String: CGFloat]]
        }
        XCTAssertEqual(SceneWindows.owners(in: [window(1), window(1), window(2, layer: 25), window(3, height: 22), window(4)]), [1, 4])
    }

    // MARK: Re-review 09-7

    func testAPinnedWindowIsLookedAtOftenOnlyWhileItIsWorkedIn() {
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: false, appsTell: true), 1)
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: false, appsTell: false), 0.4)
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: true, appsTell: true), 0.15, "the pointer leaves unannounced")
    }

    func testAWindowWithoutAnAppTellsNothing() {
        XCTAssertFalse(WindowNews(of: AXUIElementCreateApplication(-1), pid: -1) {}?.tellsOfMoves ?? false)
    }
}
