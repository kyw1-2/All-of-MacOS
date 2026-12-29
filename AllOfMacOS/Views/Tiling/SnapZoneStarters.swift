import SwiftUI

/// A starter is one click only for an empty default layout. Otherwise keep
/// the reviewed zones (including their disabled state) unless the user
/// explicitly chooses to replace them.
enum SnapZoneStarters {
    static let sets: [CustomSnapZone.Collection] = [.essentials, .corners, .complete]

    struct Target: Equatable {
        let presetID: UUID
        let profileID: UUID?
        let displayIDs: [String]
        let selectedID: Int?
        let zones: [CustomSnapZone]
        let drag: Bool
        var isStarter: Bool { profileID == nil && zones.isEmpty }
    }

    struct Review {
        let target: Target
        let set: CustomSnapZone.Collection
        let replacement: [CustomSnapZone]
        let additions: [CustomSnapZone]
        let removed: Int
        let reenabled: Int

        init(_ set: CustomSnapZone.Collection, target: Target) {
            self.target = target
            self.set = set
            // Match the model's destination tolerance. Unlike addingMissing,
            // compute the entire request before applying the 32-zone limit.
            let next = set.replacing(target.zones)
            let oldIDs = Set(target.zones.map(\.id))
            let nextIDs = Set(next.map(\.id))
            replacement = next
            additions = next.filter { !oldIDs.contains($0.id) }
            removed = oldIDs.subtracting(nextIDs).count
            reenabled = target.zones.filter { !$0.isEnabled && nextIDs.contains($0.id) }.count
        }

        var fits: Bool { target.zones.count + additions.count <= 32 }
        var message: String {
            var text = fits
                ? "Adding keeps all \(target.zones.count) existing zones, including any turned off."
                : "Adding \(additions.count) would exceed the 32-zone limit. Edit Snap Zones to make room."
            if additions.isEmpty { text = "All destinations are already set up." }
            text += " Replacing removes \(removed) and turns \(reenabled) back on."
            if !target.drag { text += " Drag to Snap stays off." }
            return text
        }

        func result(replacing: Bool, current: Target) -> [CustomSnapZone]? {
            guard current == target, target.selectedID != nil,
                  Set(target.zones.map(\.id)).count == target.zones.count else { return nil }
            if replacing { return replacement }
            guard fits, !additions.isEmpty else { return nil }
            return target.zones + additions
        }
    }
}
