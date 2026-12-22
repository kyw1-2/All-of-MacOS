import AOMCore
import SwiftUI

/// The Mac's volume on the Tools page, for whoever adds it (9.0-q; N013, how
/// SoundSource draws its own): Mute is a button beside the slider and never
/// under its knob, and the knob and the figure always show. Read every two
/// seconds while it is on screen.
struct AOMVolumeTile: View {
    /// The 2×2 tile names the output too.
    let large: Bool
    @State private var device: AudioOutputDevice?
    @State private var reading = AudioOutputReadback()
    @State private var level = 0.0
    @State private var dragging = false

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
                    if !editing { read() }
                }
                .controlSize(.small)
                .disabled(!reading.adjustable)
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
        .task {
            while !Task.isCancelled {
                if !dragging { read() }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func read() {
        if PresetManager.isUIPreview {
            device = AudioOutputDevice(id: 0, uid: "preview", name: "MacBook Pro Speakers")
            reading = AudioOutputReadback(level: 0.58, mute: false, writable: true)
        } else {
            let current = AudioOutputService.currentDeviceID()
            device = AudioOutputService.devices().first { $0.id == current }
            reading = device.flatMap(AudioOutputReadback.measured) ?? AudioOutputReadback()
        }
        level = reading.percent ?? 0
    }

    private func set(_ value: Double) {
        level = value
        guard !PresetManager.isUIPreview, let device else { return }
        AudioOutputService.shared.setVolume(percent: value, expected: device) { done in if !done { read() } }
    }

    private func toggleMute() {
        guard !PresetManager.isUIPreview, let device else { return }
        AudioOutputService.shared.toggleOutputMute(expected: device) { _ in read() }
    }
}
