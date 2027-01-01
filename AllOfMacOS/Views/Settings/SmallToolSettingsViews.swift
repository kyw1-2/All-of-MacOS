import AOMCore
import AppKit
import SwiftUI

/// 7.28: Settings › General rows of the roadmap-16 features.
struct WindowDimSettingsView: View {
    /// 9.3.1: a shortcut turns it on and off too; the switch kept what it had
    /// when the page was made.
    @AppStorage(WindowDimmer.enabledKey) private var enabled = false
    @AppStorage(WindowDimmer.intensityKey) private var intensity = WindowDimmer.defaultIntensity
    @State private var excluded = WindowDimmer.shared.excluded

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMToggleRow("Dim behind the front window", detail: "Not in full screen; clicks pass through",
                         isOn: Binding(get: { enabled }, set: { WindowDimmer.shared.setEnabled($0) }))
            AOMSettingRow("Strength", indent: true) {
                AOMRowSlider("Dimming strength", value: $intensity, in: WindowDimmer.intensityRange, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
            }
            AOMAppsField("Never dim for", empty: "No exceptions.", bundleIDs: $excluded)
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
        }
        .onChange(of: intensity) { _, _ in WindowDimmer.shared.intensityChanged() }
        .onChange(of: excluded) { _, value in WindowDimmer.shared.excluded = value }
    }
}

/// 9.15: buttons that open or start something, their names whole. Five beside
/// each other were “Draw on Scr…” and “Highlight Poi…”.
private struct SettingButtons: View {
    let buttons: [(title: String, act: () -> Void)]

    var body: some View {
        // 9.16: side by side from where the titles start. In even columns each
        // stood in the middle of its own.
        AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) {
            ForEach(buttons, id: \.title) { Button($0.title, action: $0.act) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
    }
}

struct PresenterSettingsView: View {
    @AppStorage(PresenterOverlay.fadeKey) private var fade = 0.0
    @AppStorage(PresenterOverlay.spotlightRadiusKey) private var radius = 140.0
    @AppStorage(PresenterOverlay.dimOthersKey) private var dimOthers = false
    @AppStorage(PresenterOverlay.keysTooKey) private var keysToo = false
    @AppStorage(KeystrokeOverlay.shortcutsOnlyKey) private var shortcutsOnly = false
    @ObservedObject private var keys = KeystrokeOverlay.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingButtons(buttons: [
                ("Draw on Screen", { PresenterOverlay.shared.toggleDrawing() }),
                ("Spotlight", { PresenterOverlay.shared.togglePointer(.spotlight) }),
                ("Highlight Pointer", { PresenterOverlay.shared.togglePointer(.highlight) }),
                ("Magnifier", { PresenterOverlay.shared.togglePointer(.magnifier) }),
                (keys.isActive ? "Hide My Keys" : "Show My Keys", { PresenterOverlay.shared.toggleKeys() }),
            ])
            AOMSettingRow("Drawings fade after", detail: "While drawing: 1–5 color, Z undo, Esc ends",
                          help: "Also [ and ] width, Delete clear, W whiteboard, Shift for a straight line. Give each tool a shortcut in Automation.") {
                AOMPopUp("Drawings fade after", selection: $fade) {
                    Text("Never").tag(0.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                }
                .labelsHidden()
                .fixedSize()
            }
            AOMSettingRow("Spotlight and lens size") {
                AOMRowSlider("Spotlight and lens size", value: $radius, in: 60...400, step: 10) { "\(Int($0)) pt" }
            }
            AOMToggleRow("Darken the other displays too", detail: "While the spotlight is on", isOn: $dimOthers)
            AOMToggleRow("Show the keys I press while I present", detail: "Never in a password field, and nothing is stored",
                         help: "While you draw or a pointer effect is on.", isOn: $keysToo)
            AOMToggleRow("Only shortcuts, not what I type", indent: true, isOn: $shortcutsOnly)
        }
    }
}

struct ScratchpadSettingsView: View {
    @AppStorage(ScratchpadController.edgeKey) private var edge = false
    @AppStorage(ScratchpadController.keepOpenKey) private var keepOpen = false
    @ObservedObject private var store = ScratchpadStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMSettingRow("Scratchpad", detail: store.notes.count == 1 ? "1 note" : "\(store.notes.count) notes",
                          help: "A line ending in = shows its answer. Drag a note to Finder to save it as a Markdown file.", showsDivider: false) {
                Button("Show Scratchpad") { ScratchpadController.shared.show() }
            }
            AOMToggleRow("Open when the pointer rests at the right edge", isOn: $edge)
            AOMToggleRow("Keep open when another app is used", isOn: $keepOpen)
        }
        .onChange(of: edge) { _, _ in ScratchpadController.shared.refreshEdgeTrigger() }
    }
}

struct ConnectionAlertsSettingsView: View {
    @ObservedObject private var map = ConnectionMap.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMToggleRow("Alert when an app connects somewhere new", detail: "Checked every 30 seconds; AOM shows the app and offers Quit",
                         help: "Checked with nettop. AOM can’t block a connection.",
                         isOn: Binding(get: { map.watches }, set: { map.setWatching($0) }))
            SettingButtons(buttons: [
                ("Network Connections…", { AOMFileToolsLauncher.connections() }),
                ("Bluetooth Batteries…", { AOMFileToolsLauncher.bluetoothBatteries() }),
                ("2FA Codes…", { AOMFileToolsLauncher.twoFactorCodes() }),
                ("Linked Items…", { AOMFileToolsLauncher.linkedItems() }),
            ])
        }
    }
}
