import AOMCore
import AppKit
import SwiftUI

/// The apps where the bar never appears: icon, name and identifier per row,
/// Remove on each (undoable) and Add App….
struct TextActionsAppList: View {
    @Binding var bundleIDs: [String]
    @Environment(\.undoManager) private var undoManager
    @State private var filter = ""

    var body: some View {
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = bundleIDs.map { (id: $0, name: AOMAppDisplayName.name($0)) }
        let apps = needle.isEmpty ? all : HangulLayoutConverter.found(needle) { needle in
            all.filter { PaletteApplications.isCalled($0.name, id: $0.id, needle) }
        }
        if !bundleIDs.isEmpty || !needle.isEmpty {
            TextField("Filter excluded apps", text: $filter)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
        }
        if apps.isEmpty {
            AOMInlineEmpty(symbol: "hand.raised", message: needle.isEmpty ? "No apps excluded." : "No excluded apps match.")
        }
        ForEach(apps, id: \.id) { app in
            TextActionsAppRow(bundleID: app.id, name: app.name) { remove(app.id) }
        }
        AOMSettingRow("Exclude apps") {
            AOMAddAppButton(excluded: Set(bundleIDs)) { add($0) }
        }
    }

    private func add(_ ids: [String]) {
        let before = bundleIDs
        var seen = Set(before.map { $0.lowercased() })
        let added = ids.filter { seen.insert($0.lowercased()).inserted }
        guard !added.isEmpty else { return }
        AOMUndo.perform("Add App", undoManager: undoManager,
                        perform: { bundleIDs = before + added }, revert: { bundleIDs = before })
        filter = ""
    }

    private func remove(_ bundleID: String) {
        let before = bundleIDs
        AOMUndo.perform("Remove App", undoManager: undoManager,
                        perform: { bundleIDs = before.filter { $0 != bundleID } }, revert: { bundleIDs = before })
    }
}

/// One excluded app: its icon, name and identifier, and Remove. Laid out like
/// `AOMSettingRow` with a description, so the card reads as one list.
private struct TextActionsAppRow: View {
    let bundleID: String
    let name: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Group {
                if let icon = AppMetadataCache.shared.icon(for: bundleID) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app.dashed")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(AOMColor.textSecondary)
                }
            }
            .frame(width: AOMIcon.row, height: AOMIcon.row)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .aomText(AOMFont.body, AOMColor.text)
                    .lineLimit(1)
                Text(bundleID)
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: AOMSpace.x3)
            AOMIconButton("minus.circle", label: "Remove \(name)", action: remove)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowDetail)
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        .accessibilityElement(children: .contain)
    }
}
