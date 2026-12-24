import AOMCore
import SwiftUI

/// Settings › Input › "Switch at once": the switch, its key, and what stands in its way.
struct QuickInputSwitchRow: View {
    static let title = "Switch at once"
    static let detail = "Letters typed during the switch wait for it, so none lands in the old language"

    @ObservedObject private var switcher = QuickInputSwitcher.shared
    @State private var isOn = QuickInputSwitchSettings.isOn
    @State private var key = QuickInputSwitchSettings.source
    @State private var holds = QuickInputSwitchSettings.holdsForCapsLock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubRowShell(icon: "bolt.fill", tint: .indigo, title: Self.title, subtitle: Self.detail,
                        onLabelTap: { isOn.toggle() }) {
                Toggle("", isOn: $isOn).labelsHidden().toggleStyle(AOMRowSwitchStyle()).accessibilityLabel(Self.title)
            }
            if isOn {
                HubRowShell(icon: "keyboard", tint: .indigo, title: "Key", subtitle: "", indent: true) {
                    AOMPopUp("", selection: $key, fills: true) {
                        ForEach(QuickInputSwitchSettings.keys) { Text($0.title).tag($0.usage) }
                    }
                    .labelsHidden().frame(width: AOMFeatureSize.keyPicker)
                    .accessibilityLabel("Key that switches the input source")
                }
                if key == 0x39 {
                    HubRowShell(icon: "capslock", tint: .indigo, title: "Hold for Caps Lock",
                                subtitle: "Half a second turns capitals on; a press turns them off", indent: true,
                                onLabelTap: { holds.toggle() }) {
                        Toggle("", isOn: $holds).labelsHidden().toggleStyle(AOMRowSwitchStyle())
                            .accessibilityLabel("Hold for Caps Lock")
                    }
                }
                if let trouble = switcher.trouble { notice(trouble).padding(AOMSpace.x2) }
            }
        }
        .onChange(of: isOn) { _, value in QuickInputSwitchSettings.isOn = value; switcher.apply() }
        .onChange(of: key) { _, value in QuickInputSwitchSettings.source = value; switcher.apply() }
        .onChange(of: holds) { _, value in QuickInputSwitchSettings.holdsForCapsLock = value; switcher.apply() }
    }

    @ViewBuilder private func notice(_ trouble: QuickInputSwitchPolicy.Trouble) -> some View {
        switch trouble {
        case .oneSource:
            AOMNotice(.info, "Only one input source is on", detail: "Add another in System Settings › Keyboard › Input Sources.") {
                Button("Open Settings…") { open("com.apple.Keyboard-Settings.extension") }
            }
        case .hyperKey:
            AOMNotice(.warning, "\(HIDKey.title(key)) is the Hyper key", detail: "One key can't do both.") {
                Button("Turn Off Hyper Key") {
                    InputRemapSettings.hyperEnabled = false
                    InputRemapService.shared.apply()
                    switcher.apply()
                }
            }
        case .accessibility:
            AOMNotice(.warning, "Switching at once needs Accessibility",
                      detail: "Allow All of MacOS in System Settings › Privacy & Security › Accessibility.") {
                Button("Open Settings…") { open("com.apple.preference.security?Privacy_Accessibility") }
            }
        }
    }

    private func open(_ pane: String) {
        guard !PresetManager.isUIPreview, let url = URL(string: "x-apple.systempreferences:\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}
