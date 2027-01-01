import AppKit
import Foundation

/// Files for dragging never-saved captures out of Quick Access and Capture
/// History without encoding on the main thread.
///
/// `.onDrag` and AppKit drag sources must hand over a file synchronously. A
/// saved capture already has one; an unsaved one used to be PNG-encoded and
/// written right there, which stalled the UI for large captures (F-04B). The
/// card now asks for a drag file as soon as the pointer is over it: the pixels
/// are encoded on the capture encoding queue into a private temporary folder,
/// named like a saved capture, so by the time a drag starts the file is
/// ready. The capture itself stays unsaved — dragging is not saving. Only if
/// a drag beats the prefetch does the caller fall back to its synchronous path.
@MainActor
final class CaptureDragFiles {
    static let shared = CaptureDragFiles()

    private struct Key: Hashable { let id: UUID; let revision: Int }
    private var pending: Set<Key> = []
    let directory: URL
    private let writeFile: (CaptureResult, URL) async throws -> URL

    init(directory: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AOMCaptureDrag", isDirectory: true),
         writeFile: @escaping (CaptureResult, URL) async throws -> URL = { result, folder in
             try await ScreenCaptureService.shared.writeToDiskAsync(result, directory: folder)
         }) {
        self.directory = directory
        self.writeFile = writeFile
        // Leftovers from an earlier run are never referenced again.
        try? FileManager.default.removeItem(at: directory)
    }

    /// True when the entry needs a drag file of its own (unsaved screenshot).
    static func needsDragFile(_ entry: CaptureHistoryEntry) -> Bool {
        !entry.isRetired && entry.kind != .videoRecording && entry.currentCaptureURL == nil
    }

    /// 7.27: the drag files of captures that left the history go at once
    /// (they stayed until the next launch).
    func purge<S: Sequence>(_ ids: S) where S.Element == UUID {
        let removed = Set(ids)
        guard !removed.isEmpty else { return }
        // The capture's whole folder, ready or still being written.
        for id in removed { try? FileManager.default.removeItem(at: folder(for: id)) }
    }

    private func folder(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// A ready drag file for the entry's current pixels, if one exists.
    func readyFile(for entry: CaptureHistoryEntry) -> URL? {
        guard !entry.isRetired, let file = entry.preparedDragFile, file.revision == entry.imageRevision,
              FileManager.default.fileExists(atPath: file.url.path) else { return nil }
        return file.url
    }

    /// Starts writing a drag file in the background; idempotent per revision.
    @discardableResult
    func prefetch(_ entry: CaptureHistoryEntry) -> Task<Void, Never>? {
        guard Self.needsDragFile(entry) else { return nil }
        let key = Key(id: entry.id, revision: entry.imageRevision)
        guard readyFile(for: entry) == nil, !pending.contains(key) else { return nil }
        pending.insert(key)
        let folder = directory.appendingPathComponent(entry.id.uuidString, isDirectory: true)
            .appendingPathComponent(String(key.revision), isDirectory: true)
        return Task { @MainActor in
            defer { pending.remove(key) }
            guard let image = try? await entry.readImage(), !entry.isRetired, entry.imageRevision == key.revision else { return }
            let result = CaptureResult(image: image, globalRect: CGRect(origin: .zero, size: entry.pointSize),
                                       scale: entry.scale, kind: entry.kind,
                                       windowTitle: entry.windowTitle, capturedAt: entry.capturedAt)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = try await writeFile(result, folder)
                // 7.35 (P1-06): the capture was removed while this was
                // written; nothing of it stays behind.
                guard !entry.isRetired else {
                    try? FileManager.default.removeItem(at: self.folder(for: key.id))
                    return
                }
                // Encoding suspends this actor. A newer revision may already
                // be ready when an older write completes; never evict it.
                guard entry.imageRevision == key.revision else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                // Drop files written for an older revision of the same capture.
                if let old = entry.preparedDragFile, old.revision != key.revision, old.url != url {
                    try? FileManager.default.removeItem(at: old.url)
                }
                entry.preparedDragFile = (key.revision, url)
            } catch {
                // The synchronous fallback reports any real failure at drag time.
            }
        }
    }
}
