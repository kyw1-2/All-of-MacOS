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
    @State private var permission: String?

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Picker("Global shortcut", selection: $shortcut) {
                ForEach(DictationSettings.Shortcut.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if !dictation.shortcutStatus.isEmpty { Text(dictation.shortcutStatus).font(AOMFont.caption) }
            Picker("Language", selection: $language) {
                Text("Follow the keyboard input source").tag("auto")
                Text("한국어").tag("ko-KR")
                Text("English (US)").tag("en-US")
            }
            AOMTokenField(tokens: $vocabulary, placeholder: "Add a name or term", suggestions: [])
                .accessibilityLabel("Dictation vocabulary")
            Toggle("Clean up text with Apple Intelligence", isOn: $cleanup)
            if cleanup {
                ForEach(styles.keys.sorted(), id: \.self) { id in
                    HStack {
                        Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id)
                            .lineLimit(1)
                        Picker("Style", selection: Binding(get: { styles[id] ?? "natural" }, set: { styles[id] = $0 })) {
                            ForEach(DictationSettings.Style.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        Button("Remove") { styles[id] = nil }
                    }
                }
                Button("Set Style for App…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
                    if styles[id] == nil { styles[id] = "natural" }
                }
            }
            Toggle("Keep transcripts on this Mac for seven days", isOn: $history)
            HStack {
                Button("Allow Microphone Access…") {
                    Task { permission = await dictation.authorize() ? "Microphone access granted." : "Permission was denied." }
                }
                if let permission { Text(permission).font(AOMFont.caption) }
                if FileManager.default.fileExists(atPath: DictationHistory.directory.path) {
                    Button("Show History") { NSWorkspace.shared.open(DictationHistory.directory) }
                }
            }
        }
        .padding()
        .onChange(of: shortcut) { _, _ in dictation.refreshShortcut() }
        .onChange(of: styles) { _, styles in UserDefaults.standard.set(styles, forKey: DictationSettings.appStylesKey) }
        .onChange(of: vocabulary) { _, words in UserDefaults.standard.set(Array(words.prefix(100)), forKey: DictationSettings.vocabularyKey) }
    }
}
