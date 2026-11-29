import AppKit
import Carbon
import SwiftUI

// 7.27: the SwiftUI views of MacroRecorder.swift, moved out of Services/ so the
// service code holds no UI.

/// The floating bar while a recording runs: what has been captured, Stop.
struct MacroRecordingBar: View {
    @ObservedObject var recorder: MacroRecorder

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: "record.circle.fill").foregroundStyle(AOMColor.dangerText)
                .symbolEffect(.pulse, options: .repeating)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Recording").font(AOMFont.headline)
                Text(MacroRecording.summary(MacroRecording.steps(recorder.events)) + " · Esc to stop")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary).monospacedDigit()
            }
            Spacer(minLength: AOMSpace.x2)
            Button("Stop") { recorder.stop() }.aomGlassButton(prominent: true).controlSize(.small)
            Button { recorder.cancel() } label: { Image(systemName: "xmark") }
                .aomGlassButton().controlSize(.small).help("Discard the recording")
                .accessibilityLabel("Discard recording")
        }
        .padding(.horizontal, AOMSpace.x4)
        .padding(.vertical, AOMSpace.x3)
        .frame(width: 320)
        .aomFloatingSurface(.hud, radius: AOMRadius.hud)
    }
}
