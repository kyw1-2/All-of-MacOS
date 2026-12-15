import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceIndexTests: XCTestCase {
    private func state(_ triggers: [Trigger]) -> AppState {
        let state = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        state.currentPreset.triggers = triggers
        return state
    }

    private func run(_ trigger: Trigger, at second: TimeInterval, legacy: Bool = false) -> GestureEvent {
        GestureEvent(gesture: trigger.input.displayName, timestamp: Date(timeIntervalSince1970: second),
                     fired: true, triggerID: legacy ? nil : trigger.id)
    }

    func testSameSizedPresetAndHistoryChangesInvalidateOnlyTheirPlan() {
        var first = Trigger(name: "One", input: .namedTrigger("review"))
        first.isFavorite = true
        var second = Trigger(name: "Two", input: .namedTrigger("tidy"))
        second.isEnabled = false
        let app = state([first, second])
        let source = PassthroughSubject<[GestureEvent], Never>()
        let event = run(first, at: 10)
        let history = WorkspaceValueProjection(initial: [event], publisher: source, project: { $0 })
        let cache = WorkspaceRunCache()
        func index() -> WorkspaceRunIndex { cache.index(state: app, activity: history) }

        let initial = index()
        XCTAssertTrue(initial.plan.byInput.isEmpty)
        XCTAssertEqual(initial.plan.enabledCount, 1)
        XCTAssertEqual(initial.latest, event.timestamp)
        XCTAssertEqual(initial.pins(limit: 4), [first])
        app.showingAddTrigger.toggle()
        source.send([event])
        for _ in 0..<100 { XCTAssertTrue(index().plan === initial.plan) }

        // Same trigger ID and event count, different name, position and actions.
        first.name = "Renamed"
        first.actions = [TriggerAction(actionType: .moveWindowLeft)]
        second.isFavorite = true
        app.currentPreset.triggers = [second, first]
        let edited = index()
        XCTAssertFalse(edited.plan === initial.plan)
        XCTAssertEqual(edited.resolve(event).trigger, first)
        XCTAssertEqual(edited.pins(limit: 1), [second])
        XCTAssertEqual(edited.pins(limit: 4), [second, first])
        app.currentPreset.triggers[1].isEnabled = false
        XCTAssertEqual(index().plan.enabledCount, 0)

        let beforeNewEvent = index()
        let replacement = run(second, at: 17)
        source.send([replacement])
        XCTAssertFalse(index().plan === beforeNewEvent.plan)
        XCTAssertEqual(index().latest, replacement.timestamp)
        XCTAssertEqual(index().plan.timestamps, [replacement.timestamp])
        source.send([])
        XCTAssertNil(index().latest)
        XCTAssertEqual(index().pins(limit: 2), [second, app.currentPreset.triggers[1]])
    }

    func testRebindingOldPublishersCannotInvalidateOrResolveNewSource() {
        let first = Trigger(name: "First", input: .namedTrigger("shared"))
        let second = Trigger(name: "Second", input: first.input)
        let old = state([first])
        let new = state([second])
        let changes = PassthroughSubject<[GestureEvent], Never>()
        let event = run(first, at: 1, legacy: true)
        let history = WorkspaceValueProjection(initial: [event], publisher: changes, project: { $0 })
        let cache = WorkspaceRunCache()
        XCTAssertEqual(cache.index(state: old, activity: history).resolve(event).trigger, first)
        XCTAssertEqual(cache.index(state: new, activity: history).resolve(event).trigger, second)

        let next = WorkspaceValueProjection(initial: [run(first, at: 1)], publisher: Empty<[GestureEvent], Never>(),
                                            project: { $0 })
        let current = cache.index(state: new, activity: next)
        XCTAssertNil(current.latest, "A deleted ID must not use a surviving input with the same name.")
        XCTAssertTrue(current.plan.byInput.isEmpty)
        old.currentPreset.triggers = []
        changes.send([])
        XCTAssertTrue(cache.index(state: new, activity: next).plan === current.plan)
    }

    func testBlankAndAmbiguousLegacyRecordsAndOutOfOrderEvents() {
        let first = Trigger(name: "First", input: .namedTrigger("shared"))
        let second = Trigger(name: "Second", input: first.input)
        var duplicate = first
        duplicate.name = "Duplicate ID"
        let latest = run(first, at: 54)
        let old = run(second, at: 10)
        let legacy = run(first, at: 70, legacy: true)
        let idle = GestureEvent(gesture: first.input.displayName, timestamp: Date(timeIntervalSince1970: 80), fired: false)
        let index = WorkspaceRunIndex(triggers: [first, duplicate, second], events: [latest, old, legacy, idle])
        XCTAssertEqual(index.resolve(latest).trigger, first, "First trigger wins a duplicate ID")
        XCTAssertNil(index.resolve(legacy).trigger)
        XCTAssertEqual(index.latest, latest.timestamp)
        XCTAssertEqual(index.plan.timestamps.sorted(), [old.timestamp, latest.timestamp, legacy.timestamp])
        let empty = WorkspaceRunIndex(triggers: [], events: [latest, legacy])
        XCTAssertNil(empty.latest)
        XCTAssertNil(empty.resolve(legacy).trigger)
        XCTAssertEqual(empty.plan.timestamps.count, 2, "Activity includes past runs of deleted automations")
    }

    func testLastVisibleRunGroupCollectsItsEntireTailEvenWhenLogOrderChanged() {
        let a = Trigger(name: "A", input: .namedTrigger("alpha"))
        let b = Trigger(name: "B", input: .namedTrigger("beta"))
        let events = [run(b, at: 22), run(a, at: 18), run(b, at: 20),
                      run(a, at: 24), run(b, at: 21, legacy: true)]
        let index = WorkspaceRunIndex(triggers: [a,b], events: events)
        let order = index.recent(captures: [], clips: [], limit: 2, lookback: 8)
        XCTAssertEqual(order.rows.map(\.source), [.run(3), .run(0)])
        XCTAssertEqual(order.rows.last?.dates, [events[0].timestamp, events[4].timestamp, events[2].timestamp])
        XCTAssertTrue(order === index.recent(captures: [], clips: [], limit: 2, lookback: 8))
        let less = index.recent(captures: [], clips: [], limit: 1, lookback: 8)
        XCTAssertFalse(order === less)
        XCTAssertEqual(less.rows.map(\.source), [.run(3)])
    }

    func testRecentOrderKeepsStableTiesButNeverCachesTheCurrentClipOrAction() {
        let a = Trigger(name: "A", input: .namedTrigger("alpha"))
        let b = Trigger(name: "B", input: .namedTrigger("beta"))
        let events = [run(a, at: 42), run(b, at: 42), run(a, at: 42)]
        let index = WorkspaceRunIndex(triggers: [a,b], events: events)
        var clip = ClipboardEntry(title: "First", createdAt: events[0].timestamp,
                                  lastCopiedAt: events[0].timestamp, items: [])
        func order() -> WorkspaceRecentOrder {
            index.recent(captures: [], clips: [WorkspaceClipboardSummary.Item(clip)], limit: 5, lookback: 8)
        }
        let initial = order()
        XCTAssertEqual(initial.rows.map(\.source), [.run(2), .run(1), .run(0), .clip(0)])
        XCTAssertEqual(Set(initial.rows.map(\.id)).count, 4)
        let reviewed = WorkspaceClipboardSummary.Item(clip)
        clip.contentRevision = UUID()
        clip.title = "Replacement"
        XCTAssertTrue(initial === order(), "Ordering is independent of content. Actions are rebuilt from live entries.")
        XCTAssertNil(reviewed.intent.resolve(clip), "Reusing order must never authorize the replacement")
        clip.lastCopiedAt.addTimeInterval(2)
        XCTAssertEqual(order().rows.first?.source, .clip(0))
        let afterCopy = order()
        clip.id = UUID()
        XCTAssertFalse(afterCopy === order())
    }

}
