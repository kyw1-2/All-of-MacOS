import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

/// System output above the per-app mixer. Only the master changes macOS's
/// default output; the controls on application strips change saved routes.
struct AudioMasterLine: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    /// A nonactivating panel has no active SwiftUI Scene.
    var floating = false
    /// 9.4: as the output's card at the end of the sound lines.
    var card = false
    @State private var switching: AudioOutputDevice?
    @State private var muting = false
    @State private var level = AudioOutputReadback()
    @State private var interaction = AudioVolumeInteraction()
    @State private var issue: String?
    @State private var changedOutput: String?
    @State private var loaded = false

    private var directory: AudioWorkspaceDirectory { outputs.directory }
    private var isMuted: Bool { level.muted == true }
    private var volume: Double { interaction.draft ?? level.percent ?? 0 }
    private var canMute: Bool { directory.current != nil && level.muted != nil && switching == nil && !muting && !interaction.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if !loaded {
                ProgressView().controlSize(.small).accessibilityLabel("Reading outputs")
            } else if directory.devices.isEmpty {
                AOMInlineEmpty(symbol: "hifispeaker", message: "No output found. Connect a device, then refresh.",
                               actionTitle: "Refresh") { refresh() }
            } else {
                masterControls
            }
            if let issue {
                AOMNotice(.warning, "Check System Output", detail: issue) {
                    Button("Read Again") { self.issue = nil; refresh() }
                    Button("Sound Settings…") { AudioSystemSettings.openSound() }
                        .disabled(PresetManager.isUIPreview)
                }
            } else if service.soundEnabled, let error = service.lastError {
                AOMNotice(.warning, "Audio needs attention", detail: error) {
                    Button("Reconnect") { service.reconnectAll() }
                }
            } else if let current = directory.current, overloads(current) {
                // 9.16: the warning stands with the output it is about, with
                // what was measured and a way to look again.
                let causes = AudioSystemLoad.current()
                AOMNotice(.warning, "\(directory.name(current)) May Crackle", detail: AudioEffectReach.overload(causes)) {
                    Button("Look Again") { service.refresh(); refresh() }
                        .help("Reads the output and the Mac’s load again")
                    if causes.contains(where: { if case .memory = $0 { true } else { false } }) {
                        Button("Free Memory…") { AudioSystemSettings.openActivityMonitor() }
                            .help("Opens Activity Monitor, where the apps that use the most memory stand first")
                            .disabled(PresetManager.isUIPreview)
                    } else {
                        Button("Sound Settings…") { AudioSystemSettings.openSound() }.disabled(PresetManager.isUIPreview)
                    }
                }
            } else if service.soundEnabled && service.airPlayRecovering {
                AOMNotice(info: "Reconnecting HomePod", detail: "Playback continues natively until the receiver answers again.")
            } else if let changedOutput {
                AOMNotice(.info, "System Output Changed", detail: changedOutput) {
                    Button("Dismiss") { self.changedOutput = nil }
                }
            }
        }
        .contextMenu {
            let shown = AudioMuteIntent(directory.current, reading: level)
            Button(shown?.muted == true ? "Unmute Output" : "Mute Output") { toggleMute(from: shown) }
                .disabled(!canMute || shown == nil)
            Divider()
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
                .disabled(PresetManager.isUIPreview)
        }
        .aomVisibleTask(id: floating ? service.isShowing : scenePhase == .active) {
            if PresetManager.isUIPreview { refresh(); return }
            guard floating ? service.isShowing : scenePhase == .active else { return }
            // 9.2: when it changed; every output was read every two seconds.
            for await _ in AudioLevelListener.changes(of: .output) { refresh() }
        }
    }

    /// 7.66 (redesign P0): the default output on one line — the device as a
    /// menu, Mute, the volume and its figure (the Sound menu's order). The
    /// device cards, which cut long names in the middle, are gone.
    private var masterControls: some View {
        let shown = AudioMuteIntent(directory.current, reading: level)
        return Group {
            if card {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    outputMenu
                    HStack(spacing: AOMSpace.x2) { levelControls(shown) }
                }
                .padding(AOMSpace.x3)
                .frame(maxWidth: .infinity, minHeight: AOMFeatureSize.outputCardHeight, alignment: .topLeading)
            } else {
                if floating {
                    HStack(spacing: AOMSpace.x3) {
                        outputMenu.frame(minWidth: 116, alignment: .leading)
                        levelControls(shown)
                    }
                    .padding(.horizontal, AOMSpace.x4)
                    .padding(.vertical, AOMSpace.x3)
                    .aomObjectCard()
                } else {
                    // The name whole on one line with the slider, or over it
                    // (Control Center's Sound), never broken beside it.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AOMSpace.x3) {
                            outputMenu.fixedSize()
                            levelControls(shown).layoutPriority(1)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            outputMenu
                            HStack(spacing: AOMSpace.x2) { levelControls(shown) }
                        }
                    }
                    .padding(.horizontal, AOMSpace.x5)
                    .padding(.vertical, AOMSpace.x2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .aomModuleGround()
                }
            }
        }
    }

    @ViewBuilder private func levelControls(_ shown: AudioMuteIntent?) -> some View {
            Button { toggleMute(from: shown) } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(isMuted ? AOMColor.dangerText : AOMColor.textSecondary)
                    .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!canMute)
            .accessibilityLabel(isMuted ? "Unmute output" : "Mute output")
            .help(isMuted ? "Unmute output" : "Mute output")
            if let current = directory.current, level.adjustable {
                if floating { stepVolume(-5, device: current) }
                Slider(value: Binding(get: { volume }, set: { adjust($0, device: current) }),
                       in: 0...100, onEditingChanged: { editing in
                    if editing { interaction.beginDrag(current) }
                    else { interaction.endDrag(); refresh() }
                })
                .frame(minWidth: 96, maxWidth: .infinity)
                .tint(AOMColor.accent)
                .disabled(switching != nil || muting)
                .accessibilityLabel("Output volume for \(directory.name(current))")
                .accessibilityValue("\(Int(volume.rounded())) percent")
                .onDisappear { interaction.endDrag() }
                if floating { stepVolume(5, device: current) }
                Text("\(Int(volume.rounded()))%")
                    .aomText(card ? AOMFont.headline.monospacedDigit() : AOMFont.metricLarge, isMuted ? AOMColor.textGuide : AOMColor.text)
                    .contentTransition(.numericText())
                    .frame(minWidth: card ? 40 : 60, alignment: .trailing)
                    .accessibilityHidden(true)
            } else {
                Text(directory.current == nil ? "No current output" :
                        (level.writable ? "Level unavailable. Read again." : "Set volume on the device."))
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                if directory.current == nil || level.writable {
                    Button("Refresh") { refresh() }
                }
                Spacer(minLength: 0)
            }
    }

    private func overloads(_ current: AudioOutputDevice) -> Bool {
        service.soundEnabled && AudioRouteState.system(uid: current.uid, issue: false, switching: switching != nil, apps: service.apps) == .overloaded
    }

    private func stepVolume(_ step: Double, device: AudioOutputDevice) -> some View {
        AOMIconButton(step < 0 ? "speaker.minus" : "speaker.plus", label: step < 0 ? "Volume down 5%" : "Volume up 5%") {
            adjust(min(100, max(0, volume + step)), device: device)
        }
        .disabled(switching != nil || muting || interaction.busy)
    }

    /// The current output, with the others to switch the Mac's default to.
    /// Apps with a saved output keep it.
    private var outputMenu: some View {
        let current = directory.current
        let status = AudioRouteState.system(uid: current?.uid, issue: issue != nil || (level.writable && level.percent == nil),
                                            switching: switching != nil, apps: service.soundEnabled ? service.apps : [])
        let state = status.systemLabel(airPlay: directory.currentIsAirPlay, muted: isMuted)
        let title = current.map(directory.name) ?? "No output"
        return Menu {
            ForEach(directory.devices) { device in
                Toggle(isOn: Binding(get: { device == directory.current }, set: { if $0 { choose(device) } })) {
                    Label(directory.name(device), systemImage: AudioOutputSymbol.symbol(for: device.name))
                }
            }
            Divider()
            Button("Sound Settings…") { AudioSystemSettings.openSound() }
                .disabled(PresetManager.isUIPreview)
        } label: {
            HStack(spacing: AOMSpace.x2) {
                AOMTitleMark(AudioOutputSymbol.symbol(for: current?.name ?? ""), font: .title.weight(.medium))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: AOMSpace.x1) {
                        Text(title)
                            .aomText(AOMFont.section, AOMColor.text)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.down")
                            .aomText(AOMFont.badge, AOMColor.textSecondary)
                    }
                    Text(state)
                        .aomText(AOMFont.callout, status.color)
                        .lineLimit(2)
                }
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(switching != nil || muting || interaction.busy)
        .accessibilityLabel("System output")
        .accessibilityValue("\(title), \(state)")
        .help(switching.map { "Switching to \(directory.name($0))" }
              ?? "\(title). Apps with a saved output keep it.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            guard PresetManager.isUIPreview else { return }
            AOMPreviewLayoutReport.note("Audio Mixing", [
                "master": status.rawValue, "masterAdjustable": level.adjustable && current != nil
            ])
        }
        .onChange(of: status) { _, value in
            AOMPreviewLayoutReport.note("Audio Mixing", ["master": value.rawValue])
        }
        .aomPreviewSection("audio.outputs", [
            "count": directory.devices.count,
            "sampleSpeakers": directory.current?.uid == "sample.speakers",
            "headphones": directory.devices.contains(where: { $0.uid == "sample.headphones" })
        ])
#endif
    }

    private func stillCurrent(_ device: AudioOutputDevice) -> Bool {
        AudioOutputService.currentDeviceID() == device.id &&
            AudioOutputService.deviceUID(device.id) == device.uid
    }

    private func adjust(_ newValue: Double, device: AudioOutputDevice) {
        guard !PresetManager.isUIPreview, switching == nil, !muting, level.adjustable else { return }
        guard device == directory.current, stillCurrent(device), let token = interaction.request(newValue, on: device) else {
            interaction.deviceChanged()
            refresh()
            issue = "The output changed. Release the slider and check the selected device."
            return
        }
        issue = nil
        AudioOutputService.shared.setVolume(percent: newValue, expected: device) { ok in
            guard interaction.finish(token) else { return }
            if !interaction.busy || !ok { refresh() }
            if !ok { issue = "Volume wasn’t confirmed. Check the level before trying again." }
        }
    }

    private func toggleMute(from shown: AudioMuteIntent?) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests, switching == nil,
              !muting, !interaction.busy else { return }
        guard let shown, shown.accepts(directory.current, reading: level, read: AudioOutputReadback.measured) else {
            refresh()
            issue = "Output or mute changed. Check the updated status and try again."
            return
        }
        issue = nil
        muting = true
        AudioOutputService.shared.toggleOutputMute(expected: shown.device) { ok in
            muting = false
            refresh()
            if !ok { issue = "Mute wasn’t confirmed. Check the selected output." }
        }
    }

    private func choose(_ device: AudioOutputDevice) {
        guard !PresetManager.isUIPreview, switching == nil, !muting, !interaction.busy,
              device != directory.current, !device.uid.isEmpty else { return }
        guard AudioOutputService.string(device.id, kAudioDevicePropertyDeviceUID) == device.uid else {
            refresh()
            issue = "The chosen output changed. Check the device list and try again."
            return
        }
        switching = device
        issue = nil
        AudioOutputService.shared.select(name: device.name, uid: device.uid) { ok in
            switching = nil
            refresh()
            if !ok || directory.current?.uid != device.uid {
                issue = "Couldn’t confirm \(directory.name(device)). Reconnect it or choose another output."
            }
        }
    }

    private func refresh() {
        if PresetManager.isUIPreview {
            let samples = [
                AudioOutputDevice(id: UInt32.max - 1, uid: "sample.speakers", name: "MacBook Speakers"),
                AudioOutputDevice(id: UInt32.max - 2, uid: "sample.headphones", name: "USB Headphones")
            ]
            outputs.update(AudioWorkspaceDirectory(devices: samples, currentID: samples[0].id))
            level = AudioOutputReadback(level: 0.58, mute: false, writable: true)
            loaded = true
            return
        }
        let devices = AudioOutputService.devices()
        let id = AudioOutputService.currentDeviceID()
        let current = devices.first { $0.id == id }
        // Query transport only on discovery, not in app rows or per tick.
        let transports: [String: UInt32]
        let airPlay: Set<String>
        if devices == directory.devices {
            transports = directory.transports
            airPlay = directory.airPlay
        } else {
            transports = devices.reduce(into: [:]) { table, device in
                table[device.uid] = AudioOutputRestore.transportType(of: device.id)
            }
            airPlay = Set(transports.compactMap { $0.value == kAudioDeviceTransportTypeAirPlay ? $0.key : nil })
        }
        let measured = current.flatMap(AudioOutputReadback.measured)
        let reading = measured ?? AudioOutputReadback()
        let stable = measured != nil
        let next = AudioWorkspaceDirectory(devices: devices, currentID: stable ? id : nil,
                                           airPlay: airPlay, transports: transports)
        if directory.current != next.current {
            interaction.deviceChanged()
            issue = nil
            changedOutput = nil
            if loaded, let current = next.current {
                changedOutput = "\(next.name(current)). Saved app outputs are unchanged."
            }
        }
        outputs.update(next)
        level = reading
        loaded = true
    }
}
