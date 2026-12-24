import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: gestures, keys, the pointer and actions, read line by line.
@MainActor
final class AOM931Read12Tests: XCTestCase {
    /// macOS says the same for a percent less as for the plug pulled.
    func testAPowerAutomationRunsOnceForEachTurn() {
        var power = PowerSourceTurns(onAC: true)
        XCTAssertFalse(power.turned(onAC: true), "a percent more while it charges")
        XCTAssertTrue(power.turned(onAC: false), "unplugged")
        XCTAssertFalse(power.turned(onAC: false), "a percent less")
        XCTAssertFalse(power.turned(onAC: false))
        XCTAssertTrue(power.turned(onAC: true), "plugged in again")
        XCTAssertFalse(power.turned(onAC: true))
    }

    /// Two windows with the title asked for: the one used last is meant.
    func testAWindowIsLookedForInTheAppsUsedLast() {
        func order(_ apps: [pid_t], _ recent: [pid_t]) -> [pid_t] { ParityActions.byRecentUse(apps, id: { $0 }, recent: recent) }
        XCTAssertEqual(order([10, 20, 30, 40], [30, 40, 99, 30]), [30, 40, 10, 20])
        XCTAssertEqual(order([10, 20, 30], []), [10, 20, 30], "as they were")
        XCTAssertEqual(order([], [10]), [])
    }

    /// The form shows the first input of its list before one is chosen, and
    /// that is what the step does.
    func testAMonitorInputStepStartsWithTheInputItShows() {
        XCTAssertEqual(MonitorVCP.inputSources.first?.code, UInt16(ParityActions.defaultDisplayInput))
        XCTAssertTrue(MonitorVCP.validInputSource(UInt16(ParityActions.defaultDisplayInput)))
    }

    /// A choice that is gone is named, and one the step still finds by its
    /// name isn't called deleted.
    func testAChoiceThatIsGoneIsNamed() {
        let scenes = [(id: "a", name: "Work"), (id: "b", name: "Evening")]
        var step = ActionParameters()
        XCTAssertNil(ParityActionForm.missingScene(step, in: scenes), "none chosen")
        step.sceneID = "b"
        XCTAssertNil(ParityActionForm.missingScene(step, in: scenes))
        step.sceneID = "c"
        step.sceneName = "Class"
        XCTAssertEqual(ParityActionForm.missingScene(step, in: scenes), "Class (deleted)")
        step.sceneName = "work"
        XCTAssertEqual(ParityActionForm.missingScene(step, in: scenes), "Work")
        XCTAssertEqual(ParityActionForm.named("Ideas", among: []), "Ideas (deleted)")
    }
}
