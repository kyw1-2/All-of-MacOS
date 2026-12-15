import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

// Measurement-only branch: exact 99b8a111 attribution and index, renamed to coexist with the patch.
enum OldWorkspaceRunAttribution {
    static func resolve(_ event: GestureEvent, byID: [UUID: Trigger],
                        byInput: [String: [Trigger]]) -> (trigger: Trigger?, groupKey: String) {
        if let id = event.triggerID { return (byID[id], "run.\(id.uuidString)") }
        if let only = byInput[event.gesture], only.count == 1, let trigger = only.first {
            return (trigger, "run.\(trigger.id.uuidString)")
        }
        return (nil, "run.input.\(event.gesture)")
    }

    /// The activity line for a run.
    static func title(_ event: GestureEvent, trigger: Trigger?) -> String {
        if let trigger { return "Ran “\(trigger.displayName)”" }
        if let name = event.triggerName, !name.isEmpty {
            return event.triggerID == nil ? "Ran “\(name)”" : "Ran “\(name)” (deleted)"
        }
        if event.triggerID != nil { return "Ran a deleted automation (\(event.gesture))" }
        return "Ran \(event.gesture)"
    }
}

/// One render-local index for the status and Continue. Most logs use IDs
/// exclusively; resolving a shortcut display name is only needed for old
/// entries. A deleted ID never falls back to a similarly named trigger.
struct OldWorkspaceRunIndex {
    private let byID: [UUID: Trigger]
    private let byInput: [String: [Trigger]]
    let latest: Date?

    init(triggers: [Trigger], events: [GestureEvent]) {
        guard !events.isEmpty, !triggers.isEmpty else {
            byID = [:]
            byInput = [:]
            latest = nil
            return
        }
        let ids = Dictionary(triggers.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var inputs: [String: [Trigger]]?
        var newest: Date?
        // The log is usually chronological but restored timestamps can be
        // out of order. Older entries need no lookup once a newer one matches.
        for event in events.reversed() where event.fired {
            if event.triggerID == nil && inputs == nil {
                inputs = Dictionary(grouping: triggers, by: \.input.displayName)
            }
            if let newest, newest >= event.timestamp { continue }
            if let id = event.triggerID {
                guard ids[id] != nil else { continue }
            } else {
                guard inputs?[event.gesture]?.count == 1 else { continue }
            }
            newest = event.timestamp
        }
        byID = ids
        byInput = inputs ?? [:]
        latest = newest
    }

    func resolve(_ event: GestureEvent) -> (trigger: Trigger?, groupKey: String) {
        OldWorkspaceRunAttribution.resolve(event, byID: byID, byInput: byInput)
    }
}


@MainActor
final class WorkspacePairedProbeTests: XCTestCase {
    private struct Projection {
        var on: Bool
        var enabled: Int
        var pinCount: Int
        var visible: [Trigger]
        var latest: Date?
        var timestamps: [Date]
        var recent: [String]
        var checksum: Int {
            enabled + pinCount + visible.count + (on ? 1 : 0)
                + timestamps.count + Int(latest?.timeIntervalSince1970 ?? 0) + recent.count
        }
    }

    // The 8.1.1 Now render path: status, pin list, Today source and (optional) 40 recent attributions.
    @inline(never)
    private func before(_ app: AppState, _ history: WorkspaceValueProjection<[GestureEvent]>, lookups: Int) -> Projection {
        let triggers = app.currentPreset.triggers
        let events = history.value
        let index = OldWorkspaceRunIndex(triggers: triggers, events: events)
        let pins = triggers.filter(\.isFavorite)
        let groups = events.suffix(lookups).reversed().map { index.resolve($0).groupKey }
        return Projection(on: triggers.contains(where: \.isEnabled), enabled: triggers.filter(\.isEnabled).count,
                          pinCount: pins.count, visible: Array(pins.prefix(4)), latest: index.latest,
                          timestamps: events.map(\.timestamp), recent: groups)
    }

    @inline(never)
    private func after(_ app: AppState, _ history: WorkspaceValueProjection<[GestureEvent]>,
                       _ cache: WorkspaceRunCache, lookups: Int) -> Projection {
        let index = cache.index(state: app, activity: history)
        let groups = history.value.suffix(lookups).reversed().map { index.resolve($0).groupKey }
        return Projection(on: index.plan.enabledCount > 0, enabled: index.plan.enabledCount,
                          pinCount: index.plan.pinOffsets.count, visible: index.pins(limit: 4), latest: index.latest,
                          timestamps: index.plan.timestamps, recent: groups)
    }

    private func sample(count: Int, legacy: Bool) {
        var triggers: [Trigger] = []
        for n in 0..<count {
            var trigger = Trigger(name: "Automation \(n)", input: .namedTrigger("Key \(n % (count - 4))"))
            trigger.isFavorite = n.isMultiple(of: 11)
            trigger.isEnabled = !n.isMultiple(of: 7)
            trigger.actions = [TriggerAction(actionType: .moveWindowLeft)]
            triggers.append(trigger)
        }
        var events: [GestureEvent] = []
        for n in 0..<2048 {
            let trigger = triggers[(n * 17) % count]
            let old = legacy && n.isMultiple(of: 4)
            let id = old ? nil : (n.isMultiple(of: 13) ? UUID() : trigger.id)
            let second = n.isMultiple(of: 127) ? n + 1000 : n
            events.append(GestureEvent(gesture: trigger.input.displayName, timestamp: Date(timeIntervalSince1970: Double(second)),
                                       fired: true, triggerID: id))
        }
        let state = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        state.currentPreset.triggers = triggers
        let history = WorkspaceValueProjection(initial: events, publisher: Empty<[GestureEvent], Never>(), project: { $0 })
        let cache = WorkspaceRunCache()
        let a = OldWorkspaceRunIndex(triggers: triggers, events: events)
        let b = cache.index(state: state, activity: history)
        for event in events {
            let old = a.resolve(event)
            let new = b.resolve(event)
            XCTAssertEqual(old.trigger, new.trigger)
            XCTAssertEqual(old.groupKey, new.groupKey)
        }
        for (mode, lookups, calls) in [("cold", 40, 1), ("warm-index", 0, 16), ("warm-plus-40", 40, 12)] {
            func old() -> Projection { before(state, history, lookups: lookups) }
            func new() -> Projection { after(state, history, mode == "cold" ? WorkspaceRunCache() : cache, lookups: lookups) }
            let first = old()
            let second = new()
            XCTAssertEqual(first.on, second.on)
            XCTAssertEqual(first.enabled, second.enabled)
            XCTAssertEqual(first.pinCount, second.pinCount)
            XCTAssertEqual(first.visible, second.visible)
            XCTAssertEqual(first.latest, second.latest)
            XCTAssertEqual(first.timestamps.sorted(), second.timestamps.sorted())
            XCTAssertEqual(first.recent, second.recent)
            func measureCall(_ body: () -> Projection) -> (Int, Int) {
                var digest = 0
                let start = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<calls { digest &+= body().checksum }
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                return (Int(elapsed) / calls, digest)
            }
            var aSamples: [Int] = []
            var bSamples: [Int] = []
            var checksum = 0
            for pair in 0..<37 {
                let x: (Int, Int)
                let y: (Int, Int)
                if pair.isMultiple(of: 2) { x = measureCall(old); y = measureCall(new) }
                else { y = measureCall(new); x = measureCall(old) }
                XCTAssertEqual(x.1, y.1)
                if pair < 6 { continue }
                checksum &+= y.1
                aSamples.append(x.0)
                bSamples.append(y.0)
            }
            let meta = "triggers=\(count) events=\(events.count) legacy=\(legacy) mode=\(mode) pairs=31 warmup=6 calls=\(calls) checksum=\(checksum)"
            print("WORKSPACE_AB_NS \(meta) A=\(aSamples) B=\(bSamples)")
        }
    }

    func testWarmAndColdProjections() {
        for count in [64, 1000] {
            sample(count: count, legacy: false)
            sample(count: count, legacy: true)
        }
    }
}
