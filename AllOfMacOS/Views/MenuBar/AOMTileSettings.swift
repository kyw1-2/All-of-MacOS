import AOMCore
import SwiftUI

/// 9.4 (U16): the first line of a right-click on anything in the menu bar
/// panel is the same: "Open Settings for …", and where that is.
enum AOMTileSettings: Equatable {
    /// A section of Settings or one of its rows ("ai#agentLimits").
    case settings(String)
    /// A page that has the tool's settings on it.
    case page(AOMMainTab)

    @MainActor static func of(_ tile: String) -> AOMTileSettings {
        switch tile {
        case "keepAwake", "warmth", "brightness", "wifi", "bluetooth", "darkMode": .page(.tools)
        case "focus": .page(.focus)
        case "volume", "appAudio", "micMute": .page(.audio)
        case "snap": .page(.snapping)
        case "shelf": .page(.files)
        case "clipboard", "saveCopies": .settings(SettingsCategory.clipboard.rawValue)
        case "captureArea", "copyText": .settings(AOMSettingsLink.captureFormat)
        case "recording": .settings(AOMSettingsLink.recordingFormat)
        case "agentLimits": .settings(AOMSettingsLink.agentLimits)
        case "mirror": .settings(SettingsCategory.permissions.rawValue)
        // Nothing to set but the key that starts them.
        case "color", "cleaning", "lock": .settings(AOMSettingsLink.commandKeys)
        default: .settings(SettingsCategory.menuBar.rawValue)
        }
    }

    @MainActor func open() {
        switch self {
        case .settings(let place): AOMSettingsLink.open(place)
        case .page(let tab): AppDelegate.current?.showMainWindow(on: tab)
        }
    }
}

extension AOMBarAction {
    @MainActor static func settings(_ name: String, at place: AOMTileSettings, close: @escaping @MainActor () -> Void = {}) -> AOMBarAction {
        AOMBarAction(id: "tile.settings", title: "Open Settings for \(name)", identity: .neutral("gearshape"), run: {
            close()
            DispatchQueue.main.async { place.open() }
        })
    }

    @MainActor static func settings(_ name: String, at place: String) -> AOMBarAction { settings(name, at: .settings(place)) }
}
