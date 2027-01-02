import AOMCore
import AppKit
import SwiftUI

/// The real AppKit file-promise sender. AppKit supplies the full destination
/// URL, including its filename. No temp file is needed before a drop.
final class ClipFilePromise: NSObject, NSFilePromiseProviderDelegate {
    private let queue = OperationQueue()
    let filename: String
    let write: @MainActor @Sendable (URL) async throws -> Void

    init(filename: String, write: @escaping @MainActor @Sendable (URL) async throws -> Void) {
        self.filename = filename
        self.write = write
        super.init()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { filename }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        let write = write
        let target = url
        // Every delegate request resolves once, even on denial, close,
        // cancelled encoding, or a destination-name collision.
        Task { @MainActor in
            do { try await write(target); completionHandler(nil) }
            catch { completionHandler(error) }
        }
    }
}

/// Drag the clearly marked handle, not the original text/image card.
private struct ClipAttachmentDrag: NSViewRepresentable {
    let session: ClipAttachmentSession
    let formats: [ClipAttachmentFormat]
    func makeNSView(context: Context) -> DragHandle { DragHandle() }
    func updateNSView(_ view: DragHandle, context: Context) { view.session = session; view.formats = formats }

    final class DragHandle: NSView, NSDraggingSource {
        weak var session: ClipAttachmentSession?
        var formats: [ClipAttachmentFormat] = []
        private var down: NSPoint?
        override func mouseDown(with event: NSEvent) { down = convert(event.locationInWindow, from: nil) }
        override func mouseUp(with event: NSEvent) { down = nil }
        override func mouseDragged(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard let down, hypot(point.x - down.x, point.y - down.y) > 5 else { return }
            self.down = nil
            guard let session, formats.count == session.entries.count,
                  session.entries.allSatisfy({ session.live($0) != nil }) else { return }
            let items = zip(session.entries, formats).enumerated().map { index, pair in
                let (item, format) = pair
                let name = ClipAttachmentExport.filename(format, index: index, count: formats.count)
                let delegate = ClipFilePromise(filename: name) { [weak session] target in
                    guard let session else { throw ClipAttachmentExport.Failure.changed }
                    try await session.save(item, format: format, to: target)
                }
                let provider = NSFilePromiseProvider(fileType: format.type.identifier, delegate: delegate)
                // File-promise delegate is weak; the provider owns its delegate
                // for the actual lifetime of this promised file.
                provider.userInfo = delegate
                let dragging = NSDraggingItem(pasteboardWriter: provider)
                dragging.setDraggingFrame(NSRect(x: point.x + CGFloat(index % 4) * 4, y: point.y, width: 40, height: 40),
                    contents: NSWorkspace.shared.icon(for: format.type))
                return dragging
            }
            beginDraggingSession(with: items, event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}

struct ClipAttachmentView: View {
    @ObservedObject var session: ClipAttachmentSession
    let windowKey: String
    @State private var textFormat = ClipAttachmentFormat.text
    @State private var imageFormat = ClipAttachmentFormat.png
    @State private var work: Task<Void, Never>?
    @State private var status: String?
    @State private var saving = false

    private var formats: [ClipAttachmentFormat] {
        session.entries.map { entry in
            if entry.formats.contains(imageFormat) { return imageFormat }
            if entry.formats.contains(textFormat) { return textFormat }
            return entry.formats[0]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Clipboard Attachments").font(.headline)
            Text("\(session.entries.count) selected clipboard item(s). Create new files; your clipboard and original history are unchanged.")
                .foregroundStyle(AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            if session.entries.contains(where: { $0.formats.contains(.markdown) }) {
                Picker("Text format", selection: $textFormat) {
                    Text(ClipAttachmentFormat.text.title).tag(ClipAttachmentFormat.text)
                    Text(ClipAttachmentFormat.markdown.title).tag(ClipAttachmentFormat.markdown)
                }
            }
            if session.entries.contains(where: { $0.formats.contains(.png) }) {
                Picker("Image format", selection: $imageFormat) {
                    Text("PNG").tag(ClipAttachmentFormat.png)
                    Text("JPEG (may lose transparency)").tag(ClipAttachmentFormat.jpeg)
                }
            }
            Text("Only recognized text/links or single-frame images. Links are text files. Review the selected clipboard contents before exporting; files may still contain personal information.")
                .font(.caption).foregroundStyle(AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.well).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                Label("Drag as File", systemImage: "doc.badge.plus").padding(20)
                if !saving { ClipAttachmentDrag(session: session, formats: formats) }
            }.frame(height: 72)
                .help("Drag to a file-capable app. If it doesn't accept file promises, save a file instead.")
            Text("If the destination does not take dragged files, use Save as File. Existing files are never overwritten.")
                .font(.caption).foregroundStyle(AOMColor.textGuide)
            if let status { Text(status).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button(saving ? "Cancel Saving" : "Close") {
                    if saving { work?.cancel() } else { AOMToolWindows.shared.close(windowKey) }
                }
                Spacer()
                Button("Save as File…") { save() }.disabled(saving)
            }
        }
        .padding(18)
        .onDisappear { session.invalidate(); work?.cancel() }
        .onReceive(AOMScreenUse.shared.$isInUse) { if !$0 { session.invalidate(); work?.cancel(); AOMToolWindows.shared.close(windowKey) } }
    }

    private func save() {
        guard session.entries.allSatisfy({ session.live($0) != nil }) else { status = ClipAttachmentExport.Failure.changed.localizedDescription; return }
        let items = session.entries, selected = formats
        let targets: [URL]
        if items.count == 1 {
            let panel = NSSavePanel()
            panel.title = "Save Clipboard Attachment"
            panel.nameFieldStringValue = ClipAttachmentExport.filename(selected[0], index: 0, count: 1)
            panel.allowedContentTypes = [selected[0].type]
            guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
            targets = [url]
        } else {
            guard let folder = AOMFileToolsLauncher.pick("Choose where to save \(items.count) new clipboard files. Existing files will be left alone.",
                          contentTypes: [], files: false, folders: true)?.first else { return }
            targets = selected.enumerated().map { folder.appendingPathComponent(ClipAttachmentExport.filename($0.element, index: $0.offset, count: selected.count)) }
        }
        saving = true; status = nil
        work = Task { @MainActor in
            var saved = 0, failures: [String] = []
            for (index, item) in items.enumerated() {
                if Task.isCancelled { break }
                do { try await session.save(item, format: selected[index], to: targets[index]); saved += 1 }
                catch { failures.append(error.localizedDescription) }
            }
            status = "Saved \(saved) of \(items.count)." + (Task.isCancelled ? " Cancelled." : "") +
                (failures.first.map { " \(failures.count) failed: \($0)" } ?? "")
            saving = false; work = nil
        }
    }
}

@MainActor
extension ClipAttachmentSession {
    static func show(_ entries: [ClipboardEntry], in store: ClipboardStore) -> Bool {
        guard let session = ClipAttachmentSession(entries, store: store),
              session.entries.allSatisfy({ session.live($0) != nil }) else { return false }
        let key = "clip-attachment-" + UUID().uuidString
        AOMToolWindows.shared.show(key, title: "Clipboard Attachments", size: NSSize(width: 440, height: 370),
                                   minSize: NSSize(width: 380, height: 330), autosave: "AOMClipboardAttachments") {
            ClipAttachmentView(session: session, windowKey: key)
        }
        return true
    }
}
