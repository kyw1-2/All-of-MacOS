import AppKit
import AOMCore
import XCTest
@testable import AllOfMacOS

final class TriggerResolve910Tests: XCTestCase {
    private struct Binding: Equatable {
        var id: Int
        var group: UUID?
        var app: String?
        var modifiers: UInt?
    }

    // The previous group walk on exactly the same bindings.
    private func reference(_ items: [Binding], _ groups: [ActivationGroup]) -> [Binding] {
        Self.resolve(items, payload: true, frontBundleID: "app", payloadOf: { _ in true },
                                appBundleIDOf: { $0.app }, requiredModifiersOf: { $0.modifiers },
                                groups: groups, activationGroupIDOf: { $0.group })
    }

    private func actual(_ items: [Binding], _ groups: [ActivationGroup]) -> [Binding] {
        TriggerResolver.resolve(items, payload: true, frontBundleID: "app", payloadOf: { _ in true },
                                appBundleIDOf: { $0.app }, requiredModifiersOf: { $0.modifiers },
                                groups: groups, activationGroupIDOf: { $0.group })
    }

    private func groups(_ count: Int) -> [ActivationGroup] {
        (0..<count).map { i in
            var group = ActivationGroup(name: String(i))
            group.appliesToAllApps = true
            return group
        }
    }

    func testPriorityExclusionsOptOutAndOrder() {
        var groups = groups(6)
        groups[0].disableGlobalTriggers = true
        groups[1].isEnabled = false
        groups[2].excludedBundleIDs = ["app"]
        var items = [Binding(id: 1), Binding(id: 2, modifiers: 0), Binding(id: 3, app: "other")]
        for i in [5, 1, 2, 3, 3, 4] {
            items.append(Binding(id: items.count + 1, group: groups[i].id))
            items.append(Binding(id: items.count + 1, group: groups[i].id, modifiers: 0))
        }
        items.append(Binding(id: 99, app: "app"))
        for start in 0...groups.count {
            let remaining = Array(groups.dropFirst(start))
            for end in 0...items.count {
                let input = Array(items.prefix(end))
                XCTAssertEqual(actual(input, remaining), reference(input, remaining))
            }
        }
    }

    func testSparseAndSharedChords() {
        for (n, bindings, repeats) in [(32, 1, 200), (200, 80, 10)] {
            let configured = groups(n)
            let items = (0..<bindings).map { Binding(id: $0, group: configured[n - 1].id) }
            Speed99.compare("triggers-\(n)x\(bindings)-\(repeats)", before: {
                (0..<repeats).map { _ in self.reference(items, configured) }
            }, after: {
                (0..<repeats).map { _ in self.actual(items, configured) }
            })
        }
    }

    static func resolve<Item, Payload: Equatable>(
        _ items: [Item],
        payload: Payload,
        frontBundleID: String?,
        payloadOf: (Item) -> Payload?,
        appBundleIDOf: (Item) -> String?,
        modifiers: UInt = 0,
        requiredModifiersOf: (Item) -> UInt? = { _ in nil },
        groups: [ActivationGroup] = [],
        activationGroupIDOf: (Item) -> UUID? = { _ in nil }
    ) -> [Item] {
        let interval = AOMPerformance.begin("Trigger.resolve")
        defer { AOMPerformance.end("Trigger.resolve", interval) }
        let candidates = items.filter { payloadOf($0) == payload && TriggerResolver.modifiersMatch(requiredModifiersOf($0), modifiers) }
        guard !candidates.isEmpty else { return [] } // Fast path for unrelated keyboard/mouse events.
        let appSpecific = candidates.filter {
            activationGroupIDOf($0) == nil && appBundleIDOf($0) != nil && appBundleIDOf($0) == frontBundleID
        }
        // Explicit app bindings always beat grouped and global bindings.
        if !appSpecific.isEmpty {
            let exact = appSpecific.filter { requiredModifiersOf($0) != nil }
            return exact.isEmpty ? appSpecific : exact
        }
        // The first configured matching group with bindings wins. Disabled groups
        // and excluded apps never participate, even if they still own triggers.
        let activeGroups = groups.filter { $0.matches(frontBundleID) }
        for group in activeGroups {
            let matched = candidates.filter { activationGroupIDOf($0) == group.id }
            if !matched.isEmpty {
                let exact = matched.filter { requiredModifiersOf($0) != nil }
                return exact.isEmpty ? matched : exact
            }
        }
        // A matching group's opt-out blocks *only global* bindings, not app overrides.
        if activeGroups.contains(where: { $0.disableGlobalTriggers }) { return [] }
        let global = candidates.filter { appBundleIDOf($0) == nil && activationGroupIDOf($0) == nil }
        let exact = global.filter { requiredModifiersOf($0) != nil }
        return exact.isEmpty ? global : exact
    }
}
