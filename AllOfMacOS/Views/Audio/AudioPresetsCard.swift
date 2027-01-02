import AOMCore
import AppKit
import CoreAudio
import SwiftUI
import UniformTypeIdentifiers

/// 3.3.3 (parity S06): named Magic Boost presets for the output (`bundleID`
/// nil) or one app. The mixer panel shows the output's presets under its
/// Magic Boost switch (`MasterBoostControls`, `.segmented`); the Audio page
/// puts a `.menu` next to every Magic Boost button, the output row's and each
/// app row's.
struct AudioBoostPresetPicker: View {
    enum Style {
        /// Four segments and an ⓘ with the chosen preset's summary, under a switch.
        case segmented
        /// A borderless pop-up `menuWidth` wide, next to a Magic Boost button in a row.
        case menu
    }

    /// The `.menu` style's width, so rows with and without it keep their columns.
    static let menuWidth: CGFloat = AOMSpace.x12 + AOMSpace.x6

    let bundleID: String?
    var style: Style
    /// The stored preset id (absent: Music). Read through AppStorage so every
    /// picker for the same output or app stays in step: the output's appears
    /// in the mixer panel and on the Audio page at the same time.
    @AppStorage private var storedID: String?

    init(bundleID: String? = nil, style: Style = .segmented) {
        self.bundleID = bundleID
        self.style = style
        _storedID = AppStorage(bundleID.map(AudioBoostPreset.appKey) ?? AudioBoostPreset.masterKey)
    }

    private var preset: AudioBoostPreset { AudioBoostPreset.preset(id: storedID) }
    private var accessibilityName: String {
        bundleID == nil ? "Magic Boost preset for the output" : "Magic Boost preset for this app"
    }

    /// Writes go through the engine (stores the id and retunes in place).
    private var selection: Binding<String> {
        Binding(get: { preset.id }, set: { id in
            guard id != preset.id else { return }
            if #available(macOS 14.2, *) {
                AppAudioEngine.shared.setBoostPreset(id, bundleID: bundleID)
            } else {
                AudioBoostPreset.store(id, bundleID: bundleID)
            }
        })
    }

    var body: some View {
        Group {
            switch style {
            case .segmented:
                HStack(spacing: AOMSpace.x2) {
                    AOMSegmented("Boost preset", selection: selection) { choices }
                        .fixedSize()
                        .accessibilityLabel(accessibilityName)
                    AOMInfoButton("\(preset.name): \(preset.summary)", topic: "Magic Boost presets")
                }
            case .menu:
                Menu {
                    Picker("Boost preset", selection: selection) { choices }.labelsHidden().pickerStyle(.inline)
                } label: {
                    Text(preset.name)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                // Quiet like the row's other glyphs; the switch beside it shows on/off.
                .tint(AOMColor.textGuide)
                .fixedSize()
                .frame(width: Self.menuWidth, alignment: .leading)
                .accessibilityLabel(accessibilityName)
                .accessibilityValue(preset.name)
            }
        }
        .controlSize(.small)
        .help("Magic Boost preset: \(preset.name). \(preset.summary)")
    }

    private var choices: some View {
        ForEach(AudioBoostPreset.all) { preset in Text(preset.name).tag(preset.id) }
    }
}

/// An EQ curve per output device, switched with the
/// output, and the import of AutoEQ "ParametricEQ.txt" files the user
/// chooses (AOM ships no measurement data). A page section after the
/// System Devices card on the Audio page (`.section`), compact rows after
/// `EQSection` in the mixer panel (`.panel`).
struct HeadphoneEQCard: View {
    enum Style {
        /// Title above an opaque card of setting rows (Audio page).
        case section
        /// Small heading and compact controls (mixer panel).
        case panel
    }

    static let help = "Give each output its own EQ curve. It switches in when that output plays and out when another does. Import an AutoEQ ParametricEQ.txt to fit a measured curve to the 10 bands."

    var style: Style
    // Main page receives its already-observed app routing snapshot. The
    // floating panel keeps its presentation and no extra subscription.
    var mainPlayback: [AppAudioState]?
    var mainMixing: Bool?
    @State private var devices: [AudioOutputDevice] = []
    @State private var deviceUID = ""
    @State private var names: [String] = []
    @State private var assigned = ""
    /// 7.40.1: the output playing now, to say whether the curve is in use.
    @State private var playingUID = ""
    @State private var message: String?
    @Environment(\.aomPageActivity) private var pageActivity
    @Environment(\.undoManager) private var undoManager
    @EnvironmentObject private var toast: AOMToastModel

    init(style: Style = .section, mainPlayback: [AppAudioState]? = nil, mainMixing: Bool? = nil) {
        self.style = style
        self.mainPlayback = mainPlayback
        self.mainMixing = mainMixing
    }

    var body: some View {
        Group {
            switch style {
            case .section: section
            case .panel: panel
            }
        }
        // Read again when the Audio page is selected, unless read in the
        // last few seconds.
        .aomPageLifecycle(minimumInterval: 5, onActivate: reload)
        // The page and the mixer panel can both show this card; a change in
        // one (or an import) reaches the other. 9.2: told by the curves and
        // by the output; every setting saved anywhere had them read again.
        .onReceive(NotificationCenter.default.publisher(for: AudioDeviceEQ.didChange)
            .receive(on: DispatchQueue.main)) { _ in if pageActivity.isActive { syncFromStore() } }
        .aomVisibleTask {
            guard !PresetManager.isUIPreview else { return }
            for await _ in AudioLevelListener.changes(of: .output) { syncFromStore() }
        }
        .onChange(of: deviceUID) { _, _ in assigned = AudioDeviceEQ.assignment(uid: deviceUID) ?? "" }
        .onChange(of: assigned) { _, name in apply(name.isEmpty ? nil : name) }
    }

    private var canDelete: Bool { !assigned.isEmpty && AudioDeviceEQ.userPresets()[assigned] != nil }

    private var section: some View {
        // One setting per row, as in System Settings (3.3.5 had squeezed
        // the output, curve and import into one row of small controls).
        AOMSection("Headphone EQ", help: Self.help, footer: message) {
            AOMSettingRow("Output", symbol: "headphones") { outputPicker.frame(maxWidth: AOMSize.tileMin) }
            AOMSettingRow("Curve", symbol: "slider.vertical.3") { curvePicker.frame(maxWidth: AOMSize.tileMin) }
            AOMSettingRow("Now", symbol: "speaker.wave.2") {
                Text(appliedStatus).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            }
            AOMSettingRow("AutoEQ file", symbol: "doc.text",
                          help: "AutoEQ publishes ParametricEQ.txt files for many headphones. AOM fits the file to its 10-band EQ and uses it for the output above.") {
                HStack(spacing: AOMSpace.x2) {
                    importButton
                    if canDelete { deleteButton }
                }
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x1) {
                Text("Headphone EQ")
                    .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                    .accessibilityAddTraits(.isHeader)
                AOMInfoButton(Self.help, topic: "Headphone EQ")
            }
            HStack(spacing: AOMSpace.x2) {
                outputPicker.frame(maxWidth: AOMSize.tileMin)
                curvePicker.frame(maxWidth: AOMSize.tileMin)
            }
            Text(appliedStatus).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            HStack(spacing: AOMSpace.x2) {
                importButton
                if canDelete { deleteButton }
            }
            if let message {
                Text(message)
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .controlSize(.small)
    }

    private var outputPicker: some View {
        AOMPopUp("Output", selection: $deviceUID, devices) { device in Text(device.name).tag(device.uid) }
        .accessibilityLabel("Output device")
    }

    private var curvePicker: some View {
        AOMPopUp("Curve", selection: $assigned) {
            Text("None").tag("")
            ForEach(names, id: \.self) { name in Text(name).tag(name) }
        }
        .accessibilityLabel("EQ curve for this output")
    }

    private var importButton: some View {
        Button("Import AutoEQ File…") { importFile() }
            .help("Fit an AutoEQ ParametricEQ.txt to this output's 10-band EQ")
    }

    private var deleteButton: some View {
        Button("Delete Curve", role: .destructive) { delete(assigned) }
            .aomDestructive()
    }

    /// 9.16: with Undo, as every other delete; an imported curve was gone.
    private func delete(_ name: String) {
        var removed: AudioDeviceEQ.RemovedPreset?
        func show() {
            if #available(macOS 14.2, *) { AppAudioEngine.shared.updateEffects() }
            reload()
        }
        AOMDelete.now("Delete Curve", said: "Deleted “\(name)”", undoManager: undoManager, toast: toast, perform: {
            removed = AudioDeviceEQ.deletePreset(name: name)
            show()
        }, revert: {
            guard let removed else { return }
            guard AudioDeviceEQ.restorePreset(removed) else {
                toast.show("Another curve has its name now.", tone: .warning); return
            }
            show()
        })
    }

    /// 7.40.1: whether the chosen curve is what you hear now. The picker
    /// shows any output's curve, and only the playing output's is in use.
    private var appliedStatus: String {
        let name = devices.first(where: { $0.uid == deviceUID })?.name ?? "this output"
        if let mainPlayback, let mainMixing {
            return Self.confirmedStatus(curve: assigned, output: name, uid: deviceUID, mixing: mainMixing, apps: mainPlayback)
        }
        return Self.appliedStatus(curve: assigned, output: name, playing: !deviceUID.isEmpty && deviceUID == playingUID,
                                  mixing: AppAudioMixerService.shared.soundEnabled)
    }

    /// Selecting the default device is not proof that its EQ has reached any
    /// sound. The main page describes only playing, unmuted, confirmed routes.
    nonisolated static func confirmedStatus(curve: String, output: String, uid: String,
                                            mixing: Bool, apps: [AppAudioState]) -> String {
        guard !curve.isEmpty else { return "No curve assigned to \(output)" }
        guard mixing else { return "“\(curve)” is saved for \(output). App mixing is off." }
        guard !uid.isEmpty else { return "“\(curve)” is saved; the output isn’t known." }
        let playing = apps.filter { $0.isPlaying && !$0.muted && $0.error == nil }
        let confirmed = playing.filter { $0.processing == .applied(uid) }.count
        if confirmed == 1 { return "“\(curve)” is in the confirmed mix for one playing app on \(output)." }
        if confirmed > 1 { return "“\(curve)” is in the confirmed mixes for \(confirmed) playing apps on \(output)." }
        if playing.contains(where: { $0.processing == .overloaded(uid) }) {
            return "“\(curve)” is saved for \(output); that output may crackle. Check the output."
        }
        return "“\(curve)” is saved for \(output); waiting for a confirmed app mix on that device."
    }

    nonisolated static func appliedStatus(curve: String, output: String, playing: Bool, mixing: Bool = true) -> String {
        // 9.16: with mixing off it said that the curve was in use.
        if !curve.isEmpty, !mixing { return "“\(curve)” is kept for \(output). It is heard once app mixing is on" }
        switch (curve.isEmpty, playing) {
        case (true, true): return "No curve in use — \(output) is the output now"
        case (true, false): return "No curve for \(output)"
        case (false, true): return "“\(curve)” is in use — \(output) is the output now"
        case (false, false): return "“\(curve)” switches in when \(output) is the output"
        }
    }

    private func reload() {
        devices = AudioOutputService.devices()
        let current = AudioOutputService.currentDeviceID().map { AudioOutputService.string($0, kAudioDevicePropertyDeviceUID) }
        playingUID = current ?? ""
        if deviceUID.isEmpty || !devices.contains(where: { $0.uid == deviceUID }) {
            deviceUID = devices.first(where: { $0.uid == current })?.uid ?? devices.first?.uid ?? ""
        }
        names = AudioDeviceEQ.presetNames()
        assigned = AudioDeviceEQ.assignment(uid: deviceUID) ?? ""
    }

    /// The curve names, this output's curve as stored and the outputs as they
    /// are now (cheap reads: the list is the one the page's master line reads
    /// at the same moment).
    private func syncFromStore() {
        let playing = AudioOutputService.currentDeviceID().map { AudioOutputService.string($0, kAudioDevicePropertyDeviceUID) } ?? ""
        if playing != playingUID { playingUID = playing }
        // 9.3.1: headphones plugged in while the card shows were not in its
        // list, and ones unplugged stayed chosen.
        let connected = AudioOutputService.devices()
        if connected != devices { devices = connected }
        var uid = deviceUID
        if !connected.isEmpty, !connected.contains(where: { $0.uid == uid }) {
            uid = connected.first { $0.uid == playing }?.uid ?? connected[0].uid
            deviceUID = uid
        }
        let storedNames = AudioDeviceEQ.presetNames()
        if storedNames != names { names = storedNames }
        // Of the output chosen now: a curve is written to the output it shows with.
        let stored = AudioDeviceEQ.assignment(uid: uid) ?? ""
        if stored != assigned { assigned = stored }
    }

    private func apply(_ name: String?) {
        guard !deviceUID.isEmpty, AudioDeviceEQ.assignment(uid: deviceUID) != name else { return }
        if #available(macOS 14.2, *) { AppAudioEngine.shared.setDeviceEQ(name, uid: deviceUID) }
        else { AudioDeviceEQ.assign(name, uid: deviceUID) }
    }

    private func importFile() {
        let panel = AOMFilePicker.open(multiple: false, types: [.plainText], message: "Choose an AutoEQ ParametricEQ.txt file")
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        do {
            let result = try AutoEQImport.importFile(at: url)
            names = AudioDeviceEQ.presetNames()
            assigned = result.name
            apply(result.name)
            message = String(format: "Imported “%@”: within %.1f dB of the file's curve on average (worst %.1f dB)%@.",
                             result.name, result.fit.rmsError, result.fit.maximumError,
                             result.fit.skipped.isEmpty ? "" : "; \(result.fit.skipped.count) unsupported filters skipped")
        } catch {
            message = error.localizedDescription
        }
    }
}
