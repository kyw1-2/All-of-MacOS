import AOMCore
import AppKit
import SwiftUI

struct DictationSettingsView: View {
    @ObservedObject private var dictation = DictationController.shared
    @AppStorage(DictationSettings.shortcutKey) private var shortcut = DictationSettings.Shortcut.hold
    @AppStorage(DictationSettings.languageKey) private var language = "auto"
    @AppStorage(DictationSettings.cleanupKey) private var cleanup = false
    @AppStorage(DictationSettings.historyKey) private var history = false
    @State private var vocabulary = DictationSettings.vocabulary
    @State private var styles = DictationSettings.appStyles
    @State private var allowed: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 9.15: rows as every other setting. It was a stack of bare controls,
            // where "Global shortcut" didn't say of what.
            AOMSettingRow("Dictation shortcut", detail: dictation.shortcutStatus.isEmpty ? "Speak into the field you are typing in" : dictation.shortcutStatus,
                          showsDivider: false) {
                AOMPopUp("Dictation shortcut", selection: $shortcut, DictationSettings.Shortcut.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            AOMSettingRow("Language") {
                AOMPopUp("Language", selection: $language) {
                    Text("Follow the keyboard input source").tag("auto")
                    Text("한국어").tag("ko-KR")
                    Text("English (US)").tag("en-US")
                }
            }
            under {
                Text("Names and terms").aomText(AOMFont.body, AOMColor.text)
                AOMTokenField(tokens: $vocabulary, placeholder: "Add a name or term", suggestions: [])
                    .accessibilityLabel("Dictation vocabulary")
            }
            AOMSettingRow("Clean up text with Apple Intelligence", onLabelTap: { cleanup.toggle() }) {
                Toggle("Clean up text with Apple Intelligence", isOn: $cleanup)
            }
            if cleanup {
                ForEach(styles.keys.sorted(), id: \.self) { id in
                    AOMSettingRow(AOMAppDisplayName.name(id), indent: true) {
                        HStack(spacing: AOMSpace.x2) {
                            AOMPopUp("Style", selection: Binding(get: { styles[id] ?? "natural" }, set: { styles[id] = $0 })) {
                                ForEach(DictationSettings.Style.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                            AOMIconButton("minus.circle", label: "Remove \(AOMAppDisplayName.name(id))") { styles[id] = nil }
                        }
                    }
                }
                AOMSettingRow("Style by app", detail: styles.isEmpty ? "Every app gets the natural style" : nil, indent: true) {
                    Button("Add App…") {
                        let panel = AOMFilePicker.open(types: [.applicationBundle], directory: URL(fileURLWithPath: "/Applications"))
                        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
                        if styles[id] == nil { styles[id] = "natural" }
                    }
                }
            }
            AOMSettingRow("Keep transcripts", detail: "On this Mac, for seven days", onLabelTap: { history.toggle() }) {
                HStack(spacing: AOMSpace.x2) {
                    if FileManager.default.fileExists(atPath: DictationHistory.directory.path) {
                        Button("Show History") { NSWorkspace.shared.open(DictationHistory.directory) }
                    }
                    Toggle("Keep transcripts on this Mac for seven days", isOn: $history)
                }
            }
            AOMSettingRow("Microphone", detail: allowed.map { $0 ? "Access is allowed" : "macOS has access turned off for AOM" }) {
                // 9.3.1: macOS asks once. After a no this button did nothing
                // more, and only Privacy & Security can change it.
                if allowed == false {
                    Button("Open Privacy & Security…") { AOMSystemSettings.open(.privacy) }
                } else {
                    Button("Allow Microphone Access…") { Task { allowed = await dictation.authorize() } }
                        .disabled(allowed == true)
                }
            }
        }
        .onChange(of: shortcut) { _, _ in dictation.refreshShortcut() }
        .onChange(of: styles) { _, styles in UserDefaults.standard.set(styles, forKey: DictationSettings.appStylesKey) }
        .onChange(of: vocabulary) { _, words in UserDefaults.standard.set(Array(words.prefix(100)), forKey: DictationSettings.vocabularyKey) }
    }

    private func under(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1, content: content)
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            .overlay(alignment: .top) { AOMRowDivider() }
    }
}
