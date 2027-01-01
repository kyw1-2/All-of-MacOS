import AOMCore
import SwiftUI

/// 9.16.0: "Hide Contents", for a shared screen. A switch the person turns on;
/// nothing turns it on by itself. While it is on, every list of copied items
/// says what each one is and how much there is of it, never what it says, and
/// each still copies and pastes as before. One item at a time can be shown.
@MainActor
enum ClipboardVeil {
    static func hides(_ entry: ClipboardEntry) -> Bool { ClipboardPreferences.shared.hides(entry.id) }

    /// What stands in for the name of a hidden one.
    nonisolated static func words(_ entry: ClipboardEntry) -> String {
        switch entry.kind {
        case .text: return "Hidden Text"
        case .link: return "Hidden Link"
        case .image: return "Hidden Image"
        case .color: return "Hidden Color"
        case .file: return entry.fileURLs.count == 1 ? "Hidden File" : "\(entry.fileURLs.count) Hidden Files"
        }
    }

    /// Its name, or what stands in for it.
    static func name(_ entry: ClipboardEntry) -> String { hides(entry) ? words(entry) : entry.title }
}

/// A hidden item where its contents would be. Its kind, and how to see it.
struct ClipboardVeilFace: View {
    let entry: ClipboardEntry
    /// The reading pane, which has room for the button.
    var large = false

    var body: some View {
        VStack(spacing: large ? AOMSpace.x3 : AOMSpace.x1) {
            Image(systemName: "eye.slash")
                .font(large ? AOMFont.title : AOMFont.section)
                .foregroundStyle(AOMColor.textSecondary)
                .accessibilityHidden(true)
            Text(ClipboardVeil.words(entry))
                .aomText(large ? AOMFont.headline : AOMFont.callout, large ? AOMColor.text : AOMColor.textGuide)
                .lineLimit(large ? nil : 1)
            if large {
                Text("It still copies and pastes. Showing it here shows only this one.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show This Item") { ClipboardPreferences.shared.show(entry.id) }
                    .buttonStyle(AOMSoftButtonStyle())
                    .controlSize(.regular)
            }
        }
        .padding(large ? AOMSpace.x6 : AOMSpace.x2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: large ? .contain : .combine)
    }
}

/// On or off, in words, wherever the history is listed.
struct ClipboardVeilSwitch: View {
    @ObservedObject private var preferences = ClipboardPreferences.shared

    var body: some View {
        Button { preferences.hidesContents.toggle() } label: {
            Label(preferences.hidesContents ? "Show Contents" : "Hide Contents",
                  systemImage: preferences.hidesContents ? "eye.slash.fill" : "eye")
        }
        .help(preferences.hidesContents
              ? "Contents are hidden in every clipboard list. Show them again."
              : "For a shared screen: lists say what each item is, not what it says. Copy and Paste work as before.")
        .accessibilityValue(preferences.hidesContents ? "Contents are hidden" : "Contents are shown")
    }
}

/// Over the lists while it is on: that it is, and the way back.
struct ClipboardVeilLine: View {
    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "eye.slash").foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
            Text("Contents are hidden in every clipboard list. ⌘Y shows the selected one.")
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: AOMSpace.x2)
            Button("Show Contents") { ClipboardPreferences.shared.hidesContents = false }
                .buttonStyle(AOMSoftButtonStyle())
                .controlSize(.regular)
                .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }
}
