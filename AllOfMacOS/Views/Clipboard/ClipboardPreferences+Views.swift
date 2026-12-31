import AOMCore
import AppKit
import SwiftUI
import WebKit

/// One ordered, filtered URL snapshot per card update. Mouse events and
/// individual icons must never reparse the entire pasteboard representation.
struct ClipboardFileDrag: Equatable {
    let id: UUID
    let version: UUID
    let expiresAt: Date?
    let urls: [URL]

    init?(_ entry: ClipboardEntry, resolve: (ClipboardEntry) -> [URL] = { $0.fileURLs }) {
        let urls = resolve(entry)
        guard !urls.isEmpty else { return nil }
        id = entry.id
        version = entry.contentVersion
        expiresAt = entry.expiresAt
        self.urls = urls
    }

    func isValid(at date: Date) -> Bool { expiresAt.map { date < $0 } ?? true }

    /// A single NSItemProvider would drop all but one public.file-url value.
    @MainActor func writer(for url: URL) -> NSPasteboardItem {
        let writer = NSPasteboardItem()
        writer.setString(url.absoluteString, forType: .fileURL)
        writer.setString(id.uuidString, forType: NSPasteboard.PasteboardType(PasteClipboardDrag.entryType))
        return writer
    }
}

struct ClipboardNativeDragView: NSViewRepresentable {
    let files: ClipboardFileDrag
    func makeNSView(context: Context) -> DragView { let view = DragView(); view.files = files; return view }
    func updateNSView(_ view: DragView, context: Context) { view.files = files }
    final class DragView: NSView, NSDraggingSource {
        /// 9.2: one monitor finds the pressed card. Each file card had its own,
        /// so every mouse event in AOM went past all of them, also with the
        /// shelf closed.
        private static let cards = NSHashTable<DragView>.weakObjects()
        private static var monitor: Any?
        private static weak var pressed: DragView?

        var files: ClipboardFileDrag? {
            didSet { if start != nil, oldValue != files { start = nil } }
        }
        private var start: NSPoint?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            start = nil
            if window == nil { Self.cards.remove(self) } else { Self.cards.add(self) }
            Self.watch()
        }

        private static func watch() {
            if cards.allObjects.isEmpty {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
                    switch event.type {
                    case .leftMouseDown:
                        pressed = card(at: event)
                        pressed?.start = pressed?.convert(event.locationInWindow, from: nil)
                    case .leftMouseDragged:
                        if let card = pressed, card.window === event.window, card.drag(event) { return nil }
                    default:
                        pressed?.start = nil
                        pressed = nil
                    }
                    return event
                }
            }
        }

        private static func card(at event: NSEvent) -> DragView? {
            guard let window = event.window else { return nil }
            return cards.allObjects.first { $0.window === window && $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) }
        }

        /// Whether the files left with this movement.
        private func drag(_ event: NSEvent) -> Bool {
            let point = convert(event.locationInWindow, from: nil)
            guard let start, hypot(point.x - start.x, point.y - start.y) > 5 else { return false }
            self.start = nil
            guard let files, files.isValid(at: Date()) else { return false }
            let items = files.urls.enumerated().map { index, url in
                let item = NSDraggingItem(pasteboardWriter: files.writer(for: url))
                item.setDraggingFrame(NSRect(x: point.x + CGFloat(index % 4) * 4, y: point.y, width: 40, height: 40),
                                      contents: AOMIconCache.file(url.path))
                return item
            }
            beginDraggingSession(with: items, event: event, source: self)
            return true
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}

/// Explicit opt-in only. Ephemeral storage keeps history/cookies off disk;
/// scripts, popups and non-HTTP navigation are blocked.
struct ClipboardPrivateLinkPreview: NSViewRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        context.coordinator.requestedURL = url
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) { if context.coordinator.requestedURL != url { context.coordinator.requestedURL = url; view.load(URLRequest(url: url)) } }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) { view.stopLoading(); view.navigationDelegate = nil }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var requestedURL: URL?
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil else { decisionHandler(.cancel); return }
            decisionHandler(navigationAction.targetFrame == nil ? .cancel : .allow)
        }
    }
}

struct ClipboardCardDrag: ViewModifier {
    let entry: ClipboardEntry
    let provider: () -> NSItemProvider
    @ViewBuilder func body(content: Content) -> some View {
        if entry.expiresAt != nil && entry.hasExpired(at: Date()) { content }
        else if let files = ClipboardFileDrag(entry) { content.background(ClipboardNativeDragView(files: files)) }
        else { content.onDrag(provider) }
    }
}

@MainActor
struct ClipboardDetachedPreview: View {
    let entry: ClipboardEntry
    @ObservedObject var store: ClipboardStore
    @ObservedObject private var preferences = ClipboardPreferences.shared
    @State private var content: ClipboardPreviewCache.Content?
    // Paste-style rename: one click on the title edits it in place (3.4.0:
    // it took a double-click here while Paste, and the shelf's own preview,
    // take one; Return saves, Escape cancels, clicking elsewhere saves).
    @State private var isEditingTitle = false
    @State private var editedTitle = ""
    @FocusState private var titleFocused: Bool
    /// A region dragged out on an image (P04) and the text read from it.
    @State private var regionSelection: CGRect?
    @State private var regionText: String?
    /// 9.3.1: what became of a copy, said beside its button for a moment. It
    /// said nothing, also when the item couldn't be copied.
    @State private var said: String?
    /// Nil once it was deleted, expired or its pinboard was locked (9.6.2):
    /// the window went on showing what it was opened with.
    private var shown: ClipboardEntry? { store.openEntries.first { $0.id == entry.id && !$0.hasExpired(at: Date()) } }
    private var current: ClipboardEntry { shown ?? entry }
    private func copy() {
        do { if try store.write(entryIDs: [current.id]) { said = "Copied" } } catch { said = error.localizedDescription }
    }
    var body: some View {
        if shown == nil {
            ContentUnavailableView(store.entries.contains { $0.id == entry.id } ? "On a Locked Pinboard" : "No Longer There",
                                   systemImage: store.entries.contains { $0.id == entry.id } ? "lock" : "clipboard",
                                   description: Text(store.entries.contains { $0.id == entry.id }
                                       ? "It shows again when the pinboard is unlocked." : "This item was deleted or has expired."))
                .frame(minWidth: 320, minHeight: 240)
                .onAppear { content = nil; regionText = nil; ClipboardPanelController.shared.syncDetachedPreviewTitle("Preview") }
        } else {
            preview.onAppear { ClipboardPanelController.shared.syncDetachedPreviewTitle(current.title) }
        }
    }

    private var preview: some View {
        VStack(spacing: 10) {
            HStack {
                if isEditingTitle {
                    TextField("Title", text: $editedTitle)
                        .textFieldStyle(.roundedBorder).font(AOMFont.headline)
                        .focused($titleFocused)
                        .onSubmit { commitTitle() }
                        .onExitCommand { isEditingTitle = false }
                        .frame(maxWidth: 280)
                        .accessibilityLabel("Title")
                } else {
                    Text(current.title.isEmpty ? current.kind.displayName : current.title)
                        .font(AOMFont.headline).lineLimit(1)
                        .foregroundStyle(.aomInk(quiet: current.title.isEmpty))
                        .contentShape(Rectangle())
                        .onTapGesture { beginTitleEdit() }
                        .help(current.title.isEmpty ? "Click to name this item" : "Click to rename")
                        .accessibilityLabel("Title, \(current.title.isEmpty ? current.kind.displayName : current.title)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Renames the item")
                        .accessibilityAction { beginTitleEdit() }
                }
                Spacer()
                if let said {
                    Text(said).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).help(said)
                        .task(id: said) {
                            try? await Task.sleep(for: .seconds(ClipboardStatusTiming.seconds(for: said)))
                            if !Task.isCancelled { self.said = nil }
                        }
                }
                Button("Copy", action: copy)
                Button("Edit") { ClipboardPanelController.shared.editEntry(current) }
                    .disabled(current.kind == .file)
                    .help(current.kind == .file ? "A file is edited in its own app" : "Edit this item")
            }
            if preferences.networkPreviews, current.kind == .link,
               let url = URL(string: (current.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                ClipboardPrivateLinkPreview(url: url)
            } else if !current.fileURLs.isEmpty {
                ClipboardFilesPreview(urls: current.fileURLs)
            } else if let image = content?.image {
                ClipboardImageInspector(entry: current, image: image, query: "", store: store,
                                        selection: $regionSelection, regionText: $regionText, onStatus: { said = $0 })
            } else {
                ClipboardReadOnlyTextPreview(entry: current, prepared: content?.attributedText)
            }
        }.padding(16).frame(minWidth: 320, minHeight: 240)
            .task(id: current.contentVersion) {
                let loaded = await ClipboardPreviewCache.shared.content(for: current)
                // An older version read late isn't shown over a newer one.
                if !Task.isCancelled { content = loaded }
            }
            .onChange(of: titleFocused) { _, focused in
                if !focused, isEditingTitle { commitTitle() }
            }
    }

    private func beginTitleEdit() {
        editedTitle = current.title
        isEditingTitle = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            titleFocused = true
        }
    }

    private func commitTitle() {
        isEditingTitle = false
        let trimmed = editedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != current.title {
            store.rename(entryID: current.id, title: trimmed)
            ClipboardPanelController.shared.syncDetachedPreviewTitle(trimmed)
        }
    }
}

@MainActor
struct ClipboardSearchTokenChip: View {
    let token: String
    let update: (String) -> Void
    let remove: () -> Void
    @State private var editing = false
    @State private var draft = ""
    var body: some View {
        HStack(spacing: 3) {
            Button(token) { draft = token; editing = true }
                .aomPopover(isPresented: $editing) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Edit Search Filter").font(AOMFont.section)
                        TextField("Filter", text: $draft).textFieldStyle(.roundedBorder)
                            .onSubmit { update(draft); editing = false }
                        HStack { Button("Cancel") { editing = false }; Spacer(); Button("Apply") { update(draft); editing = false }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                    }.padding(14).frame(width: 270)
                }
                .help("Edit filter")
            Button(action: remove) { Image(systemName: "xmark.circle.fill") }.help("Remove filter").accessibilityLabel("Remove filter")
        }.buttonStyle(.plain).font(AOMFont.caption).padding(.horizontal, 7).padding(.vertical, 4)
            .foregroundStyle(Color.accentColor).background(Color.accentColor.opacity(0.14), in: Capsule())
    }
}
