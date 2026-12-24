import AOMCore
import SwiftUI

/// Settings › General › "Keep Korean file names whole".
struct WholeFileNamesRow: View {
    static let title = "Keep Korean file names whole"
    static let detail = "New files on the Desktop, in Documents and Downloads; also under Services in Finder"

    @State private var isOn = EverydaySettings.wholeNames

    var body: some View {
        HubRowShell(icon: "character.book.closed", tint: .teal, title: Self.title, subtitle: Self.detail, onLabelTap: { isOn.toggle() }) {
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(AOMRowSwitchStyle()).accessibilityLabel(Self.title)
        }
        .onChange(of: isOn) { _, value in
            EverydaySettings.wholeNames = value
            guard !PresetManager.isUIPreview else { return }
            WholeNameKeeper.shared.apply()
            if value { WholeNameKeeper.shared.askForFolders() }
        }
    }
}
