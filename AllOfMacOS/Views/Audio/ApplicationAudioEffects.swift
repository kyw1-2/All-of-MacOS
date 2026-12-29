import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

// MARK: - Application effects (inline and in the inspector)

/// One app's effects: Volume Overdrive, balance, equalizer, output, timed
/// mute, favorite and reset. Drawn under the app's row (label column beside
/// the controls) or in the page's inspector (D18: labels above, controls the
/// inspector's width). The audio engine and its lifecycle are unchanged.
struct ApplicationAudioEffects: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    @EnvironmentObject private var toast: AOMToastModel
    @Environment(\.undoManager) private var undoManager
    let app: AppAudioState
    var stacked = false
    var showsRoute = true
    @State private var balance: Float
    @State private var overdrive: Float
    @State private var showEQ = false

    init(app: AppAudioState, stacked: Bool = false, showsRoute: Bool = true) {
        self.app = app
        self.stacked = stacked
        self.showsRoute = showsRoute
        _balance = State(initialValue: AudioBalance.clamp(app.balance))
        _overdrive = State(initialValue: AudioVolumeOverdrive.clamp(app.overdrive))
    }

    private var mix: AudioMixPresentation {
        outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
    }

    var body: some View {
        if mix.canEdit {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if mix.effectMode != .applied {
                    Text(mix.effectMode == .bypassed
                         ? "HomePod effects are bypassed. Changes are saved."
                         : "Effects are saved until this app is processed.")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, stacked ? 0 : AOMSpace.rowSymbolInset)
                }
                effectControls
            }
        } else {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if !mix.canInspect {
                    Text("This process has no saved app effects.")
                        .aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                } else {
                    if stacked {
                        // 8.3 (UI pass; SoundSource's per-app options): in an
                        // inspector the saved effects are rows like Volume and
                        // Output, not a sentence that ran into "EQ off".
                        AOMInspectorRow("Overdrive", text: "\(Int((app.overdrive * 100).rounded()))%")
                        AOMInspectorRow("Balance", text: AudioBalance.spokenValue(app.balance))
                        AOMInspectorRow("Magic Boost", text: app.magicBoost ? "On" : "Off")
                        AOMInspectorRow("Equalizer", text: service.appEQEnabled(app.bundleID) ? service.appEQPreset(app.bundleID) : "Off")
                    } else {
                        Text(AOMMeta.phrase([
                            "Overdrive \(Int((app.overdrive * 100).rounded()))%",
                            AudioBalance.percent(app.balance) == 0 ? "balance centered" : "balance \(AudioBalance.spokenValue(app.balance))",
                            app.magicBoost ? "Magic Boost on" : "Magic Boost off",
                            service.appEQEnabled(app.bundleID) ? "EQ \(service.appEQPreset(app.bundleID))" : "EQ off"
                        ]))
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if showsRoute {
                        Text(outputs.route(for: app).detail)
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, stacked ? 0 : AOMSpace.rowSymbolInset)
            .padding(.bottom, stacked ? 0 : AOMSpace.x3)
        }
    }

    private var effectControls: some View {
        VStack(alignment: .leading, spacing: stacked ? AOMSpace.x3 : AOMSpace.x2) {
            row("Volume Overdrive") {
                AudioAdjustmentSlider(scale: .overdrive, value: Binding(get: { Double(overdrive) }, set: { newValue in
                    guard mix.canEdit else { return }
                    overdrive = Float(newValue)
                    service.setOverdrive(overdrive, bundleID: app.bundleID)
                }))
                .frame(width: sliderWidth)
                .frame(maxWidth: stacked ? .infinity : nil)
                .accessibilityLabel("Volume Overdrive for \(app.name)")
                .accessibilityValue("\(Int((overdrive * 100).rounded())) percent")
                .help("Amplify up to 400%. A limiter protects against peaks.")
                RowValue(text: "\(Int((overdrive * 100).rounded()))%")
                if !stacked { Spacer(minLength: 0) }
            }
            row("Balance") {
                HStack(spacing: AOMSpace.x1) {
                    BalanceEnd("L")
                    AudioAdjustmentSlider(scale: .appBalance, value: Binding(get: { Double(balance) }, set: { newValue in
                        guard mix.canEdit else { return }
                        balance = AudioBalance.stepped(Float(newValue))
                        service.setBalance(balance, bundleID: app.bundleID)
                    }))
                    .accessibilityLabel("Balance for \(app.name)")
                    .accessibilityValue(AudioBalance.spokenValue(balance))
                    .accessibilityAction(named: "Center") { centerBalance() }
                    BalanceEnd("R")
                }
                .frame(width: sliderWidth)
                .frame(maxWidth: stacked ? .infinity : nil)
                RowValue(text: AudioBalance.shortLabel(balance))
                    .accessibilityHidden(true)
                Button("Center") { centerBalance() }
                    .controlSize(.small)
                    .disabled(balance == 0)
                    .accessibilityLabel("Center balance for \(app.name)")
                    .help("Equal left and right")
                if !stacked { Spacer(minLength: 0) }
            }
            row("Magic Boost") {
                Toggle("Magic Boost for \(app.name)", isOn: Binding(get: { app.magicBoost }, set: { on in
                    if on != app.magicBoost { service.toggleMagicBoost(bundleID: app.bundleID) }
                }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(app.bundleID.isEmpty)
                // 7.66: the app's preset, moved here from the row.
                AudioBoostPresetPicker(bundleID: app.bundleID, style: .menu)
                    .disabled(!app.magicBoost || app.bundleID.isEmpty)
                Spacer(minLength: 0)
            }
            row("Equalizer") {
                Toggle("Equalizer for \(app.name)", isOn: Binding(get: { service.appEQEnabled(app.bundleID) },
                                                                    set: { service.setAppEQEnabled($0, bundleID: app.bundleID) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                AOMPopUp("Equalizer preset for \(app.name)", selection: Binding(
                    get: { service.appEQPreset(app.bundleID) },
                    set: { service.setAppEQPreset($0, bundleID: app.bundleID) })) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.appEQPreset(app.bundleID) == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.small).fixedSize()
                Button("Edit…") { showEQ = true }.controlSize(.small)
                    .accessibilityLabel("Edit the equalizer for \(app.name)")
                Spacer(minLength: 0)
            }
            if showsRoute {
                row("Output") {
                    AudioAppRouteMenu(app: app, compact: false)
                        .fixedSize(horizontal: !stacked, vertical: false)
                    Spacer(minLength: AOMSpace.x2)
                    if !stacked { commands }
                }
            }
            if stacked || !showsRoute {
                HStack(spacing: AOMSpace.x2) { commands; Spacer(minLength: 0) }
            }
            if mix.status == .error {
                Text(app.error ?? app.processingStatus)
                    .aomText(AOMFont.callout, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                if app.pid > 0 {
                    Button("Reconnect") {
                        guard service.matches(app) else {
                            toast.show("The app changed. Choose its current row to reconnect.", tone: .info)
                            return
                        }
                        service.reconnect(pid: app.pid)
                        toast.show("Reconnecting \(app.name)", tone: .info)
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Reconnect \(app.name)")
                }
            }
        }
        .padding(.leading, stacked ? 0 : AOMSpace.rowSymbolInset)
        .padding(.trailing, stacked ? 0 : AOMSpace.rowInset)
        .padding(.bottom, stacked ? 0 : AOMSpace.x3)
        .aomSheet(isPresented: $showEQ) {
            EqualizerSheet(title: "Equalizer", subtitle: app.name,
                           enabled: Binding(get: { service.appEQEnabled(app.bundleID) },
                                            set: { service.setAppEQEnabled($0, bundleID: app.bundleID) }),
                           preset: Binding(get: { service.appEQPreset(app.bundleID) },
                                           set: { service.setAppEQPreset($0, bundleID: app.bundleID) }),
                           gains: service.appEQGains(app.bundleID),
                           onBands: { service.setAppBands($0, bundleID: app.bundleID) },
                           onDone: { showEQ = false })
        }
        .onChange(of: app.balance, initial: true) { _, value in balance = AudioBalance.clamp(value) }
        .onChange(of: app.overdrive, initial: true) { _, value in overdrive = AudioVolumeOverdrive.clamp(value) }
    }

    private var sliderWidth: CGFloat? { stacked ? nil : AOMRowControlMetrics.sliderWidth }

    /// A label and its controls: beside each other under a row, the label
    /// above them in the inspector.
    @ViewBuilder private func row<Controls: View>(_ label: String, @ViewBuilder _ controls: () -> Controls) -> some View {
        let built = controls()
        if stacked {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(label).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                HStack(spacing: AOMSpace.x2) { built }
            }
            // 8.16 (N04): the signal strip's blocks scroll to their control.
            .id("signal.\(label)")
        } else {
            HStack(spacing: AOMSpace.x3) {
                PanelLabel(label)
                built
            }
        }
    }

    @ViewBuilder private var commands: some View {
        Menu("Timed Mute") {
            AudioTimedMuteItems(service: service, bundleID: app.bundleID)
        }
        .controlSize(.small).fixedSize()
        .disabled(!service.soundEnabled || app.bundleID.isEmpty)
        Button(service.isFavorite(app.bundleID) ? "Unfavorite" : "Favorite",
               systemImage: service.isFavorite(app.bundleID) ? "star.fill" : "star") {
            service.toggleFavorite(app.bundleID)
        }
        .controlSize(.small)
        Button("Reset") { Self.reset(app, service: service, undoManager: undoManager, toast: toast) }
            .controlSize(.small)
            .help("Volume 100%, balance centered, no overdrive, boost or equalizer")
    }

    private func centerBalance() {
        balance = 0
        service.setBalance(0, bundleID: app.bundleID)
    }

    /// Reset is one undoable step (design-3.4.0 b.4): the toast offers Undo
    /// and Edit › Undo Reset Effects brings every value back. The values to
    /// restore come from the app's stored state, so the row, its context
    /// menu and the inspector share one implementation.
    @MainActor
    static func reset(_ app: AppAudioState, service: AppAudioMixerService, undoManager: UndoManager?, toast: AOMToastModel) {
        let bundleID = app.bundleID
        let before = (gain: min(max(app.gain, 0), 1), overdrive: app.overdrive, balance: AudioBalance.clamp(app.balance),
                      boost: app.magicBoost, eq: service.appEQEnabled(bundleID))
        let apply: @MainActor () -> Void = {
            service.setGain(1, bundleID: bundleID)
            service.setOverdrive(1, bundleID: bundleID)
            service.setBalance(0, bundleID: bundleID)
            if service.apps.first(where: { $0.bundleID == bundleID })?.magicBoost == true {
                service.toggleMagicBoost(bundleID: bundleID)
            }
            service.setAppEQEnabled(false, bundleID: bundleID)
        }
        let revert: @MainActor () -> Void = {
            service.setGain(before.gain, bundleID: bundleID)
            service.setOverdrive(before.overdrive, bundleID: bundleID)
            service.setBalance(before.balance, bundleID: bundleID)
            if (service.apps.first(where: { $0.bundleID == bundleID })?.magicBoost ?? false) != before.boost {
                service.toggleMagicBoost(bundleID: bundleID)
            }
            service.setAppEQEnabled(before.eq, bundleID: bundleID)
        }
        // This reset, whatever was changed since (9.3.1): it took back the
        // window's last change.
        let change = AOMUndo.change("Reset Effects", undoManager: undoManager, perform: apply, revert: revert)
        toast.show("Reset effects for \(app.name)", action: { change.undo() })
    }
}

// MARK: - Equalizer sheet

/// The 10-band equalizer in a focused sheet (SoundSource's EQ popover).
struct EqualizerSheet: View {
    /// Wide enough for the header controls; the ten bands need less.
    private static let width: CGFloat = 640

    let title: String
    let subtitle: String
    @Binding var enabled: Bool
    @Binding var preset: String
    let gains: [Float]
    let onBands: ([Float]) -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(title).font(AOMFont.pageStatus)
                    Text(subtitle).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                Spacer(minLength: AOMSpace.x3)
                Toggle("Enabled", isOn: $enabled).toggleStyle(.switch).controlSize(.small)
                AOMPopUp("Preset", selection: $preset) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if preset == "Custom" { Text("Custom").tag("Custom") }
                }
                .controlSize(.small).fixedSize()
                Button("Flat") { preset = "Flat" }.controlSize(.small)
                    .help("Set every band to 0 dB")
                Button("Done", action: onDone).keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            AudioEqualizerControls(gains: gains, enabled: enabled, onChange: onBands)
            AOMFootnote("Boosts lower the level first to stay clean", detail: "Boosted bands lower the overall level first so loud passages stay clean; Magic Boost restores loudness.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: Self.width, idealWidth: Self.width)
    }
}

extension View {
    /// One app's effects over its line or strip, where the inspector is closed.
    func audioEffectsPopover(for app: AppAudioState, isPresented: Binding<Bool>) -> some View {
        aomPopover(isPresented: isPresented) {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text(app.name).font(AOMFont.headline).lineLimit(1)
                ApplicationAudioEffects(app: app, stacked: true)
            }
            .padding(AOMSpace.x3)
            .frame(width: AOMSize.inspectorIdeal + AOMSpace.x3 * 2)
        }
    }
}
