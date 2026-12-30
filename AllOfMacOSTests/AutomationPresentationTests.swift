import XCTest
@testable import AllOfMacOS

@MainActor
final class AutomationPresentationTests: XCTestCase {
    private var input: TriggerInput { .keyboardShortcut(KeyboardShortcut(keyCode: 17, modifiers: .option)) }
    private var start: Date { Date(timeIntervalSince1970: 1_800_001_800) }

    func testEmptyFilterPreservesSearchWhenScopeOrInputAlreadyHasNoRows() {
        let scoped = [Trigger(name: "집중 작업", input: input)]
        XCTAssertEqual(ModernGesturesWorkspace.emptyFilter(in: [], input: .keyboard), .scope)
        XCTAssertEqual(ModernGesturesWorkspace.emptyFilter(in: scoped, input: .trackpad), .input)
        XCTAssertEqual(ModernGesturesWorkspace.emptyFilter(in: scoped, input: .keyboard), .search)
        XCTAssertEqual(ModernGesturesWorkspace.emptyFilter(in: scoped, input: .all), .search)
    }

    func testTheScopeFilterNamesTheActualChoice() {
        XCTAssertEqual(ModernGesturesWorkspace.scopeFilterTitle(showsAll: true, group: "Work", app: nil), "All apps")
        XCTAssertEqual(ModernGesturesWorkspace.scopeFilterTitle(showsAll: false, group: "Work", app: nil), "Work")
        XCTAssertEqual(ModernGesturesWorkspace.scopeFilterTitle(showsAll: false, group: nil, app: nil), "For every app")
        XCTAssertEqual(ModernGesturesWorkspace.scopeFilterTitle(showsAll: false, group: nil, app: "Safari"), "Safari")
        XCTAssertEqual(ModernGesturesWorkspace.scopeFilterTitle(showsAll: false, group: nil, app: "A Very Long Application Name"), "A Very Long Applica…")
    }

    func testRunCountPrefersStableIDsAndRejectsAmbiguousLegacyInputAfterFiltering() {
        let a = Trigger(name: "Personal", input: input)
        let b = Trigger(name: "Shared", input: input)
        let subset = AutomationRunsToday.Membership(visible: [a], all: [a, b])
        let everything = AutomationRunsToday.Membership(visible: [a, b], all: [a, b])
        func event(_ id: UUID?, name: String? = nil, at second: Double = 0) -> GestureEvent {
            GestureEvent(gesture: name ?? input.displayName, timestamp: start.addingTimeInterval(second), fired: true,
                         triggerID: id)
        }
        let history = [event(a.id, name: "Renamed input"), event(b.id), event(nil), event(UUID()),
                       event(a.id, at: -1), event(a.id, at: 86_400)]
        let source = GestureStatistics(testEvents: history)
        let cache = AutomationRunsToday.Projection()
        let day = DateInterval(start: start, duration: 86_400)
        XCTAssertEqual(cache.read(source, matches: subset, day: day), 1)
        XCTAssertEqual(cache.read(source, matches: everything, day: day), 3)
        XCTAssertEqual(cache.read(source, matches: subset, day: day), 1)
        XCTAssertEqual(cache.read(source, matches: subset, day: DateInterval(start: day.end, duration: 86_400)), 1)
        source.reset()
        XCTAssertEqual(cache.read(source, matches: everything, day: day), 0)
    }

    func testInspectorAndExpandedStepRequireCurrentEnabledStepWithoutExecutingAnything() {
        let action = TriggerAction(actionType: .showHUD)
        var owner = Trigger(name: "Demo", input: input)
        owner.actions = [action]
        XCTAssertEqual(ModernGesturesWorkspace.runnableStep(action, for: owner, current: owner), action)
        XCTAssertNil(ModernGesturesWorkspace.runnableStep(action, for: owner, current: nil))
        var edited = owner
        edited.actions[0].parameters.text = "Edit"
        XCTAssertNil(ModernGesturesWorkspace.runnableStep(action, for: owner, current: edited))
        edited.actions[0].isEnabled = false
        XCTAssertNil(ModernGesturesWorkspace.runnableStep(edited.actions[0], for: edited, current: edited))
        var other = Trigger(name: owner.name, input: input)
        other.actions = [action]
        XCTAssertNil(ModernGesturesWorkspace.runnableStep(action, for: owner, current: other))
    }

    func testSameLengthAndLastTimestampDoNotReuseDifferentOwnersOrStaleData() {
        let tap = GestureEvent(gesture: input.displayName, timestamp: start, fired: true)
        let miss = GestureEvent(gesture: input.displayName, timestamp: start, fired: false)
        let a = Trigger(name: "A", input: input)
        let rows = AutomationRunsToday.Membership(visible: [a], all: [a])
        let day = DateInterval(start: start, duration: 86_400)
        let cache = AutomationRunsToday.Projection()
        let old = GestureStatistics(testEvents: [tap, miss])
        let new = GestureStatistics(testEvents: [miss, miss])
        XCTAssertEqual(cache.read(old, matches: rows, day: day), 1)
        XCTAssertEqual(cache.read(new, matches: rows, day: day), 0)
        XCTAssertEqual(AutomationRunsToday.count([tap], since: start, names: rows.names), 1)
        XCTAssertEqual(AutomationRunsToday.count([miss], since: start, names: rows.names), 0)
    }
}
