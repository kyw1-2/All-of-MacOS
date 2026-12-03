import SwiftUI

/// 7.24 (menu bar spec §4.2, Rectangle/Moom): with no snap zones, three
/// starter sets; one click adds one and turns on Drag to Snap. Zones can be
/// edited afterwards as before. 7.38: the sets are offered on the empty
/// display of the map itself (`AOMMonitorCanvas.starters`); they had been
/// cards under the map, a screen away from the empty display that asked
/// for them.
enum SnapZoneStarters {
    static let sets: [CustomSnapZone.Collection] = [.essentials, .corners, .complete]

    @MainActor
    static func apply(_ set: CustomSnapZone.Collection, to appState: AppState) {
        let preset = appState.currentPreset
        appState.updateSnapSettings(zones: set.replacing(preset.customSnapZones), enabled: true,
                                    requiresOption: preset.snappingRequiresOption, showsPreview: preset.snappingShowsPreview)
        GestureHUD.shared.show(title: "Drag to Snap", detail: "\(set.layouts.count) zones added · drag a window to an edge")
    }
}
