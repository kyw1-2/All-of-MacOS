import AOMCore
import Foundation

/// A trigger acknowledgement is never proof an action succeeded. Don't
/// announce it if the selected action already has its own visual feedback.
enum GestureHUDSignal {
    static func post(name: String, actions: [TriggerAction]) {
        guard let summary = detail(for: actions) else { return }
        NotificationCenter.default.post(name: .gestureDidFire, object: nil,
                                        userInfo: ["name": name, "actions": summary])
    }

    static func detail(for actions: [TriggerAction]) -> String? {
        var labels: [String] = []
        var hasExplicitHUD = false
        func visit(_ actions: [TriggerAction], depth: Int) {
            guard depth <= 8 else { return } // Same bound as ActionTree.
            for action in actions where action.isEnabled {
                let type = action.actionType
                if type == .showHUD {
                    hasExplicitHUD = true
                } else if type.canContainChildren {
                    visit(action.parameters.children ?? [], depth: depth + 1)
                    if type.canContainElseChildren {
                        visit(action.parameters.elseChildren ?? [], depth: depth + 1)
                    }
                } else if !hasOwnFeedback(type) {
                    labels.append(type.rawValue)
                }
            }
        }
        visit(actions, depth: 0)
        // Never overwrite the result of an explicit Show HUD workflow step.
        return hasExplicitHUD || labels.isEmpty ? nil : labels.joined(separator: " → ")
    }

    private static func hasOwnFeedback(_ type: ActionType) -> Bool {
        // Save Layout is not a visible placement change.
        if type.category == .windowManagement { return type != .saveWindowLayout }
        switch type {
        case .switchSpaceLeft, .switchSpaceRight, .switchToDesktop,
             .moveWindowToPreviousSpace, .moveWindowToNextSpace, .moveWindowToDesktop,
             .missionControl, .appExpose, .showDesktop, .launchpad,
             .activateApplication, .launchApplication, .hideApplication, .hideOtherApps, .toggleApplication,
             .showWindowSwitcher, .showCheatSheet, .showAudioMixer, .showClipboardHistory, .showPasteStack,
             .volumeUp, .volumeDown, .muteVolume, .brightnessUp, .brightnessDown, .toggleDarkMode,
             .wait:
            return true
        default:
            return false
        }
    }
}
