import AOMCore
import XCTest
@testable import AllOfMacOS

@MainActor
final class FocusPresentationTests: XCTestCase {
    private func withRules(_ body: (FocusListsStore, FocusIdleRule) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            FocusStorage.flush()
            try? FileManager.default.removeItem(at: folder)
        }
        let model = FocusListsStore(directory: folder)
        let rule = FocusIdleRule(bundleID: "com.example.a", name: "Example A")
        model.insertIdleRule(rule, at: 0)
        try body(model, rule)
    }

    func testOnlyRulesThatCanQuitOfferManualReview() {
        var hide = FocusIdleRule(bundleID: "com.example.a", name: "A", quitAfterMinutes: nil,
                                 quitsUnderMemoryPressure: false)
        XCTAssertFalse(FocusIdleAppsSection.hasQuitRule(in: []))
        XCTAssertFalse(FocusIdleAppsSection.hasQuitRule(in: [hide]))
        hide.quitsUnderMemoryPressure = true
        XCTAssertTrue(FocusIdleAppsSection.hasQuitRule(in: [hide]))
        hide.isEnabled = false
        XCTAssertFalse(FocusIdleAppsSection.hasQuitRule(in: [hide]))
        let timed = FocusIdleRule(bundleID: "com.example.b", name: "B", quitAfterMinutes: 60,
                                  quitsUnderMemoryPressure: false)
        XCTAssertTrue(FocusIdleAppsSection.hasQuitRule(in: [hide, timed]))
    }

    func testNoQuitTimerIsNotAnAssuranceThatLowMemoryCannotQuitTheApp() {
        var options = FocusSettings()
        var rule = FocusIdleRule(bundleID: "com.example.a", name: "A", hideAfterMinutes: nil,
                                 quitAfterMinutes: nil, quitsUnderMemoryPressure: true)
        func detail(_ moduleOn: Bool = true) -> String {
            FocusIdleAppsSection.automationDetail([rule], options: options, moduleOn: moduleOn)
        }
        let timerless = "Apps can quit when memory runs low, even without a timer."
        XCTAssertTrue(FocusIdleAppsSection.hasQuitRule(in: [rule]))
        XCTAssertTrue(detail().contains("saved"))
        options.idleAppsEnabled = true
        XCTAssertNotEqual(detail(), timerless)
        options.memoryPressureEnabled = true
        XCTAssertEqual(detail(), timerless)
        XCTAssertTrue(detail(false).contains("paused"))
        rule.isEnabled = false
        XCTAssertNotEqual(detail(), timerless)
        rule.isEnabled = true
        rule.quitAfterMinutes = 30
        XCTAssertTrue(detail().contains("also"))
        rule.quitsUnderMemoryPressure = false
        XCTAssertTrue(detail().contains("Only the timers"))
    }

    func testCustomIntervalsStayVisibleOnceAndWholeHoursDoNotShowZeroMinutes() {
        XCTAssertEqual(FocusIntervalChoices.including(47, in: [30, 45, 60]), [30, 45, 47, 60])
        XCTAssertEqual(FocusIntervalChoices.including(45, in: [30, 45, 60]), [30, 45, 60])
        XCTAssertEqual(FocusIntervalChoices.including(nil, in: [15]), [15])
        XCTAssertEqual(FocusIntervalChoices.including(.max, in: [15]), [15])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(FocusNextBreak.remaining(now, now: now), "now")
        XCTAssertEqual(FocusNextBreak.remaining(now.addingTimeInterval(1), now: now), "in 1 min")
        XCTAssertEqual(FocusNextBreak.remaining(now.addingTimeInterval(3600), now: now), "in 1 h")
        XCTAssertEqual(FocusNextBreak.remaining(now.addingTimeInterval(3601), now: now), "in 1 h 1 min")
    }

    func testRestorePreservesUnrelatedEditsAndExpiresAfterKeyboardUndoRedo() throws {
        try withRules { store, rule in
            let change = try XCTUnwrap(FocusRuleRemoval(rule, store: store))
            let manager = UndoManager()
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            AOMUndo.perform("Remove Rule", undoManager: manager, perform: change.remove, revert: change.restore)
            manager.endUndoGrouping()
            XCTAssertTrue(change.canRestoreFromToast)
            let another = FocusIdleRule(bundleID: "com.example.b", name: "B")
            store.insertIdleRule(another, at: 0)
            manager.undo()
            XCTAssertEqual(store.lists.idleRules, [rule, another])
            manager.redo()
            XCTAssertEqual(store.lists.idleRules, [another])
            XCTAssertFalse(change.canRestoreFromToast)
        }
    }

    func testRestoringNeverDuplicatesAppOrRemovesANewerRule() throws {
        try withRules { store, rule in
            let change = try XCTUnwrap(FocusRuleRemoval(rule, store: store))
            change.remove()
            let another = FocusIdleRule(bundleID: rule.bundleID, name: rule.name)
            store.insertIdleRule(another, at: 0)
            XCTAssertFalse(change.canRestoreFromToast)
            change.restore()
            change.remove()
            XCTAssertEqual(store.lists.idleRules, [another])
        }
        try withRules { store, rule in
            let change = try XCTUnwrap(FocusRuleRemoval(rule, store: store))
            change.remove()
            change.restore()
            var revised = rule
            revised.isEnabled.toggle()
            store.updateIdleRule(revised)
            change.remove()
            XCTAssertEqual(store.lists.idleRules, [revised])
            XCTAssertNil(FocusRuleRemoval(rule, store: store))
        }
    }
}
