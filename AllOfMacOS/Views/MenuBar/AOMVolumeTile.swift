import AOMCore
import SwiftUI

/// The Volume tile at any size. It follows the output on its own, so a turn
/// of the volume draws this tile and not the whole Tools page (9.2).
struct AOMVolumeTileHost: View {
    let spec: AOMTileSpec
    let editing: Bool
    let resize: () -> Void
    let remove: () -> Void
    let actions: () -> [AOMBarAction]
    @ObservedObject private var output = AOMOutputLevel.shared

    var body: some View {
        AOMTileView(spec: spec, state: Self.state(output.reading), editing: editing, resize: resize, remove: remove, actions: actions)
            .aomTileReads("Volume tile") { _ in output.follow() } end: { _ in output.leave() }
    }

    /// The round key's name, figure and press: Mute.
    static func state(_ reading: AudioOutputReadback) -> AOMTileState {
        let muted = reading.muted == true
        let figure = reading.percent.map { "\(Int($0.rounded()))%" } ?? "On the device"
        let device = AOMOutputLevel.shared.device
        return AOMTileState(title: "Volume", subtitle: muted ? "Muted" : figure,
                            symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", isOn: nil, value: muted ? "Muted" : figure,
                            run: { AudioOutputService.shared.toggleOutputMute(expected: device) { _ in AOMOutputLevel.shared.read() } })
    }
}

/// The Mac's volume on the Tools page, for whoever adds it (9.0-q; N013, how
/// SoundSource draws its own): Mute is a button beside the slider and never
/// under its knob, and the knob and the figure always show.
struct AOMVolumeTile: View {
    /// The 2×2 tile names the output too.
    let large: Bool
    @ObservedObject private var output = AOMOutputLevel.shared
    @State private var level = 0.0
    @State private var dragging = false
    /// The output the hand began on: another that comes meanwhile isn't touched.
    @State private var held: AudioOutputDevice?

    private var device: AudioOutputDevice? { output.device }
    private var reading: AudioOutputReadback { output.reading }
    private var muted: Bool { reading.muted == true }

    /// The figure stays while the sound is off.
    private var figure: String {
        guard reading.percent != nil else { return reading.label }
        return (muted ? "Muted · " : "") + "\(Int(level.rounded()))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
                Text("Volume").aomText(AOMFont.headline.weight(.semibold), AOMColor.text)
                Spacer(minLength: 0)
                Text(figure).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).accessibilityHidden(true)
            }
            .lineLimit(1)
            if large {
                Text(device?.name ?? "No output")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .lineLimit(2).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            HStack(spacing: AOMSpace.x2) {
                Button(action: toggleMute) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(muted ? AOMColor.dangerText : AOMColor.textGuide)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(reading.muted == nil)
                .help(muted ? "Unmute \(device?.name ?? "output")" : "Mute \(device?.name ?? "output")")
                .accessibilityLabel(muted ? "Unmute output" : "Mute output")
                Slider(value: Binding(get: { level }, set: set), in: 0...100) { editing in
                    dragging = editing
                    held = editing ? device : nil
                    if !editing { output.read(); follow() }
                }
                .controlSize(.small)
                .disabled(!reading.adjustable)
                .help(reading.adjustable || device == nil ? "" : "Set volume on the device.")
                .accessibilityLabel("Output volume")
                .accessibilityValue(figure)
            }
        }
        .padding(AOMSpace.x3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: large ? .topLeading : .leading)
        .aomPanelTile()
        .help(device?.name ?? "No output")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Volume")
        .onAppear(perform: follow)
        .onChange(of: reading) { _, _ in follow() }
    }

    /// The knob goes where the output is, unless a hand is on it.
    private func follow() {
        if !dragging { level = reading.percent ?? 0 }
    }

    private func set(_ value: Double) {
        level = value
        guard !PresetManager.isUIPreview, let device = held ?? device, device.uid == self.device?.uid else { return }
        AudioOutputService.shared.setVolume(percent: value, expected: device) { done in
            guard !done else { return }
            output.read()
            follow()
        }
    }

    private func toggleMute() {
        guard !PresetManager.isUIPreview, let device else { return }
        AudioOutputService.shared.toggleOutputMute(expected: device) { _ in output.read() }
    }
}
