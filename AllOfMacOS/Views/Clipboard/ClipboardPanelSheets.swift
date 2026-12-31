import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import QuickLookUI

@MainActor
struct ClipboardEditorSheet: View {
    let request: ClipboardEditorRequest
    let store: ClipboardStore
    @Environment(\.dismiss) var dismiss
    @State var text = ""
    @State private var newBoardColor = "blue"
    @FocusState private var inputFocused: Bool
    private var missing: [AOMSaveButton.Missing] {
        if text.aomIsBlank { return [.init(message: request.isTextEditor ? "Type some text." : "Type a name.") { inputFocused = true }] }
        guard request.isTextEditor, text.utf8.count > ClipboardStore.maximumEntryBytes else { return [] }
        return [.init(message: "Make the text shorter.") { inputFocused = true }]
    }
    let colors = ClipboardStore.boardColors

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Text(request.title).font(AOMFont.pageStatus).foregroundStyle(AOMColor.text)
            if request.isTextEditor {
                TextEditor(text: $text).font(AOMFont.body).frame(minHeight: AOMFeatureSize.snippetTall + AOMSpace.x2)
                    .scrollContentBackground(.hidden)
                    .padding(AOMSpace.x1)
                    .background(AOMColor.canvas, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .strokeBorder(AOMColor.hairline, lineWidth: 1))
                    .focused($inputFocused)
                if text.utf8.count > ClipboardStore.maximumEntryBytes {
                    Text("Text exceeds the item size limit").font(AOMFont.caption).foregroundStyle(AOMColor.dangerText)
                }
            } else { TextField("Name", text: $text).textFieldStyle(.roundedBorder).focused($inputFocused) }
            if case .newBoard = request.operation {
                HStack(spacing: AOMSpace.x3) {
                    Text("Color").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    ForEach(colors, id: \.self) { name in
                        Button { newBoardColor = name } label: {
                            Circle().fill(PasteClipboardPalette.board(name))
                                .frame(width: AOMFeatureSize.swatch, height: AOMFeatureSize.swatch)
                                .padding(AOMSpace.x1)
                                .overlay(Circle().strokeBorder(
                                    newBoardColor == name ? AOMColor.text : Color.clear,
                                    lineWidth: AOMFeatureSize.swatchRing))
                        }
                        .buttonStyle(LauncherChipPressStyle())
                        .accessibilityLabel("\(name) Pinboard")
                        .accessibilityAddTraits(.aomSelected(newBoardColor == name))
                    }
                }
            }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                AOMSaveButton(missing: missing, key: request.isTextEditor ? .init("s") : .defaultAction) { save(); dismiss() }
            }
        }.padding(AOMSpace.x6).frame(width: AOMFeatureSize.sheetStandard).onAppear { text = request.text; inputFocused = true }
    }
    private func save() {
        switch request.operation {
        case .renameEntry(let id): store.rename(entryID: id, title: text)
        case .editEntry(let id): store.editText(entryID: id, text: text)
        case .newText: store.createTextItem(text)
        case .newBoard:
            let board = store.createBoard(name: text, color: newBoardColor)
            store.pin(entryIDs: request.pins, boardID: board.id)
        case .renameBoard(let id): store.renameBoard(id: id, name: text)
        }
    }
}

@MainActor
struct ClipboardPreviewSheet: View {
    let entry: ClipboardEntry
    @ObservedObject var store: ClipboardStore
    @ObservedObject var state: ClipboardPanelState
    let controller: ClipboardPanelController

    @State var content: ClipboardPreviewCache.Content?
    @ObservedObject var preferences = ClipboardPreferences.shared
    @State private var loadedVersion: UUID?
    /// A region dragged out on an image (P04) and the text read from it.
    @State private var regionSelection: CGRect?
    @State private var regionText: String?
    // Paste-style rename: one click on the title edits it in place (Return
    // saves, Esc cancels, a click elsewhere saves). The preview key handler
    // yields to editingTitleID while the field has the keyboard.
    @State var isEditingTitle = false
    @State private var titleHovered = false
    @State var editedTitle = ""
    @FocusState var titleFocused: Bool
    private var currentContent: ClipboardPreviewCache.Content? { loadedVersion == current.contentVersion ? content : nil }

    func beginTitleEdit() {
        editedTitle = current.title
        isEditingTitle = true
        state.editingTitleID = current.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            titleFocused = true
        }
    }

    func commitTitle() {
        guard isEditingTitle else { return }
        let trimmed = editedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != current.title { store.rename(entryID: current.id, title: trimmed) }
        finishTitleEdit()
    }

    private func finishTitleEdit() {
        isEditingTitle = false
        if state.editingTitleID == current.id { state.editingTitleID = nil }
        titleFocused = false
    }

    private func beginEditing() {
        let item = current
        if item.kind == .color { controller.editEntry(item); return }
        controller.closePreview()
        DispatchQueue.main.async {
            state.editor = .init(operation: .editEntry(item.id), title: "Edit Content", text: item.text ?? "")
        }
    }

    private func handlePreviewKey(_ event: NSEvent) -> Bool {
        // While the title is being edited the field editor owns the keyboard;
        // returning false lets Esc cancel the edit via onExitCommand.
        if state.editingTitleID != nil { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 53 {
            // Esc first clears a region selected on an image.
            if regionSelection != nil { regionSelection = nil; regionText = nil; return true }
            controller.closePreview()
            return true
        }
        if flags == .command, event.keyCode == 14, current.kind == .image {
            if !event.isARepeat { controller.editEntry(current) }
            return true
        }
        if flags == .command, event.keyCode == 14, canEditText {
            if !event.isARepeat { beginEditing() }
            return true
        }
        if flags.isEmpty, event.keyCode == 49 {
            if !event.isARepeat { controller.closePreview() }
            return true
        }
        if flags.isEmpty, [123, 124].contains(event.keyCode) {
            controller.movePreview(from: current.id, offset: event.keyCode == 124 ? 1 : -1)
            return true
        }
        if flags == .command, event.keyCode == 3 {
            controller.closePreview()
            state.searchFocusToken = UUID()
            return true
        }
        if flags == .command, event.keyCode == 15 {
            // ⌘R renames in place, like a click on the title.
            if !event.isARepeat { beginTitleEdit() }
            return true
        }
        if (flags.isEmpty || flags == ClipboardPreferences.shared.plainModifier.flags), [36, 76].contains(event.keyCode) {
            controller.paste(ids: [current.id], plainText: ClipboardPreferences.shared.isPlain(flags), dismissAfterCopy: true)
            return true
        }
        if (flags == .command || flags == NSEvent.ModifierFlags.command.union(ClipboardPreferences.shared.plainModifier.flags)), event.keyCode == 8 {
            if flags == .command,
               let text = event.window?.firstResponder as? NSTextView,
               text.selectedRange().length > 0 { return false }
            // ⌘C with a region selected on an image copies that region's text.
            if flags == .command, regionSelection != nil, let text = regionText, !text.isEmpty {
                do { try store.copyDerivedText(text); state.status = "Text from the selected area copied." }
                catch { state.status = error.localizedDescription }
                return true
            }
            do {
                if try store.write(entryIDs: [current.id], plainText: ClipboardPreferences.shared.isPlain(flags)) {
                    state.status = ClipboardPanelState.multiCopyStatus(count: 1)
                }
            } catch { state.status = error.localizedDescription }
            return true
        }
        return false
    }

    var current: ClipboardEntry { store.entries.first { $0.id == entry.id } ?? entry }
    private var canEditText: Bool { current.text != nil && [.text, .link, .color].contains(current.kind) }
    private var previewSize: CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let text = canEditText
        return CGSize(width: min(text ? 390 : 500, max(300, screen.width - 48)),
                      height: min(text ? 316 : 360, max(220, screen.height - 200)))
    }
    private var summary: String { currentContent?.summary ?? current.kind.displayName }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Button { controller.closePreview() } label: {
                    Image(systemName: "xmark.circle.fill").font(AOMFont.title.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                }.help("Close Preview (Space / Esc)").accessibilityLabel("Close Preview")
                if isEditingTitle {
                    TextField("Title", text: $editedTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(AOMFont.callout.weight(.semibold))
                        .focused($titleFocused)
                        .onSubmit { commitTitle() }
                        .onExitCommand { finishTitleEdit() }
                        .onChange(of: titleFocused) { _, focused in
                            if !focused && isEditingTitle { commitTitle() }
                        }
                        .frame(maxWidth: AOMSize.tileMin)
                        .accessibilityLabel("Title")
                } else {
                    Text(current.title.isEmpty ? current.kind.displayName : current.title)
                        .aomText(AOMFont.callout.weight(.semibold), current.title.isEmpty ? AOMColor.textGuide : AOMColor.text)
                        .lineLimit(1).truncationMode(.middle)
                        .contentShape(Rectangle())
                        .onTapGesture { beginTitleEdit() }
                        .onHover { inside in
                            guard inside != titleHovered else { return }
                            titleHovered = inside
                            if inside { NSCursor.iBeam.push() } else { NSCursor.pop() }
                        }
                        .onDisappear { if titleHovered { NSCursor.pop(); titleHovered = false } }
                        .help(current.title.isEmpty ? "Click to name this item (⌘R)" : "Click to rename (⌘R)")
                        .accessibilityLabel("Title, \(current.title.isEmpty ? current.kind.displayName : current.title)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Renames the item")
                        .accessibilityAction { beginTitleEdit() }
                }
                Spacer()
                Menu {
                    ForEach(store.boards) { board in
                        Button(current.pinboardIDs.contains(board.id) ? "Unpin from \(board.name)" : "Pin to \(board.name)") {
                            if current.pinboardIDs.contains(board.id) { store.unpin(entryID: current.id, boardID: board.id) }
                            else { store.pin(entryID: current.id, boardID: board.id) }
                        }
                    }
                    if store.boards.isEmpty { Text("No pinboards yet. Add one with + in the shelf.") }
                } label: { Image(systemName: current.pinboardIDs.isEmpty ? "pin" : "pin.fill") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Pinboard")
                .accessibilityLabel(current.pinboardIDs.isEmpty ? "Pin to a Pinboard" : "Pinboards")
                Button { controller.detachPreview(current) } label: { Image(systemName: "arrow.up.right.square") }
                    .help("Detach Preview").accessibilityLabel("Detach Preview")
                ClipboardPreviewShareButton(entry: current).frame(width: AOMIcon.row + AOMSpace.x1, height: AOMIcon.row + AOMSpace.x1)
                if current.kind == .image || canEditText {
                    // Paste's Edit capsule.
                    Button("Edit") {
                        if current.kind == .image { controller.editEntry(current) }
                        else { beginEditing() }
                    }
                    .font(AOMFont.callout.weight(.medium))
                    .padding(.horizontal, AOMSpace.x3).frame(height: AOMIcon.row + AOMSpace.x1)
                    .background(AOMColor.text.opacity(0.07), in: Capsule())
                    .contentShape(Capsule())
                    .help("Edit Content (⌘E)")
                }
            }.buttonStyle(.plain).padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowStandard)
            Group {
                // 9.2: whether it has one, not the picture itself, which was
                // read and decrypted here with each drawing.
                if current.hasImageRepresentation {
                    Group {
                        if let image = currentContent?.image {
                            // Search matches are highlighted in the picture,
                            // and a dragged region can be read or copied (P04).
                            ClipboardImageInspector(entry: current, image: image, query: state.query, store: store,
                                                    selection: $regionSelection, regionText: $regionText,
                                                    onStatus: { state.status = $0 })
                        }
                        else if currentContent == nil { ProgressView().controlSize(.small) }
                        else { Label("Preview unavailable", systemImage: "photo").foregroundStyle(AOMColor.textGuide) }
                    }.padding(AOMSpace.x3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(TransparencyGrid())
                } else if !current.fileURLs.isEmpty {
                    ClipboardFilesPreview(urls: current.fileURLs)
                } else if preferences.networkPreviews, current.kind == .link,
                          let url = URL(string: (current.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                    ClipboardPrivateLinkPreview(url: url)
                } else {
                    ClipboardReadOnlyTextPreview(entry: current, prepared: currentContent?.attributedText)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AOMFeatureColor.documentPage)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .padding(.horizontal, AOMSpace.x1).padding(.top, AOMSpace.x0_5)
            HStack {
                Text(summary).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                Spacer(minLength: 0)
            }.padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowSingle)
        }
        .frame(width: previewSize.width, height: previewSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(ClipboardPreviewKeyHandler(controller: controller, handle: handlePreviewKey))
        .task(id: current.contentVersion) {
            content = nil; loadedVersion = nil
            let entry = current
            let loaded = await ClipboardPreviewCache.shared.content(for: entry)
            guard !Task.isCancelled else { return }
            content = loaded; loadedVersion = entry.contentVersion
        }
        // 9.3.1: closed while its title was typed: saved, as by a click elsewhere.
        .onDisappear { commitTitle() }
    }
}

/// Only intercept keys from this popover's window; other AOM windows keep their responders.
@MainActor
private struct ClipboardPreviewKeyHandler: NSViewRepresentable {
    let controller: ClipboardPanelController
    var handle: (NSEvent) -> Bool
    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.handle = handle
        view.controller = controller
        return view
    }
    func updateNSView(_ view: KeyView, context: Context) { view.handle = handle; view.controller = controller }
    static func dismantleNSView(_ view: KeyView, coordinator: ()) { view.stop() }

    final class KeyView: NSView {
        var handle: ((NSEvent) -> Bool)?
        weak var controller: ClipboardPanelController?
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window,
                      event.window === window || self.controller?.isHistoryWindow(event.window) == true,
                      window.attachedSheet == nil else { return event }
                return self.handle?(event) == true ? nil : event
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

@MainActor
private struct ClipboardPreviewShareButton: NSViewRepresentable {
    let entry: ClipboardEntry
    func makeCoordinator() -> Coordinator { Coordinator(entry: entry) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Share")!,
                              target: context.coordinator, action: #selector(Coordinator.share(_:)))
        button.isBordered = false
        button.toolTip = "Share"
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) { context.coordinator.entry = entry }
    final class Coordinator: NSObject {
        var entry: ClipboardEntry
        init(entry: ClipboardEntry) { self.entry = entry }
        @objc func share(_ sender: NSButton) {
            let items: [Any]
            if !entry.fileURLs.isEmpty { items = entry.fileURLs }
            else if let data = entry.imageData, let image = NSImage(data: data) { items = [image] }
            else { items = [entry.text ?? entry.previewText] }
            NSSharingServicePicker(items: items).show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        }
    }
}

/// Native system renderer for previews of user-selected local file URLs.
struct ClipboardFileQuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let view = QLPreviewView(frame: .zero, style: .normal) else {
            return NSTextField(labelWithString: "Quick Look preview unavailable")
        }
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? QLPreviewView)?.previewItem = url as NSURL
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        (nsView as? QLPreviewView)?.close()
    }
}
