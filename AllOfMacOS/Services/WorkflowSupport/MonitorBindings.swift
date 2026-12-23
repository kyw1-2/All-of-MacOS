import AppKit
import SwiftUI
import IOKit.ps

/// Structural comparisons avoid tearing down unrelated event taps on every save.
struct MonitorBindings: Equatable {
    var triggers: [Trigger]
    var groups: [ActivationGroup]
    init(_ triggers: [Trigger], groups: [ActivationGroup], category: TriggerCategory? = nil) {
        self.triggers = triggers.filter { category == nil || $0.input.category == category }.map {
            var runtime = $0; runtime.isFavorite = false; return runtime
        }
        let ids = Set(self.triggers.compactMap(\.activationGroupID))
        // 9.2: a group's name is no business of a monitor's. Each letter of it
        // had all six registered again.
        self.groups = groups.filter { ids.contains($0.id) || $0.disableGlobalTriggers }.map(\.unnamed)
    }
}
