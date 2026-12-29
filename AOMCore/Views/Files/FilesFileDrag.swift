import AppKit
import SwiftUI

/// Drags files out of a SwiftUI row as real file URLs, one dragging item per
/// file (a single NSItemProvider loses files when it carries several) — the
/// files' own paths, never copies or promises. The view takes no clicks
/// itself: one shared local monitor starts the drag after the pointer moves
/// 4 pt from a press inside it, so taps still reach SwiftUI.
/// The drag only offers Copy, so a drop never moves the original.
public struct FilesFileDragSource: NSViewRepresentable {
    /// The files to drag, read when the drag starts (the selection may have
    /// changed since the row was drawn).
    public let urls: () -> [URL]
    public var onStart: (() -> Void)?
    public var onEnd: ((Bool) -> Void)?

    public func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.urls = urls
        view.onStart = onStart
        view.onEnd = onEnd
        return view
    }

    public func updateNSView(_ view: DragView, context: Context) {
        view.urls = urls
        view.onStart = onStart
        view.onEnd = onEnd
    }

    public static func dismantleNSView(_ view: DragView, coordinator: ()) { view.removeMonitor() }

    public final class DragView: NSView, NSDraggingSource {
        public var urls: () -> [URL] = { [] }
        public var onStart: (() -> Void)?
        /// The drag ended; `delivered` says whether something took the files.
        public var onEnd: ((_ delivered: Bool) -> Void)?
        fileprivate var start: NSPoint?

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { FilesDragMonitor.shared.remove(self) } else { FilesDragMonitor.shared.add(self) }
        }

        public func removeMonitor() { FilesDragMonitor.shared.remove(self) }

        /// 7.3 (Codex 7.2.3 report): 7.2.3 dragged only the first 64 files of
        /// a selection, silently. Every file goes now; only the first few
        /// draw an icon (the rest ride along without an image).
        fileprivate func beginDrag(from point: NSPoint, event: NSEvent) -> Bool {
            let files = urls().filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !files.isEmpty else { return false }
            onStart?()
            let items = files.enumerated().map { index, url -> NSDraggingItem in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let offset = CGFloat(min(index, 4)) * 4
                let frame = NSRect(x: point.x - 20 + offset, y: point.y - 20 - offset, width: 40, height: 40)
                item.setDraggingFrame(frame, contents: index < FilesDragMonitor.iconLimit ? NSWorkspace.shared.icon(forFile: url.path) : nil)
                return item
            }
            let session = beginDraggingSession(with: items, event: event, source: self)
            session.draggingFormation = files.count > 1 ? .stack : .none
            return true
        }

        public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            onEnd?(!operation.isEmpty)
        }

        deinit { FilesDragMonitor.pruneAfterRelease() }
    }

    public init(urls: @escaping () -> [URL], onStart: (() -> Void)? = nil, onEnd: ((Bool) -> Void)? = nil) {
        self.urls = urls; self.onStart = onStart; self.onEnd = onEnd
    }
}

/// 7.3 (Codex 7.2.3 report): every shelf row added its own local mouse
/// monitor, so 100 rows ran 100 closures for each click. One monitor now
/// finds the drag view under a press and starts its drag after 4 pt.
@MainActor
public final class FilesDragMonitor {
    public static let shared = FilesDragMonitor()
    public static let iconLimit = 8

    private struct Weak { weak var view: FilesFileDragSource.DragView? }
    private var views: [ObjectIdentifier: Weak] = [:]
    private var monitor: Any?
    private weak var pressed: FilesFileDragSource.DragView?

    public func add(_ view: FilesFileDragSource.DragView) {
        views[ObjectIdentifier(view)] = Weak(view: view)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            // Local monitors run synchronously on the main thread. Return the
            // decision across the isolation boundary, not AppKit's event.
            MainActor.assumeIsolated { self?.consumes(event) ?? false } ? nil : event
        }
    }

    /// Safe from any thread: a view freed off the main thread (7.3 review)
    /// is dropped on the main queue instead of trapping in assumeIsolated.
    public nonisolated func remove(_ view: FilesFileDragSource.DragView) {
        let id = ObjectIdentifier(view)
        if Thread.isMainThread {
            MainActor.assumeIsolated { drop(id) }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { FilesDragMonitor.shared.drop(id) } }
        }
    }

    /// A deinit may run off the main thread. Neither the dying view nor its
    /// address may escape: a new row can reuse that address before this runs.
    fileprivate nonisolated static func pruneAfterRelease() {
        DispatchQueue.main.async { shared.pruneDeadViews() }
    }

    private func drop(_ id: ObjectIdentifier) {
        views[id] = nil
        pruneDeadViews()
    }

    private func pruneDeadViews() {
        views = views.filter { $0.value.view != nil }
        if views.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func consumes(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            pressed = nil
            for entry in views.values {
                guard let view = entry.view, view.window === event.window, !view.isHiddenOrHasHiddenAncestor else { continue }
                let point = view.convert(event.locationInWindow, from: nil)
                // 9.3.1: only where it shows. A row scrolled under the shelf's
                // header was dragged by a press on the header, which moves the shelf.
                if view.bounds.contains(point), view.visibleRect.contains(point) {
                    view.start = point
                    pressed = view
                    break
                }
            }
            return false
        case .leftMouseUp:
            pressed?.start = nil
            pressed = nil
            return false
        default:
            guard let view = pressed, view.window === event.window, let start = view.start else { return false }
            let point = view.convert(event.locationInWindow, from: nil)
            guard hypot(point.x - start.x, point.y - start.y) > 4 else { return false }
            view.start = nil
            pressed = nil
            return view.beginDrag(from: point, event: event)
        }
    }
}
