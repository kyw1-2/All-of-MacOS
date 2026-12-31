import AOMCore
import AppKit
import SwiftUI

/// 8.17 (U08): Finder tags in Files. Chips over a pane's list filter it;
/// the inspector and the selection bar edit tags with Finder's own key, so
/// Finder, Spotlight and Folder Rules see the change at once.
enum FilesRecentTags {
    private static let key = "AOMFilesRecentTags"

    static var list: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func note(_ tags: [String]) {
        var list = self.list
        for tag in tags.reversed() {
            list.removeAll { FinderTags.same($0, tag) }
            list.insert(tag, at: 0)
        }
        UserDefaults.standard.set(Array(list.prefix(50)), forKey: key)
    }

    /// Finder's standard tags (coloured), then the ones used lately.
    static var known: [String] { FinderTags.standard.names + list }
}

/// A tag as Finder draws it: a dot in its colour (or an outline) and its name.
struct FinderTagChip: View {
    let tag: String
    var count: Int?
    var selected = false
    var partial = false
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            if let color = FinderTags.standard.color(of: tag) {
                Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8).accessibilityHidden(true)
            } else {
                Circle().strokeBorder(AOMColor.textGuide, lineWidth: 1).frame(width: 8, height: 8).accessibilityHidden(true)
            }
            Text(tag).font(AOMFont.callout).foregroundStyle(partial ? AOMColor.textGuide : AOMColor.text)
            if let count { Text("\(count)").font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide) }
            if let remove {
                Button(action: remove) {
                    // The whole end of the chip answers, not just the mark.
                    Image(systemName: "xmark").font(AOMFont.caption)
                        .frame(width: AOMIcon.row, height: AOMIcon.row).contentShape(Rectangle())
                        .padding(.vertical, -AOMSpace.x1).padding(.trailing, -AOMSpace.x1)
                }
                    .buttonStyle(LauncherChipPressStyle())
                    .accessibilityLabel("Remove tag \(tag)")
            }
        }
        .padding(.horizontal, AOMSpace.x2).padding(.vertical, 2)
        .background(selected ? AOMColor.selectionFill(active: true) : AOMColor.sunken, in: Capsule())
        .overlay { if partial { Capsule().strokeBorder(AOMColor.textGuide, style: StrokeStyle(lineWidth: 1, dash: [3])) } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(partial ? "\(tag), on some selected files" : tag)
    }
}

/// The chips over a pane's list: the folder's tags with their counts.
/// Clicking one shows only items with it; several chosen show items with any.
struct FilesTagFilterBar: View {
    @ObservedObject var model: FilesPaneModel

    var body: some View {
        let counts = model.tagCounts
        // 9.3.1: a chosen tag that nothing here has any more (its last file lost
        // it, or a workspace brought it) went with the bar, and the list stayed
        // empty with no way back.
        let gone = FinderTags.missing(model.tagFilter, among: counts)
        if !counts.isEmpty || !gone.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: AOMSpace.x1) {
                    ForEach(gone, id: \.self) { tag in
                        Button { model.toggleTagFilter(tag) } label: { FinderTagChip(tag: tag, count: 0, selected: true) }
                            .buttonStyle(LauncherChipPressStyle())
                            .accessibilityAddTraits(.isSelected)
                            .help("Nothing here is tagged “\(tag)” now. Click to show the other items again")
                    }
                    ForEach(counts.prefix(20), id: \.tag) { entry in
                        let on = model.tagFilter.contains { FinderTags.same($0, entry.tag) }
                        Button { model.toggleTagFilter(entry.tag) } label: {
                            FinderTagChip(tag: entry.tag, count: entry.count, selected: on)
                        }
                        .buttonStyle(LauncherChipPressStyle())
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .help(on ? "Show every item again" : "Show only items tagged “\(entry.tag)”")
                    }
                    if !model.tagFilter.isEmpty {
                        Button("Show All") { model.tagFilter = [] }.controlSize(.small)
                    }
                }
                .padding(.horizontal, AOMSpace.x3)
                .padding(.vertical, AOMSpace.x1)
            }
            .scrollIndicators(.never)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tags in this folder")
        }
    }
}

/// Edits the tags of one file or several. With several, tags every file has
/// are solid and tags only some have are dashed; adding or removing one
/// changes every file. Undo puts each file's own tags back.
struct FilesTagsEditor: View {
    let urls: [URL]
    var changed: () -> Void = {}

    @State private var lists: [[String]] = []
    @State private var input = ""
    @State private var result: String?
    @State private var undo: [URL: FinderTags.Change]?
    @State private var working = false

    var body: some View {
        let split = FinderTags.split(lists)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if urls.count > 1 {
                Text("\(urls.count) files").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            AOMFlowLayout(spacing: AOMSpace.x1, lineSpacing: AOMSpace.x1) {
                ForEach(split.common, id: \.self) { tag in
                    FinderTagChip(tag: tag, remove: { run(FinderTags.Edit(remove: [tag]), verb: "Untagged") })
                }
                ForEach(split.some, id: \.self) { tag in
                    Button { run(FinderTags.Edit(add: [tag]), verb: "Tagged") } label: { FinderTagChip(tag: tag, partial: true) }
                        .buttonStyle(LauncherChipPressStyle())
                        .help("On some of the files. Click to add it to all of them.")
                }
                if split.common.isEmpty && split.some.isEmpty {
                    Text("No tags").font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Tags")
            HStack {
                TextField("Add tag", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addTyped() }
                    .disabled(working)
                Button("Add") { addTyped() }.disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || working)
            }
            let suggestions = FinderTags.suggestions(for: input, known: FilesRecentTags.known, excluding: split.common)
            if !suggestions.isEmpty {
                AOMFlowLayout(spacing: AOMSpace.x1, lineSpacing: AOMSpace.x1) {
                    ForEach(suggestions, id: \.self) { tag in
                        Button { run(FinderTags.Edit(add: [tag]), verb: "Tagged") } label: { FinderTagChip(tag: tag) }
                            .buttonStyle(LauncherChipPressStyle())
                            .help("Add “\(tag)”")
                    }
                }
            }
            if let result {
                HStack(alignment: .firstTextBaseline) {
                    Text(result).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: AOMSpace.x2)
                    if let undo, !undo.isEmpty {
                        Button("Undo") { revert(undo) }.controlSize(.small)
                    }
                }
            }
        }
        .task(id: urls) { await reload() }
    }

    private func addTyped() {
        let tags = input.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        input = ""
        guard !tags.isEmpty else { return }
        run(FinderTags.Edit(add: tags), verb: "Tagged")
    }

    private func reload() async {
        let targets = urls
        lists = await Task.detached(priority: .userInitiated) { targets.map(FinderTags.read) }.value
    }

    private func run(_ edit: FinderTags.Edit, verb: String) {
        guard !PresetManager.isUIPreview, !FilesPageSamples.enabled, !working else { return }
        working = true
        let targets = urls
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { FinderTags.apply(edit, to: targets) }.value
            if !edit.add.isEmpty { FilesRecentTags.note(edit.add) }
            result = outcome.summary(verb: verb)
            undo = outcome.before
            working = false
            if !outcome.before.isEmpty || !outcome.failures.isEmpty {
                // Failures stay listed with their reasons; Undo there puts each file's own tags back.
                let before = outcome.before
                FilesActivityLog.shared.record(verb == "Tagged" ? "Added Finder Tags" : "Removed Finder Tags", tool: "Tags",
                                               files: Array(before.keys),
                                               failures: outcome.failures.map { FilesTransfer.Failure(url: $0.url, reason: $0.reason) },
                                               undo: before.isEmpty ? nil : { _ = FinderTags.restore(before) })
                changed()
            }
            await reload()
        }
    }

    private func revert(_ before: [URL: FinderTags.Change]) {
        working = true
        Task {
            let restored = await Task.detached(priority: .userInitiated) { FinderTags.restore(before) }.value
            result = restored == before.count ? "Put back the tags of \(restored) \(restored == 1 ? "file" : "files")"
                : "Put back \(restored) of \(before.count); the others have moved or can't be changed"
            undo = nil
            working = false
            changed()
            await reload()
        }
    }
}

/// The selection bar's Tags… button for several files.
struct FilesTagsButton: View {
    let urls: [URL]
    let changed: () -> Void
    @State private var showing = false

    var body: some View {
        Button("Tags…") { showing = true }
            .controlSize(.small)
            .disabled(urls.isEmpty)
            .help("See and change the Finder tags of the selected items")
            .accessibilityLabel("Edit tags of \(urls.count) selected")
            .aomPopover(isPresented: $showing, arrowEdge: .bottom) {
                FilesTagsEditor(urls: urls, changed: changed)
                    .padding(AOMSpace.x3)
                    .frame(width: 300)
            }
    }
}
