import AppKit
import SwiftUI
import IOKit.ps

/// Structural comparisons avoid tearing down unrelated event taps on every save.
struct MonitorBindings: Equatable {
    var triggers: [Trigger]
    var groups: [ActivationGroup]
    init(_ triggers: [Trigger], groups: [ActivationGroup]) {
        self.triggers = triggers.map { var runtime = $0; runtime.isFavorite = false; runtime.folder = nil; return runtime }
        let ids = Set(self.triggers.compactMap(\.activationGroupID))
        // 9.2: a group's name is no business of a monitor's. Each letter of it
        // had all six registered again.
        self.groups = groups.filter { ids.contains($0.id) || $0.disableGlobalTriggers }.map(\.unnamed)
    }
}

/// What the monitors were told last. 9.2 (re-review 13-10): for each of the six
/// all automations were sorted, copied and compared anew, at every letter typed
/// into one of them.
struct MonitorBook {
    private var all: MonitorBindings?
    private var kinds: [TriggerCategory: MonitorBindings] = [:]

    /// The kinds of input whose automations or groups changed; nil when none
    /// did, not even one of the kinds no monitor listens for.
    mutating func changes(_ triggers: [Trigger], groups: [ActivationGroup], force: Bool = false) -> Set<TriggerCategory>? {
        let next = MonitorBindings(triggers, groups: groups)
        guard force || next != all else { return nil }
        all = next
        let sorted = Dictionary(grouping: next.triggers, by: \.input.category)
        return Set(TriggerCategory.inputCategories.filter { kind in
            let own = MonitorBindings(sorted[kind] ?? [], groups: groups)
            defer { kinds[kind] = own }
            return force || own != kinds[kind]
        })
    }
}
