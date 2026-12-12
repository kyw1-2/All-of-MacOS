import SwiftUI

/// Configuration, actual drag monitoring and a matching display setup are
/// distinct. None of these presentation decisions reads the window server.
enum WindowTilingOverview {
    static func status(global: Bool, drag: Bool, swipe: Bool, hasZones: Bool, monitoring: Bool) -> AOMStatus {
        guard global else { return AOMStatus("Paused", tone: .neutral) }
        guard drag else { return AOMStatus(swipe ? "Swipe enabled" : "Off", tone: .neutral) }
        guard hasZones else { return AOMStatus("No zones on", tone: .warning) }
        return monitoring ? AOMStatus("Listening for drags", tone: .success) : AOMStatus("Not listening", tone: .warning)
    }

    /// The monitor map stays at least 380 pt wide. A second monitor needs
    /// more room for its starter menu; with many displays give it the row.
    static func inspectorWidth(contentWidth: CGFloat, displayCount: Int) -> CGFloat? {
        guard contentWidth.isFinite, displayCount <= 2 else { return nil }
        let inspector = min(304, max(256, (contentWidth * 0.33).rounded()))
        let map = contentWidth - inspector - AOMSpace.x4
        return map >= (displayCount > 1 ? 540 : 380) ? inspector : nil
    }

    /// Building candidate zones allocates IDs. Match only sets of the right
    /// length, once for the entire strip; never change the stored layout.
    static func collection(for zones: [CustomSnapZone]) -> CustomSnapZone.Collection? {
        let enabled = zones.filter(\.isEnabled)
        let ids = Set(enabled.map(\.id))
        return CustomSnapZone.Collection.allCases.first { collection in
            collection.layouts.count == enabled.count && Set(collection.replacing(enabled).map(\.id)) == ids
        }
    }

    struct Profile: Equatable {
        let name: String
        let detail: String
        let matched: Bool

        init(automatic: Bool, profiles: [SnapLayoutProfile], displayIDs: [String]) {
            let match = DisplayTopology.matching(profiles, ids: displayIDs)
            matched = automatic && match != nil
            if automatic, let match {
                name = match.name
                detail = displayIDs.count == 1 ? "Saved for this display" : "Saved for these \(displayIDs.count) displays"
            } else {
                name = "Default layout"
                if displayIDs.isEmpty { detail = "No display identified" }
                else if let match { detail = "Switch automatically to use “\(match.name)”" }
                else { detail = "No profile for this setup" }
            }
        }
    }
}
