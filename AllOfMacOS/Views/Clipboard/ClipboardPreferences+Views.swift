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
        var files: ClipboardFileDrag? {
            didSet { if start != nil, oldValue != files { start = nil } }
        }
        private var monitor: Any?
        private var start: NSPoint?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
            start = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                if event.type == .leftMouseDown { self.start = self.bounds.contains(point) ? point : nil }
                if event.type == .leftMouseUp { self.start = nil }
                guard event.type == .leftMouseDragged, let start = self.start,
                      hypot(point.x - start.x, point.y - start.y) > 5 else { return event }
                self.start = nil
                guard let files = self.files, files.isValid(at: Date()) else { return event }
                let items = files.urls.enumerated().map { index, url in
                    let item = NSDraggingItem(pasteboardWriter: files.writer(for: url))
                    item.setDraggingFrame(NSRect(x: point.x + CGFloat(index % 4) * 4, y: point.y, width: 40, height: 40), contents: NSWorkspace.shared.icon(forFile: url.path))
                    return item
                }
                self.beginDraggingSession(with: items, event: event, source: self)
                return nil
            }
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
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
    let concealed: Bool
    let provider: () -> NSItemProvider
    @ViewBuilder func body(content: Content) -> some View {
        if concealed || (entry.expiresAt != nil && entry.hasExpired(at: Date())) { content }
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
    private var current: ClipboardEntry { store.entries.first { $0.id == entry.id } ?? entry }
    var body: some View {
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
                        .foregroundStyle(current.title.isEmpty ? .secondary : .primary)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editedTitle = current.title
                            isEditingTitle = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(30))
                                titleFocused = true
                            }
                        }
                        .help(current.title.isEmpty ? "Click to name this item" : "Click to rename")
                        .accessibilityLabel("Title, \(current.title.isEmpty ? current.kind.displayName : current.title). Click to rename.")
                        .accessibilityAddTraits(.isButton)
                }
                Spacer()
                Button("Copy") { _ = try? store.write(entryIDs: [current.id]) }
                Button("Edit") { ClipboardPanelController.shared.editEntry(current) }
            }
            if preferences.networkPreviews, current.kind == .link,
               let url = URL(string: (current.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)), ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                ClipboardPrivateLinkPreview(url: url)
            } else if !current.fileURLs.isEmpty {
                ClipboardFilesPreview(urls: current.fileURLs)
            } else if let image = content?.image {
                ClipboardImageInspector(entry: current, image: image, query: "", store: store,
                                        selection: $regionSelection, regionText: $regionText)
            } else {
                ClipboardReadOnlyTextPreview(entry: current, prepared: content?.attributedText)
            }
        }.padding(16).frame(minWidth: 320, minHeight: 240)
            .task(id: current.contentVersion) { content = await ClipboardPreviewCache.shared.content(for: current) }
            .onChange(of: titleFocused) { _, focused in
                if !focused, isEditingTitle { commitTitle() }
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
                .popover(isPresented: $editing) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Edit Search Filter").font(AOMFont.section)
                        TextField("Filter", text: $draft).textFieldStyle(.roundedBorder)
                            .onSubmit { update(draft); editing = false }
                        HStack { Button("Cancel") { editing = false }; Spacer(); Button("Apply") { update(draft); editing = false }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                    }.padding(14).frame(width: 270)
                }
                .help("Edit filter")
            Button(action: remove) { Image(systemName: "xmark.circle.fill") }.help("Remove filter")
        }.buttonStyle(.plain).font(AOMFont.caption).padding(.horizontal, 7).padding(.vertical, 4)
            .foregroundStyle(Color.accentColor).background(Color.accentColor.opacity(0.14), in: Capsule())
    }
}
