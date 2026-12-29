import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

// MARK: - Channel strips (7.34)

/// Reserve the same space for the outer selection rings as for the gaps.
/// At 980 pt with the inspector, a 124 pt × 5 bank would cut off the
/// last channel. Beyond five, scroll instead of squeezing the controls.
enum AudioChannelLayout {
    static let gutter = AOMSpace.x2
    static let minimum: CGFloat = 116
    static let preferred: CGFloat = 124
    static let minimumBankWidth = 3 * minimum + 4 * gutter

    static func stripWidth(available: CGFloat, count: Int) -> CGFloat {
        guard available > 0, available.isFinite, count > 0 else { return preferred }
        let columns = CGFloat(min(count, 5))
        let fit = ((available - (columns + 1) * gutter) / columns).rounded(.down)
        return min(preferred, max(minimum, fit))
    }
}

/// One app as a mixer channel: its name and where its sound goes, a vertical
/// fader on AOM's volume scale (the lower 60 % up to 100 %, the rest
/// Overdrive to 400 %, with the 100 % line at the same height on every
/// strip), its live peak beside the track, the figure, and Mute.
struct AudioChannelStrip: View {
    let width: CGFloat
    /// 7.34 (review): short enough that the strips' Mute buttons show at the
    /// window's smallest size without scrolling.
    static let faderHeight: CGFloat = 120

    @EnvironmentObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    private var presentation: AudioMixPresentation {
        outputs.presentation(for: app, enabled: service.soundEnabled, airPlayEffects: service.airPlayProcessingEnabled)
    }
    let app: AppAudioState
    let isSelected: Bool
    let inspectorShown: Bool
    let showsMeters: Bool
    @State private var showsEffects = false
    let onSelect: () -> Void
    @State private var volume: Double

    init(app: AppAudioState, isSelected: Bool, inspectorShown: Bool, showsMeters: Bool, width: CGFloat,
         onSelect: @escaping () -> Void) {
        self.width = width
        self.app = app
        self.isSelected = isSelected
        self.inspectorShown = inspectorShown
        self.showsMeters = showsMeters
        self.onSelect = onSelect
        _volume = State(initialValue: Double(min(max(app.gain, 0), 1)) * Double(app.overdrive))
    }

    private var combined: Double { Double(min(max(app.gain, 0), 1)) * Double(app.overdrive) }

    var body: some View {
        let display = presentation
        VStack(spacing: AOMSpace.x2) {
            VStack(spacing: AOMSpace.x1) {
                Button(action: onSelect) {
                    HStack(spacing: AOMSpace.x1) {
                        AudioIdentityIcon(app: app, size: AOMIcon.launcherTile)
                        Text(app.name)
                            .font(AOMFont.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, minHeight: AOMIcon.hitArea)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Select \(app.name)")
                .accessibilityLabel("Select \(app.name)")
                .accessibilityAddTraits(.aomSelected(isSelected))
                AudioAppRouteMenu(app: app, compact: true)
                    .frame(maxWidth: .infinity)
                if service.soundEnabled {
                    AudioAppStatusLabel(app: app, mix: display,
                                        timedMute: display.activeMuteEnd(muted: app.muted, deadline: service.timedMuteEnds[app.bundleID]) != nil)
                }
            }
            AudioChannelFader(volume: Binding(get: { volume }, set: { newValue in
                                  guard service.soundEnabled, presentation.canEdit else { return }
                                  volume = AOMVolumeScale.stored(newValue)
                                  _ = service.setVolume(newValue, bundleID: app.bundleID)
                              }),
                              muted: app.muted, presentation: display,
                              reading: showsMeters && display.showsMeter ? service.meters.reading(for: app) : nil,
                              previewLevel: PresetManager.isUIPreview && app.isPlaying ? 0.62 : nil,
                              name: app.name)
                .frame(height: Self.faderHeight)
                .disabled(!display.canEdit)
            VStack(spacing: 0) {
                Text("\(AOMVolumeScale.percent(volume))%")
                    .font(AOMFont.metricLarge)
                    .foregroundStyle(display.effectMode != .applied || app.muted ? AOMColor.textGuide : AOMColor.text)
                    .contentTransition(.numericText())
                Text(display.showsBoost(volume) ? "Boost \(AOMVolumeScale.decibels(volume))" : AOMVolumeScale.decibels(volume))
                    .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
            }
            .accessibilityElement(children: .combine)
            .help(display.effectMode == .applied ? "" : "Stored volume, not currently applied")
            HStack(spacing: AOMSpace.x1) {
                Button(app.muted ? "Unmute" : "Mute") { _ = service.toggleMute(bundleID: app.bundleID) }
                    .controlSize(.regular)
                    .disabled(!display.canEdit)
                    .accessibilityLabel(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
                if !inspectorShown {
                    Button {
                        onSelect()
                        showsEffects = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(!display.canInspect)
                    .help("Effects for \(app.name)")
                    .accessibilityLabel("Effects for \(app.name)")
                    .aomPopover(isPresented: $showsEffects) {
                        VStack(alignment: .leading, spacing: AOMSpace.x2) {
                            Text(app.name).font(AOMFont.headline).lineLimit(1)
                            ApplicationAudioEffects(app: app, stacked: true)
                        }
                        .padding(AOMSpace.x3)
                        .frame(width: AOMSize.inspectorIdeal + AOMSpace.x3 * 2)
                    }
                }
            }
        }
        .padding(.vertical, AOMSpace.x3)
        .padding(.horizontal, AOMSpace.x1)
        .frame(width: width)
        .aomObjectCard(selected: isSelected)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onSelect() })
        .saturation(service.soundEnabled ? 1 : 0)
        .onChange(of: app.gain) { _, _ in volume = combined }
        .onChange(of: app.overdrive) { _, _ in volume = combined }
        .onChange(of: service.soundEnabled) { _, _ in volume = combined }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(app.name)
        .accessibilityAddTraits(.aomSelected(isSelected))
    }
}

/// A vertical fader that follows the pointer (drag anywhere on the strip's
/// track), with the 100 % line, a single accent fill,
/// and the same keyboard and VoiceOver steps as the table.
private struct AudioChannelFader: View {
    @FocusState private var faderFocused: Bool
    @State private var dragStart: Double?
    @Binding var volume: Double
    let muted: Bool
    let presentation: AudioMixPresentation
    let reading: AppAudioMeters.Reading?
    let previewLevel: Double?
    let name: String
    @Environment(\.isEnabled) private var isEnabled

    private var fill: Color {
        muted || !presentation.canEdit || presentation.effectMode != .applied ? AOMColor.textSecondary : AOMColor.accent
    }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let position = CGFloat(AOMVolumeScale.position(for: volume))
            ZStack(alignment: .top) {
                Capsule().fill(AOMColor.track).frame(width: 6, height: height)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Capsule().fill(fill).frame(width: 6, height: max(0, height * position))
                }
                .frame(height: height)
                // Calibrate the track with actual gain steps, including the
                // overdrive region. The meter beside it still shows signal.
                ForEach([0.0, 0.5, 1.0, 2.0, 4.0], id: \.self) { mark in
                    let y = height * CGFloat(1 - AOMVolumeScale.position(for: AOMVolumeScale.gain(shown: mark)))
                    HStack(spacing: AOMSpace.x1) {
                        Text("\(Int(mark * 100))")
                            .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                        Rectangle().fill(AOMColor.strongLine).frame(width: 5, height: 1)
                    }
                    .frame(width: 32, height: 14, alignment: .trailing)
                    .offset(x: -32, y: min(max(0, y - 7), height - 14))
                    .accessibilityHidden(true)
                }
                // 100 %: 60 % up the track, on every strip.
                Rectangle()
                    .fill(AOMColor.textSecondary.opacity(0.6))
                    .frame(width: 24, height: 1)
                    .offset(y: height * 0.4)
                if let reading {
                    AudioChannelMeter(reading: reading, previewLevel: previewLevel, height: height)
                        .offset(x: 24)
                }
                // The knob always shows, greyed where it can't be moved (N013).
                Capsule()
                    .fill(isEnabled ? Color.white : AOMColor.textTertiary)
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
                    .shadow(color: .black.opacity(isEnabled ? 0.2 : 0), radius: 1.5, y: 1)
                    .frame(width: 28, height: 12)
                    .offset(y: min(max(0, height * (1 - position) - 6), max(0, height - 12)))
            }
            .frame(width: proxy.size.width, height: height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard isEnabled, height > 0 else { return }
                let start = dragStart ?? volume
                dragStart = start
                volume = AOMVolumeScale.dragged(from: start, to: Double(1 - drag.location.y / height))
            }.onEnded { _ in dragStart = nil })
        }
        // 7.35 (review): the keyboard moves it too — Tab to the fader, then
        // ↑/↓ (as VoiceOver's increment), Home/End to 0 and 100 %. 7.69: the
        // steps are the table's — 1 % up to 100 %, then 5 %.
        .focusable(isEnabled)
        // 7.46: AOM's ring, keyboard-only — a click no longer draws the system ring.
        .focusEffectDisabled()
        .focused($faderFocused)
        .aomFocusRing(faderFocused, radius: AOMRadius.well)
        .onKeyPress(.upArrow) { step(up: true) }
        .onKeyPress(.downArrow) { step(up: false) }
        .onKeyPress(.home) { guard isEnabled else { return .ignored }; volume = 0; return .handled }
        .onKeyPress(.end) { guard isEnabled else { return .ignored }; volume = 1; return .handled }
        .accessibilityElement()
        .help(presentation.canEdit ? "↑ and ↓ change volume by 1% up to 100%, then by 5%. Home sets 0%, End sets 100%." :
              "Saved volume. Enable mixing to adjust it.")
        .accessibilityLabel("Volume for \(name)")
        .accessibilityValue(presentation.volumeValue("\(AOMVolumeScale.percent(volume))%, \(AOMVolumeScale.decibels(volume))"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: _ = step(up: true)
            case .decrement: _ = step(up: false)
            @unknown default: break
            }
        }
    }

    private func step(up: Bool) -> KeyPress.Result {
        guard isEnabled else { return .ignored }
        volume = AOMVolumeScale.stepped(volume, up: up)
        return .handled
    }
}

/// A channel's live peak as a thin bar beside its fader track: the signal,
/// not the volume setting; accent for signal and warning near clipping.
private struct AudioChannelMeter: View {
    @ObservedObject var reading: AppAudioMeters.Reading
    let previewLevel: Double?
    let height: CGFloat

    var body: some View {
        let level = CGFloat(min(max(previewLevel ?? Double(reading.level), 0), 1))
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Capsule()
                .fill(level >= 0.92 ? AOMColor.warning : AOMColor.accent)
                .frame(width: 5, height: height * level)
        }
        .frame(width: 5, height: height)
        .background(AOMColor.track, in: Capsule())
        .overlay(alignment: .bottom) {
            AudioPeakMarker(level: Double(level), length: height, vertical: true)
                .id(ObjectIdentifier(reading))
        }
        .opacity(0.9)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}


/// Both meter orientations hold the most recent peak for 1.2 seconds from
/// the first falling sample. A lower sample cannot move the deadline.
struct AudioPeakHold {
    static let duration: TimeInterval = 1.2
    private(set) var peak = 0.0
    private(set) var deadline: TimeInterval?
    private var latest = 0.0

    mutating func accept(_ sample: Double, at now: TimeInterval) {
        latest = sample.isFinite ? min(1, max(0, sample)) : 0
        if latest >= peak || (deadline.map { now >= $0 } ?? false) {
            peak = latest
            deadline = nil
        } else if deadline == nil {
            deadline = now + Self.duration
        }
    }

    mutating func release(_ ticket: TimeInterval) {
        guard deadline == ticket else { return }
        peak = latest
        deadline = nil
    }
}

/// A single cancellable delay per falling peak. No timer or extra audio
/// polling, including when the meter stays silent or the page is hidden.
struct AudioPeakMarker: View {
    let level: Double
    let length: CGFloat
    let vertical: Bool
    @State private var hold = AudioPeakHold()

    var body: some View {
        let offset = max(0, (length - 2) * CGFloat(hold.peak))
        Rectangle()
            .fill(hold.peak >= 0.92 ? AOMColor.warning : AOMColor.accent)
            .frame(width: vertical ? 7 : 2, height: vertical ? 2 : 6)
            .opacity(hold.deadline != nil && length >= 2 ? 1 : 0)
            .offset(x: vertical ? 0 : offset, y: vertical ? -offset : 0)
            .onChange(of: level, initial: true) { _, sample in
                hold.accept(sample, at: ProcessInfo.processInfo.systemUptime)
            }
            .aomVisibleTask(id: hold.deadline) {
                guard let ticket = hold.deadline else { return }
                let seconds = max(0, ticket - ProcessInfo.processInfo.systemUptime)
                do {
                    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    try Task.checkCancellation()
                    hold.release(ticket)
                } catch { /* Another peak or a hidden meter superseded this marker. */ }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
