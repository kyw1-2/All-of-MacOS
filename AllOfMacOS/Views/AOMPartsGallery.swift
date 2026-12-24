#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit
import SwiftUI

/// 9.3 (U3 to U8): the shared parts on one sheet (`--aom-preview-parts`), as
/// most of them stand in sheets and popovers no picture opens.
struct AOMPartsGallery: View {
    private struct Step: Identifiable { let id: Int; let name: String }
    private enum Column: Hashable, Sendable { case name, size }

    @State private var steps = ["Trim Spaces", "Title Case", "Remove Links"].enumerated().map { Step(id: $0.offset, name: $0.element) }
    @State private var sort = AOMColumnSort<Column>()
    @State private var app = "com.apple.Safari"
    @State private var noApp = ""
    @State private var apps = ["com.apple.finder", "com.apple.TextEdit", "com.example.gone"]
    @State private var text = "Hello {{var:name}}, {{var:gone}}"

    var body: some View {
        HStack(alignment: .top, spacing: AOMSpace.x5) {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                AOMSection("Order and Columns") {
                    AOMReorderStack(items: steps, name: \.name, move: { from, to in steps.insert(steps.remove(at: from), at: to) }) { step, _, handle in
                        HStack { handle; Text(step.name); Spacer() }.padding(.horizontal, AOMSpace.rowInset)
                    }
                    AOMSortHeader($sort, [.init(column: .name, title: "Name", fills: true), .init(column: .size, title: "Size", width: 80)])
                        .padding(.horizontal, AOMSpace.rowInset)
                }
                AOMNotice(.warning, "Two folders couldn't be read", detail: "They are on a disk that isn't connected.") { Button("Try Again") {} }
                AOMEmptyState.noResults(for: "invoice") {}
                    .frame(height: 180)
                HStack { Spacer(); AOMSaveButton(missing: [.init(message: "Type a name.")]) {} }
                AOMKeepCard(title: "Keep This Fan Setting?", symbol: "fanblades", line: { "The fans return to Auto in \($0) s" },
                            deadline: Date().addingTimeInterval(15), keep: {}, revert: {})
            }
            .frame(width: 430)
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                AOMSection("Apps and Values") {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        AOMAppField(none: "App in Front", bundleID: $app)
                        AOMAppField(none: "App in Front", bundleID: $noApp)
                        AOMAppsField("Keep the raw wheel in", empty: "No exceptions.", bundleIDs: $apps)
                        AOMValueField("Message", text: $text)
                            .environment(\.workflowValues, [.init(name: "name", from: "Step 1 · Ask For Input")])
                    }
                    .padding(AOMSpace.rowInset)
                }
                AOMSection("Shortcuts") {
                    AOMKeyOverlapsRow()
                    ForEach([AOMKey.capture(.history), .clip(.history), .clip(.pause)]) { key in
                        AOMSettingRow(key.title) { AOMKeyRecorder(key: key) }
                    }
                }
                AOMKeyHints(AOMKeyHint.running(isRecording: true, isPaused: false, stack: 3) { $0.keys ?? "⌃⌘V" }
                            + [.init(keys: "↩", title: "Paste"), .init(keys: "Space", title: "Quick Look")])
            }
            .frame(width: 430)
            AOMAppPicker(excluded: ["com.apple.Safari"], none: "Any App", picksSeveral: true) { _ in }
                .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous))
        }
        .padding(AOMSpace.x5)
        .background(AOMColor.canvas)
        .aomButtonDefaults()
    }
}
#endif
