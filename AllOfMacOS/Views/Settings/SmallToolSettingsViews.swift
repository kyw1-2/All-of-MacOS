import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.28: Settings › General rows of the roadmap-16 features.
struct WindowDimSettingsView: View {
    /// 9.3.1: a shortcut turns it on and off too; the switch kept what it had
    /// when the page was made.
    @AppStorage(WindowDimmer.enabledKey) private var enabled = false
    @AppStorage(WindowDimmer.intensityKey) private var intensity = WindowDimmer.defaultIntensity
    @State private var excluded = WindowDimmer.shared.excluded

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Dim everything behind the front window", isOn: Binding(get: { enabled }, set: { WindowDimmer.shared.setEnabled($0) }))
            HStack {
                Text("Strength")
                Slider(value: $intensity, in: WindowDimmer.intensityRange, step: 0.05)
                    .frame(maxWidth: 220)
                    .accessibilityValue("\(Int(intensity * 100)) percent")
                Text("\(Int(intensity * 100)) %").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            ForEach(excluded, id: \.self) { bundleID in
                HStack {
                    Text(AOMAppDisplayName.name(bundleID)).help(bundleID)
                    Spacer()
                    Button("Remove") { excluded.removeAll { $0 == bundleID }; WindowDimmer.shared.excluded = excluded }
                }
            }
            Button("Never Dim For App…") {
                let panel = AOMFilePicker.open(types: [.application], directory: URL(fileURLWithPath: "/Applications"))
                guard AOMOverlayActivation.runModal(panel) == .OK, let id = panel.url.flatMap({ Bundle(url: $0)?.bundleIdentifier }), !excluded.contains(id) else { return }
                excluded.append(id)
                WindowDimmer.shared.excluded = excluded
            }
            Text("Never dims full-screen apps; clicks pass through the dim")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding()
        .onChange(of: intensity) { _, _ in WindowDimmer.shared.intensityChanged() }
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
        VStack(alignment: .leading, spacing: 8) {
            AOMPopUp("Drawings fade after", selection: $fade, fills: true) {
                Text("Never").tag(0.0)
                Text("2 seconds").tag(2.0)
                Text("5 seconds").tag(5.0)
                Text("10 seconds").tag(10.0)
            }
            .frame(maxWidth: 320)
            HStack {
                Text("Spotlight and lens size")
                Slider(value: $radius, in: 60...400, step: 10).frame(maxWidth: 220)
                    .accessibilityValue("\(Int(radius)) points")
            }
            Toggle("Spotlight darkens the other displays too", isOn: $dimOthers)
            Toggle("Show the keys I press while I present", isOn: $keysToo)
                .help("While you draw or a pointer effect is on. Never in a password field, and nothing is stored.")
            Toggle("Only shortcuts, not what I type", isOn: $shortcutsOnly)
            HStack {
                Button("Draw on Screen") { PresenterOverlay.shared.toggleDrawing() }
                Button("Spotlight") { PresenterOverlay.shared.togglePointer(.spotlight) }
                Button("Highlight Pointer") { PresenterOverlay.shared.togglePointer(.highlight) }
                Button("Magnifier") { PresenterOverlay.shared.togglePointer(.magnifier) }
                Button(keys.isActive ? "Hide My Keys" : "Show My Keys") { PresenterOverlay.shared.toggleKeys() }
            }
            AOMFootnote("Keys while drawing: 1–5 color, Z undo, Esc ends", detail: "While drawing: 1–5 color, [ and ] width, Z undo, Delete clear, W whiteboard, Shift for a straight line, Esc ends. Give each a shortcut in Automation.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding()
    }
}

struct ScratchpadSettingsView: View {
    @AppStorage(ScratchpadController.edgeKey) private var edge = false
    @AppStorage(ScratchpadController.keepOpenKey) private var keepOpen = false
    @ObservedObject private var store = ScratchpadStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Open when the pointer rests at the right edge", isOn: $edge)
            Toggle("Keep open when another app is used", isOn: $keepOpen)
            HStack {
                Button("Show Scratchpad") { ScratchpadController.shared.show() }
                Text(store.notes.count == 1 ? "1 note" : "\(store.notes.count) notes").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            AOMFootnote("A line ending in = shows its answer", detail: "A line ending in = shows its answer. Drag a note to Finder to save it as a Markdown file.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding()
        .onChange(of: edge) { _, _ in ScratchpadController.shared.refreshEdgeTrigger() }
    }
}

struct ConnectionAlertsSettingsView: View {
    @ObservedObject private var map = ConnectionMap.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Alert when an app connects somewhere new", isOn: Binding(get: { map.watches }, set: { map.setWatching($0) }))
            HStack {
                Button("Network Connections…") { AOMFileToolsLauncher.connections() }
                Button("Bluetooth Batteries…") { AOMFileToolsLauncher.bluetoothBatteries() }
                Button("2FA Codes…") { AOMFileToolsLauncher.twoFactorCodes() }
                Button("Linked Items…") { AOMFileToolsLauncher.linkedItems() }
            }
            AOMFootnote("Checked every 30 s; AOM shows the app and offers Quit", detail: "Checked every 30 seconds with nettop. AOM can't block a connection; it shows the app and offers Quit.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding()
    }
}
