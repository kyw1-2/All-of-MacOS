import AOMCore
import AppKit
import SwiftUI

/// 8.17 (utility spec v2, U02): an item's own note and tags, under its
/// preview on the Clipboard page. The item's content never changes.
struct ClipNotesTagsEditor: View {
    @ObservedObject var store: ClipboardStore
    let entry: ClipboardEntry

    @State private var noteDraft = ""
    @State private var editingNote = false
    @State private var tagInput = ""
    @FocusState private var noteFocused: Bool
    @FocusState private var tagFocused: Bool

    private var suggestions: [String] {
        guard tagFocused else { return [] }
        let have = Set(entry.tagList.map(ClipboardTags.key))
        return ClipboardTags.suggestions(for: tagInput, from: store.tagCounts).filter { !have.contains(ClipboardTags.key($0)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if !editingNote && !entry.hasNote && entry.tagList.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: AOMSpace.x2) { tagsRow; noteArea }
                    VStack(alignment: .leading, spacing: AOMSpace.x2) { tagsRow; noteArea }
                }
            } else {
                tagsRow
                noteArea
            }
        }
        .onChange(of: entry.id) { _, _ in editingNote = false; tagInput = "" }
        .onDisappear(perform: keepNote)
    }

    private var tagsRow: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "tag").foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                TextField("Add tag", text: $tagInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 120, idealWidth: 140, maxWidth: entry.tagList.isEmpty ? .infinity : 160)
                    .focused($tagFocused)
                    .onSubmit { addTyped() }
                    .help("Type a tag and press Return. Commas add several; # is optional.")
                ScrollView(.horizontal) {
                    HStack(spacing: AOMSpace.x1) {
                        ForEach(entry.tagList, id: \.self) { tag in
                            HStack(spacing: AOMSpace.x1) {
                                Text(tag).font(AOMFont.callout.weight(.medium))
                                Button { remove(tag) } label: { Image(systemName: "xmark").font(AOMFont.badge).frame(width: AOMSpace.x6, height: AOMSpace.x6).contentShape(Rectangle()) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove tag \(tag)")
                            }
                            .padding(.horizontal, AOMSpace.x2 + AOMSpace.x0_5).padding(.vertical, AOMSpace.x1)
                            .background(AOMColor.sunken, in: Capsule())
                        }
                    }
                }
                .scrollIndicators(.never)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(ClipboardTags.accessibilityLabel(entry.tagList))
            }
            if !suggestions.isEmpty {
                HStack(spacing: AOMSpace.x1) {
                    Text("Used before:").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    ForEach(suggestions.prefix(6), id: \.self) { tag in
                        Button(tag) {
                            add([tag])
                            tagInput = ""
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    @ViewBuilder private var noteArea: some View {
        if editingNote {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                TextEditor(text: $noteDraft)
                    .font(AOMFont.body)
                    .frame(minHeight: 60, maxHeight: 140)
                    .focused($noteFocused)
                    // The editor has to be there before it can take the keys.
                    .task {
                        await Task.yield()
                        noteFocused = true
                    }
                    .aomListWell()
                    .accessibilityLabel("Note")
                HStack {
                    let over = noteDraft.count - ClipboardTags.noteLimit
                    Text(over > 0 ? "Too long by \(over.formatted()): the end is left out" : "\(noteDraft.count) of \(ClipboardTags.noteLimit) characters")
                        .font(AOMFont.caption.monospacedDigit())
                        .foregroundStyle(over > 0 ? AOMColor.warningText : AOMColor.textGuide)
                    Spacer()
                    Button("Cancel") { editingNote = false }
                    Button("Save Note") {
                        store.setNote(entryID: entry.id, note: noteDraft)
                        editingNote = false
                    }
                    .aomPrimaryButton()
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Save the note (⌘↩)")
                }
                .controlSize(.small)
            }
        } else if let note = entry.note, entry.hasNote {
            HStack(alignment: .top, spacing: AOMSpace.x2) {
                Image(systemName: "note.text").foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                Text(note).font(AOMFont.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Note: \(note)")
                Spacer(minLength: AOMSpace.x2)
                Button("Edit") { beginNote(note) }.controlSize(.small)
            }
        } else {
            Button("Add Note", systemImage: "note.text.badge.plus") { beginNote("") }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Why you kept it: a note you can search with note:")
        }
    }

    private func beginNote(_ text: String) {
        noteDraft = text
        editingNote = true
    }

    /// 9.3.1: a note being typed is kept when another item takes the place of
    /// this one, as a title is. It was dropped without a word, also when a new
    /// copy came to the top of the list while nothing was selected.
    private func keepNote() {
        guard editingNote, !noteDraft.aomIsBlank, noteDraft != entry.note else { return }
        editingNote = false
        store.setNote(entryID: entry.id, note: noteDraft)
    }

    private func addTyped() {
        add(ClipboardTags.parse(tagInput))
        tagInput = ""
    }

    private func add(_ tags: [String]) {
        guard !tags.isEmpty else { return }
        store.setTags(entryID: entry.id, tags: ClipboardTags.merge(entry.tagList, adding: tags))
    }

    private func remove(_ tag: String) {
        store.setTags(entryID: entry.id, tags: entry.tagList.filter { !ClipboardTags.same($0, tag) })
    }
}

/// The Clipboard page's Tags menu: every tag with its count; choosing one
/// searches for it. Rename and Delete change every item and can be undone.
struct ClipTagsMenu: View {
    @ObservedObject var store: ClipboardStore
    let search: (String) -> Void
    let toast: AOMToastModel

    var body: some View {
        let counts = store.tagCounts
        Menu {
            if counts.isEmpty {
                Text("No tags yet. Add one under an item's preview.")
            } else {
                Section("Show Items Tagged") {
                    ForEach(counts.prefix(30), id: \.tag) { entry in
                        Button("\(entry.tag) (\(entry.count))") { search(Self.query(for: entry.tag)) }
                    }
                }
                Divider()
                Menu("Rename Tag") {
                    ForEach(counts.prefix(30), id: \.tag) { entry in Button(entry.tag) { rename(entry.tag) } }
                }
                Menu("Delete Tag") {
                    ForEach(counts.prefix(30), id: \.tag) { entry in
                        Button(entry.tag, role: .destructive) { delete(entry.tag, count: entry.count) }
                    }
                }
            }
            Divider()
            Button("Items with a Note") { search("has:note") }
        } label: {
            Label("Tags", systemImage: "tag")
        }
    }

    static func query(for tag: String) -> String {
        tag.contains(" ") ? "tag:\"\(tag)\" " : "tag:\(tag) "
    }

    private func rename(_ tag: String) {
        let alert = NSAlert()
        alert.messageText = "Rename “\(tag)”"
        alert.informativeText = "Every item with this tag gets the new name. A name that already exists merges the two."
        let field = NSTextField(string: tag)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn,
              ClipboardTags.normalize(field.stringValue) != tag else { return }
        let snapshot = store.renameTag(tag, to: field.stringValue)
        guard !snapshot.isEmpty else { return }
        toast.show("Renamed “\(tag)” on \(snapshot.count) \(snapshot.count == 1 ? "item" : "items")", actionTitle: "Undo") {
            store.restoreTags(snapshot)
        }
    }

    private func delete(_ tag: String, count: Int) {
        let snapshot = store.removeTag(tag)
        guard !snapshot.isEmpty else { return }
        toast.show("Removed “\(tag)” from \(snapshot.count) \(snapshot.count == 1 ? "item" : "items"). The items stay.",
                   actionTitle: "Undo") { store.restoreTags(snapshot) }
    }
}
