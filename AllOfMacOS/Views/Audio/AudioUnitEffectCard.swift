import AOMCore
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

    /// 9.3.1: a HomePod's own stream takes one app through its chain, with no
    /// output to put an effect on, and this said "every output".
    static var help: String {
        "Runs on every output after the apps are mixed, before Magic Boost and the limiter. Edit… opens the effect's own controls; every output gets the change when that window closes."
            + (AirPlayDirectStream.isEnabled() ? " A HomePod plays without it: there, each app has its own effects." : "")
    }

    var style: Style
    @State private var effects: [AudioUnitEffectHost.Choice] = []
    @State private var searched = false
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
                    if !selection.isEmpty {
                        AudioEffectReachLine(effect: .audioUnit, isOn: true)
                            .padding(.leading, AOMSpace.rowSymbolInset)
                            .padding(.trailing, AOMSpace.rowInset)
                            .padding(.bottom, AOMSpace.x3)
                    }
                }
            case .panel:
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    HStack(spacing: AOMSpace.x1) {
                        Text("Audio Unit effect")
                            .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                            .accessibilityAddTraits(.isHeader)
                        AOMInfoButton(Self.help, topic: "Audio Unit effects")
                    }
                    controls
                    if let message {
                        Text(message)
                            .aomText(AOMFont.caption, AOMColor.textGuide)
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
            searched = true
        }
        // The page and the mixer panel can both show this card; a choice in
        // one reaches the other. 9.3.1: told by the renderer; every setting
        // saved anywhere in AOM had it look.
        .onReceive(NotificationCenter.default.publisher(for: SharedOutputRenderer.masterEffectDidChange)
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
            AOMPopUp("Effect", selection: Binding(get: { selection }, set: chooseEffect), fills: true) {
                Text("None").tag("")
                ForEach(effects, id: \.key) { effect in Text(effect.name).tag(effect.key) }
                // 9.3.1: a plug-in taken off this Mac left the menu blank.
                if !selection.isEmpty, !effects.contains(where: { $0.key == selection }) {
                    Text(searched ? "Not installed any more" : "Looking for the effect…").tag(selection)
                }
            }
            .frame(maxWidth: AOMSize.tileMin)
            .accessibilityLabel("Audio Unit effect for every output")
            Button("Edit…") {
                let opened = AudioUnitEffectEditor.shared.show()
                message = opened ? nil : "The effect's controls could not be opened. Choose it again, or another one."
            }
            .disabled(selection.isEmpty)
            .help(selection.isEmpty ? "Choose an effect first" : "Open the effect's controls; changes apply when the window closes")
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

    /// False when the effect can't be loaded any more (9.3.1: it only beeped).
    func show() -> Bool {
        // Closed first: that saves its settings and gives the outputs new
        // instances, one of which this may show.
        window?.close()
        guard let host = SharedOutputRenderer.shared.masterEffectForEditing() else { return false }
        let view = AUGenericView(audioUnit: host.audioUnit)
        view.showsExpertParameters = true
        let size = NSSize(width: max(360, view.frame.width), height: max(120, view.frame.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = host.name
        window.contentView = view
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        AOMOverlayActivation.present(window)
        self.window = window
        editing = host
        // 9.3.1: quitting closes no window, and the settings went with it.
        NotificationCenter.default.addObserver(self, selector: #selector(quitting), name: NSApplication.willTerminateNotification, object: nil)
        return true
    }

    @objc private func quitting() {
        if let editing { SharedOutputRenderer.shared.saveMasterEffectState(from: editing) }
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSApplication.willTerminateNotification, object: nil)
        let host = editing
        if let host { SharedOutputRenderer.shared.saveMasterEffectState(from: host) }
        window?.contentView = nil
        editing = nil
        window = nil
        // 9.3.1: the controls look at the instance until they are gone, and
        // this may be the last to hold it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { withExtendedLifetime(host) {} }
    }
}
