import AOMCore
import AVFoundation
import SwiftUI

// Controls of the step forms that read something from macOS. 9.2 (re-review
// 13-14, 14-16): the forms asked for it each time they were drawn, which is at
// every letter and every value a slider passes.

/// An audio device a step names. The list is read when it appears and again
/// when AOM comes to the front.
struct ActionDevicePicker: View {
    let title: String
    /// The choice that names no device.
    let none: String
    var isInput = false
    @Binding var uid: String
    @State private var devices: [AudioOutputDevice]?

    var body: some View {
        AOMPopUp(title, selection: $uid) {
            Text(none).tag("")
            ForEach(devices ?? []) { Text($0.name).tag($0.uid) }
            if !uid.isEmpty, devices?.contains(where: { $0.uid == uid }) != true {
                Text(devices == nil ? "Reading…" : "Not connected").tag(uid)
            }
        }
        .task { await read() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await read() } }
    }

    private func read() async {
        let isInput = isInput
        devices = await Task.detached(priority: .userInitiated) {
            isInput ? AudioOutputService.inputDevices() : AudioOutputService.devices()
        }.value
    }
}

/// The voice a step speaks with.
struct ActionVoicePicker: View {
    @Binding var voiceID: String
    @State private var voices: [Voice]?

    struct Voice: Identifiable, Equatable, Sendable { let id, title: String }

    var body: some View {
        AOMPopUp("Voice", selection: $voiceID) {
            Text("System default").tag("")
            ForEach(voices ?? []) { Text($0.title).tag($0.id) }
            if !voiceID.isEmpty, voices?.contains(where: { $0.id == voiceID }) != true {
                Text(voices == nil ? "Reading…" : "Not installed").tag(voiceID)
            }
        }
        .task {
            voices = await Task.detached(priority: .userInitiated) {
                AVSpeechSynthesisVoice.speechVoices().sorted { $0.name < $1.name }
                    .map { Voice(id: $0.identifier, title: "\($0.name) (\($0.language))") }
            }.value
        }
    }
}

/// Whether the system shortcut a step presses is on. It is switched in System
/// Settings, so coming back from there asks again.
struct ActionHotKeyStatus: View {
    let id: Int?
    @State private var isOn: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if let isOn {
                AOMEditorNote(isOn ? "The system shortcut for this is on." : "The system shortcut for this is OFF, so this step will do nothing.",
                              tone: isOn ? .success : .warning)
                if !isOn {
                    Button("Open Keyboard Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                    }.controlSize(.small).help("Turn on the shortcut under Keyboard Shortcuts › Mission Control")
                }
            }
            AOMEditorNote("AOM presses the shortcut you set in System Settings › Keyboard › Keyboard Shortcuts › Mission Control, so it has to be enabled there.")
        }
        .task(id: id) { read() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in read() }
    }

    private func read() {
        let now = id.flatMap { SymbolicHotKeys.hotKey(id: $0, in: SymbolicHotKeys.load()) }?.isEnabled
        if isOn != now { isOn = now }
    }
}

/// A slider of a step and its value in words. While it is held only the words
/// follow; the step is saved when it is let go.
struct ActionSlider: View {
    let title: String
    let saved: Double
    let range: ClosedRange<Double>
    let step: Double
    var ends: (low: String, high: String)?
    let words: (Double) -> String
    let save: (Double) -> Void
    @State private var isHeld = false
    @State private var held: Double?

    var body: some View {
        // The arrow keys and VoiceOver move it without holding it.
        let value = Binding(get: { held ?? saved }, set: { new in if isHeld { held = new } else { save(new) } })
        if let ends {
            Slider(value: value, in: range, step: step) { Text(title) } minimumValueLabel: { Text(ends.low) } maximumValueLabel: { Text(ends.high) }
                onEditingChanged: { hold($0) }
        } else {
            Slider(value: value, in: range, step: step) { Text(title) } onEditingChanged: { hold($0) }
        }
        Text(words(held ?? saved)).font(AOMFont.callout.monospacedDigit())
    }

    private func hold(_ isHeld: Bool) {
        self.isHeld = isHeld
        guard !isHeld, let held else { return }
        self.held = nil
        if held != saved { save(held) }
    }
}
