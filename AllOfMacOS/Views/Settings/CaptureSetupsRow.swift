import AOMCore
import SwiftUI

/// The three setups at the top of Capture Options. A click lists the rows that
/// would change; nothing is set until Apply, and one click takes it back.
struct CaptureSetupsRow: View {
    @State private var asked: CaptureSetup?
    @State private var applied: (setup: CaptureSetup, before: [String: Any?])?

    var body: some View {
        AOMSection("Set Up For", detail: "Several recording settings at once. You see which before they change.") {
            HStack(spacing: AOMSpace.x2) {
                ForEach(CaptureSetup.allCases) { setup in button(setup) }
            }
            .padding(AOMSpace.x3)
            if let applied {
                AOMSettingRow("\(applied.setup.title) is set", detail: "\(applied.before.count) settings changed") {
                    Button("Put Back") {
                        SettingsChangeLog.shared.by(.you)
                        CaptureSetup.putBack(applied.before)
                        SettingsLive.apply()
                        self.applied = nil
                    }
                }
            }
        }
    }

    private func button(_ setup: CaptureSetup) -> some View {
        Button { asked = setup } label: {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Label(setup.title, systemImage: setup.symbol).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                Text(setup.detail).aomText(AOMFont.caption, AOMColor.textGuide)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .accessibilityLabel(setup.title)
        .accessibilityHint("Shows which settings change")
        .aomPopover(isPresented: Binding(get: { asked == setup }, set: { if !$0, asked == setup { asked = nil } }), arrowEdge: .bottom) {
            CaptureSetupPreview(setup: setup) {
                SettingsChangeLog.shared.by(.you)
                applied = (setup, setup.apply())
                SettingsLive.apply()
                asked = nil
            } cancel: { asked = nil }
        }
    }
}

/// What a setup changes, before it does.
struct CaptureSetupPreview: View {
    let setup: CaptureSetup
    let apply: () -> Void
    let cancel: () -> Void

    var body: some View {
        let changes = setup.changes()
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text(changes.isEmpty ? "\(setup.title) is set already"
                 : changes.count == 1 ? "\(setup.title) changes 1 setting" : "\(setup.title) changes \(changes.count) settings")
                .aomText(AOMFont.section, AOMColor.text)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: AOMSpace.x3, verticalSpacing: AOMSpace.x2) {
                ForEach(changes) { change in
                    GridRow {
                        Text(change.title).aomText(AOMFont.body, AOMColor.text)
                        Text(change.before).aomText(AOMFont.body, AOMColor.textGuide)
                        Image(systemName: "arrow.right").aomText(AOMFont.caption, AOMColor.textGuide).accessibilityLabel("becomes")
                        Text(change.after).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                    }
                }
            }
            HStack(spacing: AOMSpace.x2) {
                Spacer(minLength: 0)
                Button(changes.isEmpty ? "Done" : "Cancel", action: cancel).keyboardShortcut(.cancelAction)
                if !changes.isEmpty { Button("Apply", action: apply).keyboardShortcut(.defaultAction).aomPrimaryButton() }
            }
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: AOMFeatureSize.setupPreview, alignment: .leading)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.capturesetup", ["changes": changes.count])
#endif
    }
}
