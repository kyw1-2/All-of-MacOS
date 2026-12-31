import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

// MARK: - Shared row controls

/// SoundSource's Magic Boost button: a waveform that lights when on.
struct MagicBoostButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let isOn: Bool
    let label: String
    var savedOnly = false
    let action: () -> Void
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        Button(action: action) {
            Image(systemName: "waveform.badge.plus")
                .aomText(AOMFont.callout.weight(.semibold), isOn && isEnabled && !savedOnly ? AOMColor.accent : AOMColor.textSecondary)
                .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                .overlay {
                    if isOn {
                        shape.strokeBorder(isEnabled && !savedOnly ? AOMColor.accent : AOMColor.strongLine, lineWidth: 1)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isEnabled && !savedOnly ? (isOn ? "On" : "Off") : (isOn ? "Saved on" : "Saved off"))
        .help(!isEnabled || savedOnly ? "Saved Magic Boost setting" : isOn ? "Magic Boost on: lifts quiet passages" : "Magic Boost")
    }
}

/// The trailing disclosure, drawn like `AOMDisclosureRows`: a chevron that
/// turns down while the row's effects are open.
private struct DisclosureButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var expanded: Bool
    let label: String
    let onToggle: () -> Void
    var body: some View {
        Button {
            onToggle()
            withAnimation(AOMCraftMotion.resolve(AOMCraftMotion.inlineFold, reduceMotion: reduceMotion)) { expanded.toggle() }
        } label: {
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(AOMFont.caption.weight(.semibold))
                .foregroundStyle(AOMColor.textSecondary)
                .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .help(expanded ? "Hide \(sentenceLabel)" : "Show \(sentenceLabel)")
    }

    /// "Effects for Safari" → "effects for Safari": only the first letter is
    /// lowered, so app names keep their capitals.
    private var sentenceLabel: String { label.prefix(1).lowercased() + label.dropFirst() }
}

// MARK: - Application row

struct ApplicationAudioRow: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    private var presentation: AudioMixPresentation {
        outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
    }
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.undoManager) private var undoManager
    let app: AppAudioState
    /// D18: the app shown in the page's inspector, and whether the inspector
    /// is on screen (then the chevron selects instead of expanding).
    let isSelected: Bool
    let inspectorShown: Bool
    let compact: Bool
    let showsMeters: Bool
    let onSelect: () -> Void
    @State private var volume: Double
    @State private var expanded: Bool

    init(app: AppAudioState, isSelected: Bool, inspectorShown: Bool, compact: Bool, showsMeters: Bool = true,
         initiallyExpanded: Bool = false, onSelect: @escaping () -> Void) {
        self.app = app
        self.isSelected = isSelected
        self.inspectorShown = inspectorShown
        self.showsMeters = showsMeters
        self.onSelect = onSelect
        self.compact = compact
        _volume = State(initialValue: Double(min(max(app.gain, 0), 1)) * Double(app.overdrive))
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        let display = presentation
        VStack(alignment: .leading, spacing: 0) {
            row(display)
                .audioRowPadding()
                // Grey while mixing is off; the plate keeps the page's colour.
                .saturation(service.soundEnabled ? 1 : 0)
                .contentShape(Rectangle())
                .background { AOMRowPlate(selected: inspectorShown && isSelected, inset: AOMSpace.x1 + AOMSpace.x0_5) }
                .aomCalmHover(radius: AOMRadius.card)
                // Clicking a row (or a control on it) makes it the inspected app.
                .simultaneousGesture(TapGesture().onEnded { onSelect() })
                .contextMenu { AudioAppMenuItems(app: app, mix: display, service: service, toast: toast, undoManager: undoManager) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(app.name)
                .accessibilityAddTraits(.aomSelected(inspectorShown && isSelected))
                .accessibilityActions {
                    if display.canInspect {
                        Button(expanded && !inspectorShown ? "Hide Effects" : "Show Effects") {
                            onSelect()
                            if !inspectorShown { expanded.toggle() }
                        }
                        Button(service.isFavorite(app.bundleID) ? "Remove from Favorites" : "Add to Favorites") {
                            service.toggleFavorite(app.bundleID)
                        }
                    }
                }

            if expanded && !inspectorShown {
                ApplicationAudioEffects(app: app, stacked: compact, showsRoute: false)
                    // Under the app's name, past its icon.
                    .padding(.leading, compact ? AOMSpace.rowInset + AOMIcon.launcherTile + AOMSpace.x2 : 0)
                    .padding([.trailing, .vertical], compact ? AOMSpace.x2 : 0)
                    .saturation(service.soundEnabled ? 1 : 0)
                    .transition(.opacity)
            }
        }
        .onChange(of: app.gain) { _, _ in volume = combined }
        .onChange(of: app.overdrive) { _, _ in volume = combined }
        .onChange(of: service.soundEnabled) { _, _ in volume = combined }
    }

    private func row(_ display: AudioMixPresentation) -> some View {
        let until = display.activeMuteEnd(muted: app.muted, deadline: service.timedMuteEnds[app.bundleID])
        return HStack(spacing: compact ? AOMSpace.x1 : AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                AudioIdentityIcon(app: app, size: AOMIcon.launcherTile)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    HStack(spacing: AOMSpace.x1) {
                        Text(app.name).font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                            .help(app.name)
                            .accessibilityValue(display.showsPlayback ? "Playing" : "")
                        if service.isFavorite(app.bundleID) {
                            Image(systemName: "star.fill").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                                .accessibilityLabel("Favorite")
                        }
                        if display.showsPlayback && service.hasEffects(app) {
                            Text("FX").aomText(AOMFont.badge, AOMColor.textGuide)
                                .accessibilityLabel("Effects applied")
                                .help("Audio effects are applied to \(app.name)")
                        }
                    }
                    if service.soundEnabled {
                        AudioAppStatusLabel(app: app, mix: display, timedMute: until != nil)
                    }
                }
            }
            .frame(minWidth: compact ? AudioRowMetrics.compactIdentityMinWidth
                   : AudioRowMetrics.nameMinWidth + AOMIcon.row + AOMSpace.x2,
                   maxWidth: .infinity, minHeight: AOMSize.rowDetail, alignment: .leading)
            AudioAppRouteMenu(app: app, compact: true)
                .frame(width: compact ? AudioRowMetrics.compactRouteWidth : AudioRowMetrics.routeWidth, alignment: .leading)
            volumeControls(display, until: until)
        }
    }

    @ViewBuilder private func volumeControls(_ display: AudioMixPresentation, until: Date?) -> some View {
        MuteButton(symbol: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                   muted: app.muted && display.effectMode == .applied) {
            _ = service.toggleMute(bundleID: app.bundleID)
        }
        .accessibilityLabel(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
        .accessibilityValue(display.effectMode == .applied ? (app.muted ? "Muted" : "Unmuted")
                            : (app.muted ? "Saved as muted" : "Saved as unmuted"))
        .disabled(!display.canEdit)
        .help(display.effectMode != .applied ? "Saved mute preference" : until.map { "Muted until \($0.aomTimeSeconds)" }
              ?? (app.muted ? "Unmute" : "Mute"))
        // The single 0–400% track names the boost range instead of coloring it.
        AOMOverdriveSlider(value: Binding(get: { volume }, set: { setCombinedVolume($0) }),
                           isMuted: app.muted, isApplied: display.effectMode == .applied)
        // A separate signal line below the fixed gain track. The live
        // signal should never appear to be a moving volume control.
        .overlay {
            if showsMeters && display.showsMeter {
                AppAudioOnFaceMeter(reading: service.meters.reading(for: app), volume: volume,
                                    previewLevel: PresetManager.isUIPreview && app.isPlaying ? 0.62 : nil)
            }
        }
        .frame(height: AOMIcon.hitArea)
        .frame(minWidth: compact ? AudioRowMetrics.compactSliderMinWidth : AudioRowMetrics.sliderMinWidth,
               maxWidth: AudioRowMetrics.sliderMaxWidth)
        .disabled(!display.canEdit)
        .accessibilityLabel("Volume for \(app.name)")
        .accessibilityValue(display.volumeValue(volumeLabel))
        .accessibilityHint(volume > 1.0001 ? "Above 100 percent uses Volume Overdrive." : "")
        AudioVolumeValue(label: volumeLabel, decibels: AOMVolumeScale.decibels(volume), compact: compact)
            .help(display.effectMode != .applied ? "Stored volume, not currently applied"
                  : volume > 1.0001 ? "Volume Overdrive \(volumeLabel), \(AOMVolumeScale.decibels(volume))"
                  : "Volume, \(AOMVolumeScale.decibels(volume))")
        MagicBoostButton(isOn: app.magicBoost, label: "Magic Boost for \(app.name)", savedOnly: display.effectMode != .applied) {
            service.toggleMagicBoost(bundleID: app.bundleID)
        }
        .disabled(!display.canEdit)
        .frame(width: compact ? nil : AudioRowMetrics.optionWidth)
        if inspectorShown {
            // D18: the effects are in the inspector; this shows them there.
            Button(action: onSelect) {
                Image(systemName: "sidebar.trailing")
                    .foregroundStyle(isSelected ? AOMColor.text : AOMColor.textSecondary)
                    .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Effects for \(app.name) in the inspector")
            .help("Show \(app.name)'s effects in the inspector")
            .frame(width: compact ? nil : AudioRowMetrics.optionWidth)
        } else {
            DisclosureButton(expanded: $expanded, label: "Effects for \(app.name)", onToggle: onSelect)
                .disabled(!display.canInspect)
                .frame(width: compact ? nil : AudioRowMetrics.optionWidth)
        }
    }

    private var combined: Double { Double(min(max(app.gain, 0), 1)) * Double(app.overdrive) }

    /// Keep the next arrow or VoiceOver action based on this gesture's
    /// saved value, even before the next engine snapshot arrives.
    private func setCombinedVolume(_ value: Double) {
        guard service.soundEnabled, presentation.canEdit else { return }
        onSelect()
        volume = AOMVolumeScale.stored(value)
        service.setVolume(value, bundleID: app.bundleID)
    }

    private var volumeLabel: String {
        "\(AOMVolumeScale.percent(volume))%"
    }

}

extension View {
    /// A toolbar button's name beside its picture, or the picture alone.
    @ViewBuilder func aomToolbarName(_ shown: Bool) -> some View {
        if shown { labelStyle(.titleAndIcon) } else { labelStyle(.iconOnly) }
    }
}

/// 9.5: what is played, into a file.
struct SoundRecordMenu: View {
    let isSupported: Bool
    let named: Bool
    @ObservedObject private var recorder = SoundRecorder.shared

    var body: some View {
        Button { recorder.toggle(.mac) } label: {
            // 9.14: a round picture alone could be anything.
            Label(recorder.source == nil ? "Record" : "Stop", systemImage: recorder.source == nil ? "record.circle" : "stop.circle.fill")
                .aomToolbarName(named)
        }
        .accessibilityLabel(recorder.source == nil ? "Record the Mac’s Sound" : "Stop Recording Sound")
        .disabled(!isSupported)
        .help(recorder.source.map { "Stop recording the sound of \($0.name)" }
              ?? "Record everything the Mac plays to a file, without the microphone. For one app, use Record Its Sound in the app’s menu.")
    }
}

/// An app's menu, the same on its row and on its line.
struct AudioAppMenuItems: View {
    let app: AppAudioState
    let mix: AudioMixPresentation
    let service: AppAudioMixerService
    let toast: AOMToastModel
    let undoManager: UndoManager?

    var body: some View {
        Button(app.muted ? "Unmute" : "Mute") { _ = service.toggleMute(bundleID: app.bundleID) }
            .disabled(!mix.canEdit)
        Button(service.isFavorite(app.bundleID) ? "Remove from Favorites" : "Add to Favorites",
               systemImage: service.isFavorite(app.bundleID) ? "star.slash" : "star") {
            service.toggleFavorite(app.bundleID)
        }
        Button(service.isHidden(app.bundleID) ? "Show in List" : "Hide from List",
               systemImage: service.isHidden(app.bundleID) ? "eye" : "eye.slash") {
            service.toggleHidden(app.bundleID)
            toast.show(service.isHidden(app.bundleID) ? "\(app.name) hidden; Show All lists it under Hidden" : "\(app.name) shown", tone: .info)
        }
        Menu("Timed Mute") { AudioTimedMuteItems(service: service, bundleID: app.bundleID) }
            .disabled(!service.soundEnabled || app.bundleID.isEmpty)
        Divider()
        if SoundRecorder.shared.isRecording(app.bundleID) {
            Button("Stop Recording Its Sound") { SoundRecorder.shared.stop() }
        } else {
            Button("Record Its Sound") { SoundRecorder.shared.start(.app(bundleID: app.bundleID, name: app.name)) }
                .disabled(SoundRecorder.shared.source != nil || !service.isSupported || app.bundleID.isEmpty)
        }
        Divider()
        Button("Reset Effects") {
            ApplicationAudioEffects.reset(app, service: service, undoManager: undoManager, toast: toast)
        }
        .disabled(!mix.canEdit)
        if app.pid > 0 && service.soundEnabled {
            Button("Reconnect") { reconnect() }
        }
    }

    private func reconnect() {
        guard service.matches(app) else {
            toast.show("The app changed. Choose its current row to reconnect.", tone: .info)
            return
        }
        service.reconnect(pid: app.pid)
        toast.show("Reconnecting \(app.name)", tone: .info)
    }
}

/// 8.14: the Timed Mute choices, written once for the app row's menu and its
/// effects pane (the same eight lines stood in both).
struct AudioTimedMuteItems: View {
    private struct Choice { let seconds: TimeInterval; let title: String }
    private static let choices = [Choice(seconds: 30, title: "30 Seconds"), Choice(seconds: 60, title: "1 Minute"),
                                  Choice(seconds: 120, title: "2 Minutes"), Choice(seconds: 300, title: "5 Minutes")]
    let service: AppAudioMixerService
    let bundleID: String

    var body: some View {
        ForEach(Self.choices, id: \.seconds) { choice in
            Button(choice.title) { service.timedMute(bundleID: bundleID, seconds: choice.seconds) }
        }
        if service.timedMuteEnds[bundleID] != nil {
            Divider()
            Button("End Timed Mute") { service.cancelTimedMute(bundleID: bundleID) }
        }
    }
}

/// Rows and channels agree even when no native process icon is available.
/// A cache miss is remembered; a PID is never looked up as an app identity.
struct AudioIdentityIcon: View {
    let app: AppAudioState
    let size: CGFloat

    private var icon: NSImage? {
        app.bundlePath.map { AppMetadataCache.shared.fileIcon(for: URL(fileURLWithPath: $0)) }
            ?? (app.bundleID.hasPrefix("pid-") ? nil : AppMetadataCache.shared.icon(for: app.bundleID))
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
            } else if let initial = app.name.first(where: { $0.isLetter || $0.isNumber }) {
                // Use the actual app name, including Hangul, rather than
                // identical dashed placeholders for every missing icon.
                Text(String(initial.uppercased().prefix(1)))
                    .aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
                    .frame(width: size, height: size)
                    .background(AOMColor.groupPressed, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            } else {
                Image(systemName: "app").aomText(AOMFont.headline, AOMColor.textGuide)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - On-face meter

/// A separate signal rail aligned with the slider's filled length. Only
/// this view follows its own 10 Hz samples, never the whole row.
struct AppAudioOnFaceMeter: View {
    @ObservedObject var reading: AppAudioMeters.Reading
    /// 0…4, as the slider shows it.
    let volume: Double
    /// UI previews: a fixed level for a playing sample app.
    var previewLevel: Double?

    var body: some View {
        let level = previewLevel ?? Double(reading.level)
        GeometryReader { geometry in
            let filled = geometry.size.width * AOMVolumeScale.position(for: volume)
            let width = AppAudioOnFaceMeter.barWidth(filled: filled, level: level)
            ZStack(alignment: .leading) {
                if width > 0.5 {
                    Capsule()
                        .fill(level >= 0.92 ? AOMColor.warning : AOMColor.accent)
                        .frame(width: width, height: 2)
                        .opacity(0.9)
                }
                AudioPeakMarker(level: level, length: filled, vertical: false)
                    .id(ObjectIdentifier(reading))
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Pure: the bar's length — the filled track scaled by the level (0…1).
    static func barWidth(filled: CGFloat, level: Double) -> CGFloat {
        max(0, filled * CGFloat(min(max(level, 0), 1)))
    }
}

/// Both the channel and the inspector use the same saved-output menu.
/// Choosing an output here never changes the Mac's default device.
struct AudioAppRouteMenu: View {
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var toast: AOMToastModel
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    let app: AppAudioState
    let compact: Bool

    private var directory: AudioWorkspaceDirectory { outputs.directory }
    private var route: AudioWorkspaceDirectory.Route { outputs.route(for: app) }
    private var routeDescription: String {
        if route.missing { return route.detail }
        if !service.soundEnabled { return "Mixing off. Saved output: \(route.label)" }
        if hidden { return "Hidden. \(route.detail)" }
        return "\(routeState) · \(route.label). Changes only \(app.name), not System Output."
    }

    private var routeState: String {
        if route.missing { return "Unavailable" }
        switch outputs.status(for: app, enabled: service.soundEnabled) {
        case .applied: return "Applied"
        case .connecting, .reconnecting: return "Checking…"
        case .error: return "Unconfirmed"
        default: return "Saved"
        }
    }
    private var hidden: Bool { service.isHidden(app.bundleID) }

    var body: some View {
        Group {
            if AudioMixPresentation.editable(app, enabled: service.soundEnabled) {
                picker
            } else {
                // A disabled native Menu can keep its blue title, a misleading
                // affordance when the row is only displaying saved values.
                routeLabel(editable: false)
                    .accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel("Output preference for \(app.name)")
        .accessibilityValue(routeDescription)
        .help(routeDescription)
    }

    private var picker: some View {
        Menu {
            Text("Output for \(app.name)")
            Text(route.detail)
            Toggle("System Default", isOn: choice(nil))
            Divider()
            ForEach(directory.devices) { device in
                Toggle(directory.name(device), isOn: choice(device))
                    .disabled(!directory.canTake(device, airPlayEffects: service.airPlayProcessingEnabled))
            }
            if !directory.airPlay.isEmpty && !service.airPlayProcessingEnabled {
                Text("AirPlay needs HomePod effects in Devices & Effects.")
            }
            if hidden {
                Divider()
                Button("Show in List") {
                    guard !PresetManager.isUIPreview, service.isHidden(app.bundleID) else { return }
                    service.toggleHidden(app.bundleID)
                }
            }
        } label: {
            routeLabel(editable: true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(route.missing ? AOMColor.warningText : AOMColor.text)
    }

    private func routeLabel(editable: Bool) -> some View {
        HStack(spacing: AOMSpace.x1) {
            if hidden { Image(systemName: "eye.slash") }
            else if route.missing { Image(systemName: "exclamationmark.triangle") }
            VStack(alignment: .leading, spacing: 0) {
                Text(route.displayName)
                    .lineLimit(1).truncationMode(.middle)
                if routeState != "Applied" && (route.uid != nil || routeState != "Saved") {
                    Text(routeState).aomText(AOMFont.caption, route.missing ? AOMColor.warningText : AOMColor.textGuide)
                }
            }
            if editable { Image(systemName: "chevron.down") }
        }
        .aomText(compact ? AOMFont.caption : AOMFont.callout,
                 route.missing ? AOMColor.warningText : (editable ? AOMColor.text : AOMColor.textGuide))
        .padding(.horizontal, AOMSpace.x1)
        .frame(minHeight: AOMIcon.hitArea)
        .contentShape(Rectangle())
    }

    private func choice(_ device: AudioOutputDevice?) -> Binding<Bool> {
        Binding(get: { route.uid == device?.uid }, set: { selected in
            if selected { AudioAppRouting.set(device, for: app, service: service, directory: directory, toast: toast) }
        })
    }
}

/// One app's output, from its menu or from its line: judged once more against
/// what is there now, then saved.
@MainActor
enum AudioAppRouting {
    static func set(_ device: AudioOutputDevice?, for app: AppAudioState, service: AppAudioMixerService,
                    directory: AudioWorkspaceDirectory, toast: AOMToastModel) {
            guard service.soundEnabled, !PresetManager.isUIPreview, device?.uid != directory.route(for: app.outputDeviceUID).uid else { return }
            guard service.apps.contains(where: {
                AudioMixPresentation.canRoute(app, live: $0, enabled: service.soundEnabled)
            }) else {
                toast.show("The app changed. Open its output menu again.", tone: .info)
                return
            }
            if let device {
                switch directory.choice(for: device,
                                        observedUID: AudioOutputService.string(device.id, kAudioDevicePropertyDeviceUID),
                                        transport: AudioOutputRestore.transportType(of: device.id),
                                        effectsEnabled: service.airPlayProcessingEnabled) {
                case .available: break
                case .disconnected:
                    toast.show("Output disconnected. Reconnect it or choose System Default.", tone: .info)
                    return
                case .needsEffects:
                    toast.show("Turn on HomePod effects in Devices & Effects first.", tone: .info)
                    return
                case .unknownTransport:
                    toast.show("Couldn’t identify this output. Reconnect it and try again.", tone: .info)
                    return
                }
            }
            service.setOutputRoute(uid: device?.uid, bundleID: app.bundleID)
            toast.show("Saved output for \(app.name): \(device.map(directory.name) ?? "System Default")", tone: .info)
    }
}
