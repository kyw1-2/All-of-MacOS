import AppKit
import CoreAudioKit
import SwiftUI

/// An Audio Unit effect on every output's master chain
/// (after the apps are mixed, before Magic Boost and the limiter). A page
/// section after Headphone EQ on the Audio page (`.section`), compact rows
/// after `HeadphoneEQCard` in the mixer panel (`.panel`).
struct AudioUnitEffectCard: View {
    enum Style {
        /// Title above an opaque card with one setting row (Audio page).
        case section
        /// Small heading and compact controls (mixer panel).
        case panel
    }

    static let help = "Runs on every output after the apps are mixed, before Magic Boost and the limiter. Edit… opens the effect's own controls; every output gets the change when that window closes."

    var style: Style
    @State private var effects: [AudioUnitEffectHost.Choice] = []
    @State private var selection = ""
    @State private var message: String?
    @Environment(\.aomPageActivity) private var pageActivity

    init(style: Style = .section) {
        self.style = style
    }

    var body: some View {
        Group {
            switch style {
            case .section:
                AOMSection("Audio Unit Effect", help: Self.help, footer: message) {
                    AOMSettingRow("Effect", symbol: "waveform.path.ecg") { controls }
                }
            case .panel:
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    HStack(spacing: AOMSpace.x1) {
                        Text("Audio Unit effect")
                            .font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textSecondary)
                            .accessibilityAddTraits(.isHeader)
                        AOMInfoButton(Self.help, topic: "Audio Unit effects")
                    }
                    controls
                    if let message {
                        Text(message)
                            .font(AOMFont.caption)
                            .foregroundStyle(AOMColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .controlSize(.small)
            }
        }
        .aomPageLifecycle(onActivate: {
            let current = SharedOutputRenderer.shared.masterEffect?.key ?? ""
            if current != selection { selection = current }
        })
        // Enumerating Audio Units loads their bundles; doing it on the main
        // thread stalled the Audio page as it opened.
        .task {
            let found = await Task.detached(priority: .userInitiated) { AudioUnitEffectHost.installedEffects() }.value
            if found != effects { effects = found }
        }
        // The page and the mixer panel can both show this card; a choice in
        // one reaches the other (the renderer's choice is stored in defaults).
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in
            guard pageActivity.isActive else { return }
            let current = SharedOutputRenderer.shared.masterEffect?.key ?? ""
            if current != selection { selection = current }
        }
    }

    /// Synchronizing the picker from the renderer is read-only. Only an
    /// explicit picker action can change the effect, including choosing None.
    private func chooseEffect(_ key: String) {
        let choice = effects.first { $0.key == key }
        guard key.isEmpty || choice != nil else { return }
        let renderer = SharedOutputRenderer.shared
        guard choice?.key != renderer.masterEffect?.key else { return }
        if renderer.setMasterEffect(choice) {
            selection = choice?.key ?? ""
            message = nil
            if #available(macOS 14.2, *) { AppAudioEngine.shared.requestSync() }
        } else {
            message = "\(choice?.name ?? "The effect") could not be loaded."
            selection = renderer.masterEffect?.key ?? ""
        }
    }

    /// The effect picker (capped at a tile's width; effect names can be long) and Edit….
    private var controls: some View {
        HStack(spacing: AOMSpace.x2) {
            Picker("Effect", selection: Binding(get: { selection }, set: chooseEffect)) {
                Text("None").tag("")
                ForEach(effects, id: \.key) { effect in Text(effect.name).tag(effect.key) }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: AOMSize.tileMin)
            .accessibilityLabel("Audio Unit effect for every output")
            Button("Edit…") { AudioUnitEffectEditor.shared.show() }
                .disabled(selection.isEmpty)
                .help("Open the effect's controls; changes apply when the window closes")
        }
    }
}

/// The effect's generic editor (CoreAudioKit). It edits the default
/// output's instance; closing the window saves the state and gives the
/// other outputs instances with it.
@MainActor
final class AudioUnitEffectEditor: NSObject, NSWindowDelegate {
    static let shared = AudioUnitEffectEditor()
    private var window: NSWindow?
    private var editing: AudioUnitEffectHost?

    func show() {
        guard let host = SharedOutputRenderer.shared.masterEffectForEditing() else { NSSound.beep(); return }
        window?.close()
        let view = AUGenericView(audioUnit: host.audioUnit)
        view.showsExpertParameters = true
        let size = NSSize(width: max(360, view.frame.width), height: max(120, view.frame.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = host.choice.name
        window.contentView = view
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        editing = host
    }

    func windowWillClose(_ notification: Notification) {
        if let editing { SharedOutputRenderer.shared.saveMasterEffectState(from: editing) }
        editing = nil
        window = nil
    }
}
