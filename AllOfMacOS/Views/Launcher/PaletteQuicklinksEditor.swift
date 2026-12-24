import AOMCore
import AppKit
import SwiftUI

// MARK: - Quicklinks editor

/// "Edit Quicklinks…": the keyword, name and URL template of each link,
/// edited on a copy and saved with Done.
struct PaletteQuicklinksEditor: View {
    @ObservedObject var store: PaletteQuicklinkStore
    @Environment(\.dismiss) var dismiss
    @State var draft: [PaletteQuicklink] = []
    @State private var loaded = false
    /// The quicklink just added, to bring it into view.
    @State private var added: UUID?
    @FocusState private var typesKeyword: UUID?

    var problems: [UUID: PaletteQuicklinks.Problem] {
        var result: [UUID: PaletteQuicklinks.Problem] = [:]
        for link in draft {
            if let problem = PaletteQuicklinks.validationProblem(link, among: draft) { result[link.id] = problem }
        }
        return result
    }

    var body: some View {
        let issues = problems
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text("Quicklinks").font(AOMFont.title)
                Text("Type a keyword, a space and a search in ⌘K: “g swift tips” searches Google. {query} marks where the search goes.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(AOMSpace.x5)

            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                Text("On").frame(width: QuicklinkColumns.toggle, alignment: .leading)
                Text("Keyword").frame(width: QuicklinkColumns.keyword, alignment: .leading)
                Text("Name").frame(width: QuicklinkColumns.name, alignment: .leading)
                Text("URL").frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: AOMIcon.row, height: 0)
            }
            .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x5)
            .padding(.vertical, AOMSpace.x2)
            .accessibilityHidden(true)

            ScrollViewReader { list in ScrollView { AOMOverlayScrollers {
                VStack(spacing: AOMSpace.x1) {
                    ForEach($draft) { $link in
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            HStack(spacing: AOMSpace.x2) {
                                Toggle("Use \(link.name)", isOn: $link.isEnabled)
                                    .labelsHidden()
                                    .frame(width: QuicklinkColumns.toggle, alignment: .leading)
                                TextField("Keyword", text: $link.keyword)
                                    .focused($typesKeyword, equals: link.id)
                                    .frame(width: QuicklinkColumns.keyword)
                                    .accessibilityLabel("Keyword for \(link.name)")
                                TextField("Name", text: $link.name)
                                    .frame(width: QuicklinkColumns.name)
                                TextField("https://example.com/search?q={query}", text: $link.template)
                                    .font(AOMFont.mono)
                                    .accessibilityLabel("URL for \(link.name)")
                                AOMIconButton("minus.circle", label: "Remove \(link.name)") {
                                    draft.removeAll { $0.id == link.id }
                                }
                            }
                            if let problem = issues[link.id] {
                                Label(PaletteQuicklinks.message(for: problem), systemImage: "exclamationmark.triangle.fill")
                                    .aomText(AOMFont.caption, AOMColor.warningText)
                                    .padding(.leading, QuicklinkColumns.toggle + AOMSpace.x2)
                            }
                        }
                        .id(link.id)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, AOMSpace.x5)
                .padding(.bottom, AOMSpace.x3)
            }}
            // 9.3.1: a new one was added below what the list shows, so with a
            // dozen of them Add Quicklink seemed to do nothing.
            .onChange(of: added) { _, id in
                guard let id else { return }
                list.scrollTo(id, anchor: .bottom)
                typesKeyword = id
            }}

            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                Button("Add Quicklink") {
                    let link = PaletteQuicklink(keyword: "", name: "", template: "https://")
                    draft.append(link)
                    added = link.id
                }
                Button("Restore Defaults") { draft = PaletteQuicklinks.defaults }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Done") {
                    store.replace(with: draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .aomPrimaryButton()
                .disabled(!issues.isEmpty)
            }
            .padding(AOMSpace.x4)
        }
        .frame(width: 760, height: 520)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = store.links
        }
    }
}

private enum QuicklinkColumns {
    static let toggle: CGFloat = 36
    static let keyword: CGFloat = 80
    static let name: CGFloat = 150
}
