import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

/// The symbol an output wears, read from its name (AirPods, HomePod,
/// headphones, a display); a plain speaker otherwise.
enum AudioOutputSymbol {
    static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("homepod") { return "homepod" }
        if lower.contains("headphone") || lower.contains("headset") { return "headphones" }
        if lower.contains("macbook") { return "laptopcomputer" }
        if lower.contains("display") || lower.contains("monitor") || lower.contains("studio") { return "display" }
        return "hifispeaker"
    }
}

/// The first row under Devices: Magic Boost for everything the output plays
/// and its preset (the output's mute and volume are on the master line).
struct OutputBoostRow: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x3) {
                HStack(spacing: AOMSpace.x2) {
                    DeviceGlyph(symbol: "hifispeaker")
                    DeviceTitle("Output")
                }
                Spacer(minLength: AOMSpace.x2)
                MagicBoostButton(isOn: service.allAppsBoostEnabled, label: "Magic Boost for the output") {
                    service.allAppsBoostEnabled.toggle()
                }
                .disabled(!service.isSupported || !service.soundEnabled)
                AudioBoostPresetPicker(bundleID: nil, style: .menu)
                    .disabled(!service.isSupported || !service.soundEnabled || !service.allAppsBoostEnabled)
            }
            // 9.16: what becomes of it now. The button lit while the HomePod
            // that plays runs each app's own boost and not this one.
            HStack(spacing: AOMSpace.x3) {
                PanelLabel("Magic Boost")
                AudioEffectReachLine(effect: .magicBoost, isOn: service.allAppsBoostEnabled)
            }
            .padding(.leading, AOMSpace.rowSymbolInset - AOMSpace.rowInset)
        }
        .audioRowPadding()
    }
}

/// The label column of an expanded row's settings. The controls carry their
/// own accessibility labels, so VoiceOver skips this one.
struct PanelLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .aomText(AOMFont.caption, AOMColor.textGuide)
            .lineLimit(1)
            .frame(width: AudioRowMetrics.panelLabelWidth, alignment: .leading)
            .accessibilityHidden(true)
    }
}

/// "L" and "R" at the ends of a balance slider.
struct BalanceEnd: View {
    let side: String
    init(_ side: String) { self.side = side }
    var body: some View {
        Text(side)
            .aomText(AOMFont.badge.weight(.semibold), AOMColor.textGuide)
            .accessibilityHidden(true)
    }
}

/// Expanded output controls: equalizer, balance and HomePod effects, in the
/// same label column as an app's effects.
struct OutputEffectsPanel: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @State private var gesture = AudioDeviceGesture()
    @State private var balance: Float = 0
    @State private var canAdjustBalance = false
    @State private var showEQ = false
    /// What an effect does now stands under its control, not its name.
    private let stateInset = AudioRowMetrics.panelLabelWidth + AOMSpace.x3

    var body: some View {
        let output = outputs.directory.current
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3) {
                PanelLabel("Equalizer")
                Toggle("Equalizer", isOn: updates.binding(\.eqEnabled))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                AOMPopUp("Output equalizer preset", selection: updates.binding(\.eqPreset)) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.eqPreset == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().fixedSize()
                .disabled(!service.eqEnabled)
                Button("Edit…") { showEQ = true }
                    .accessibilityLabel("Edit the output equalizer")
                Spacer(minLength: 0)
            }
            .disabled(!service.soundEnabled)
            AudioEffectReachLine(effect: .equalizer, isOn: service.eqEnabled).padding(.leading, stateInset)
            HStack(spacing: AOMSpace.x3) {
                PanelLabel("System balance")
                HStack(spacing: AOMSpace.x1) {
                    BalanceEnd("L")
                    AudioAdjustmentSlider(scale: .outputBalance, value: Binding(get: { Double(balance) }, set: { newValue in
                        setBalance(Float(newValue), expected: output)
                    }), onEditingChanged: { editing in
                        if editing, let output { gesture.begin(output) }
                        else { gesture.end(); readBalance() }
                    })
                    .accessibilityLabel("Output balance")
                    .accessibilityValue(AudioBalance.spokenValue(balance))
                    BalanceEnd("R")
                }
                .frame(width: AOMRowControlMetrics.sliderWidth)
                .disabled(!canAdjustBalance)
                RowValue(text: canAdjustBalance ? AudioBalance.shortLabel(balance) : "—")
                    .accessibilityHidden(true)
                    .help(canAdjustBalance ? "" : "This output has one volume for both sides, as a HomePod does")
                Button("Center") { setBalance(0, expected: output) }
                    .disabled(!canAdjustBalance || gesture.active || balance == 0)
                Spacer(minLength: 0)
            }
            if let state = AudioEffectReach.balance(output: output.map(outputs.directory.name), adjustable: canAdjustBalance), !PresetManager.isUIPreview {
                AOMStateLine(state: state).padding(.leading, stateInset)
            }
            AirPlayProcessingControls(labelWidth: AudioRowMetrics.panelLabelWidth)
        }
        .padding(.leading, AOMSpace.rowSymbolInset)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.bottom, AOMSpace.x3)
        .onChange(of: output, initial: true) { _, _ in
            gesture.deviceChanged()
            readBalance()
        }
        .onDisappear { gesture.end() }
        .aomSheet(isPresented: $showEQ) {
            EqualizerSheet(title: "Output Equalizer", subtitle: "Applies after each app’s own equalizer",
                           enabled: updates.binding(\.eqEnabled), preset: updates.binding(\.eqPreset),
                           gains: service.eqGains, onBands: { service.setBands($0) },
                           onDone: { showEQ = false })
        }
    }

    private func setBalance(_ value: Float, expected device: AudioOutputDevice?) {
        guard !PresetManager.isUIPreview, canAdjustBalance, let device, gesture.allows(device) else { return }
        guard device == outputs.directory.current, AudioOutputService.setBalance(value, expected: device) else {
            gesture.deviceChanged()
            readBalance()
            return
        }
        balance = value
    }

    private func readBalance() {
        guard !PresetManager.isUIPreview, let device = outputs.directory.current,
              AudioOutputService.canAdjustBalance(expected: device) else {
            canAdjustBalance = false
            balance = 0
            return
        }
        balance = AudioOutputService.currentBalance(expected: device)
        canAdjustBalance = true
    }
}

/// Keep the selection and its tags together. Core Audio may report a new
/// default while the list still contains the disconnected device.
struct AudioInputPickerSnapshot: Equatable {
    let devices: [AudioOutputDevice]
    let selectedUID: String

    init(devices: [AudioOutputDevice] = [], currentID: AudioOutputDevice.ID? = nil) {
        self.devices = devices
        selectedUID = currentID.flatMap { id in devices.first { $0.id == id }?.uid } ?? ""
    }

    var current: AudioOutputDevice? {
        guard !selectedUID.isEmpty else { return nil }
        return devices.first { $0.uid == selectedUID }
    }

    var unavailableLabel: String? {
        guard selectedUID.isEmpty else { return nil }
        return devices.isEmpty ? "No Input Device" : "Current Input Unavailable"
    }
}

struct InputDeviceRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var toast: AOMToastModel
    @State private var input = AudioInputPickerSnapshot()
    @State private var didReadInput = false
    @State private var gesture = AudioDeviceGesture()
    @State private var volume: Double?
    @State private var isMuted = false
    @State private var canAdjustVolume = false
    @State private var canMute = false

    var body: some View {
        let device = input.current
        VStack(spacing: 0) {
            AOMSettingRow("Input device", symbol: "mic") {
                AOMPopUp("Input device", selection: Binding(
                    get: { input.selectedUID },
                    set: { uid in
                        guard !PresetManager.isUIPreview, !gesture.active,
                              !uid.isEmpty, uid != input.selectedUID,
                              input.devices.contains(where: { $0.uid == uid }) else { return }
                        if !AudioOutputService.selectInput(uid: uid) {
                            toast.show("macOS didn’t switch the input. Reconnect it and try again.", tone: .danger)
                        }
                        refresh()
                    })) {
                    if !didReadInput {
                        Text(PresetManager.isUIPreview ? "Input not sampled" : "Reading input devices…").tag("").disabled(true)
                    } else if let message = input.unavailableLabel {
                        Text(message).tag("").disabled(true)
                    }
                    ForEach(input.devices) { Text($0.name).tag($0.uid) }
                }
                .disabled(input.devices.isEmpty || gesture.active)
                .labelsHidden()
                .frame(maxWidth: AOMSize.tileMin)
            }
            AOMSettingRow("Input volume", detail: didReadInput ? nil : "Waiting for the microphone reading",
                          symbol: "slider.horizontal.3") {
                HStack(spacing: AOMSpace.x2) {
                    MuteButton(symbol: isMuted ? "mic.slash.fill" : "mic.fill", muted: isMuted) {
                        toggleMute(expected: device)
                    }
                    .disabled(!canMute || gesture.active)
                    .accessibilityLabel(!canMute ? "Microphone mute unavailable" : isMuted ? "Unmute microphone" : "Mute microphone")
                    .help(canMute ? (isMuted ? "Unmute microphone" : "Mute microphone") : "This input has no confirmed mute control")
                    if let level = volume {
                        Slider(value: Binding(get: { volume ?? level }, set: { newValue in
                            guard !PresetManager.isUIPreview, canAdjustVolume, let device, gesture.allows(device) else { return }
                            guard input.current == device, AudioOutputService.setInputVolume(percent: newValue, expected: device) else {
                                gesture.deviceChanged()
                                refresh()
                                return
                            }
                            volume = newValue
                            if let muted = AudioOutputService.inputMuteState(device.id) {
                                isMuted = muted
                            } else { canMute = false }
                        }), in: 0...100, onEditingChanged: { editing in
                            if editing, let device { gesture.begin(device) }
                            else { gesture.end(); refresh() }
                        })
                        .audioRowSlider()
                        .disabled(!canAdjustVolume)
                        .accessibilityLabel("Microphone input volume")
                        .accessibilityValue("\(Int(level.rounded())) percent")
                        RowValue(text: "\(Int(level.rounded()))%")
                    } else {
                        Text(didReadInput ? "Level not available" : "Reading…")
                            .aomText(AOMFont.callout, AOMColor.textGuide)
                        if didReadInput {
                            Button("Read Again") { refresh() }.disabled(PresetManager.isUIPreview)
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            if canMute && !gesture.active {
                Button(isMuted ? "Unmute Microphone" : "Mute Microphone") {
                    toggleMute(expected: device)
                }
                Divider()
            }
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
        }
        .onDisappear { gesture.end() }
        .aomVisibleTask(id: scenePhase) {
            guard !PresetManager.isUIPreview, scenePhase == .active else { return }
            for await _ in AudioLevelListener.changes(of: .input) { refresh() }
        }
    }

    private func toggleMute(expected device: AudioOutputDevice?) {
        guard !PresetManager.isUIPreview, canMute, !gesture.active, let device, device == input.current else { return }
        if AudioOutputService.toggleInputMute(expected: device) == nil {
            toast.show("Mute wasn’t confirmed by \(device.name). Check it before you speak.", tone: .danger)
        }
        refresh()
    }

    private func refresh() {
        guard !PresetManager.isUIPreview else { return }
        let devices = AudioOutputService.inputDevices()
        let snapshot = AudioInputPickerSnapshot(devices: devices, currentID: AudioOutputService.currentInputDeviceID())
        didReadInput = true
        if snapshot.current != input.current { gesture.deviceChanged() }
        guard let device = snapshot.current, AudioOutputService.deviceUID(device.id) == device.uid else {
            markUnavailable(devices)
            return
        }
        let level = AudioOutputService.inputVolume(device.id)
        let muted = AudioOutputService.inputMuteState(device.id)
        let writable = AudioOutputService.canAdjustInputVolume()
        let hasMuteControl = muted != nil && AudioOutputService.canMuteInput()
        guard AudioOutputService.currentInputDeviceID() == device.id,
              AudioOutputService.deviceUID(device.id) == device.uid else {
            markUnavailable(devices)
            return
        }
        input = snapshot
        if !gesture.active || !gesture.allows(device) {
            volume = level.flatMap { $0.isFinite ? Double(min(1, max(0, $0))) * 100 : nil }
        }
        canAdjustVolume = writable && level != nil
        canMute = hasMuteControl
        isMuted = muted ?? false
    }

    private func markUnavailable(_ devices: [AudioOutputDevice]) {
        gesture.deviceChanged()
        input = AudioInputPickerSnapshot(devices: devices)
        volume = nil
        canAdjustVolume = false
        canMute = false
        isMuted = false
    }
}

struct SoundEffectsRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var alerts = AudioAlertVolume.shared
    @State private var refreshID = 0

    private var phase: AudioAlertVolume.State { alerts.state }
    private var isMuted: Bool { phase == .ready(0) }
    private var muteLabel: String { isMuted ? "Unmute system alerts" : "Mute system alerts" }

    var body: some View {
        let target = alerts.muteTarget
        HStack(spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                DeviceGlyph(symbol: "bell")
                DeviceTitle("Sound effects")
            }
            .help("Alerts and notification sounds")
            Spacer(minLength: AOMSpace.x2)
            switch phase {
            case .reading:
                ProgressView().controlSize(.small).accessibilityLabel("Reading system alert volume")
            case .unavailable, .unconfirmed:
                HStack(spacing: AOMSpace.x2) {
                    Text(phase == .unavailable ? "Alert volume unavailable" : "Couldn’t confirm alert volume")
                        .aomText(AOMFont.callout, AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Read Again") { refreshID &+= 1 }
                        .accessibilityLabel("Read system alert volume again")
                }
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("audio.alerts", [
                    "unavailable": phase == .unavailable, "muteAvailable": alerts.muteTarget != nil,
                    "applying": alerts.applying
                ])
#endif
            case .ready(let percent), .applying(let percent):
                let help = alerts.applying ? "Setting alert volume"
                    : isMuted && target == nil ? "Move the slider to unmute alerts" : muteLabel
                MuteButton(symbol: alerts.applying ? "ellipsis" : isMuted ? "bell.slash.fill" : "bell.fill",
                           muted: isMuted) { toggleMute(target) }
                    .accessibilityLabel(help)
                    .help(help)
                    .disabled(target == nil || PresetManager.isUIPreview)
                Slider(value: Binding(get: { Double(percent) }, set: { alerts.set($0) }), in: 0...100)
                    .audioRowSlider()
                    .disabled(PresetManager.isUIPreview)
                    .accessibilityLabel("System alert volume")
                    .accessibilityValue(alerts.applying ? "Setting \(percent) percent" : "\(percent) percent")
                RowValue(text: alerts.applying ? "Setting…" : "\(percent)%")
                    .accessibilityHidden(true)
                BoostColumnsPlaceholder()
            }
        }
        .audioRowPadding()
        .contentShape(Rectangle())
        .contextMenu {
            if let target {
                Button(target == 0 ? "Mute System Alerts" : "Unmute System Alerts") { toggleMute(target) }
                Divider()
            }
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
                .disabled(PresetManager.isUIPreview)
        }
        .aomVisibleTask(id: scenePhase == .active ? refreshID : nil) {
            guard scenePhase == .active || PresetManager.isUIPreview else { return }
            await alerts.refresh()
        }
    }

    private func toggleMute(_ target: Int?) {
        guard !PresetManager.isUIPreview else { return }
        alerts.applyMuteTarget(target)
    }
}

/// Opens System Settings › Sound (the context-menu way to the system pane).
enum AudioSystemSettings {
    static func openSound() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
