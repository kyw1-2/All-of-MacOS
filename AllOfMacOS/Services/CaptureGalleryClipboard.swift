import AppKit
import AOMCore

/// A multi-copy is prepared in gallery order, with no pasteboard side effects.
/// Fail the whole request if any recording is missing: copying a poster or
/// silently dropping one item makes a successful-looking paste misleading.
@MainActor
struct CaptureGalleryClipboard {
    private struct Target: Equatable {
        let id: UUID
        let revision: Int
        let url: URL?

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            revision = entry.imageRevision
            url = entry.fileURL
        }
    }

    private let entries: [CaptureHistoryEntry]
    private let targets: [Target]

    init(_ entries: [CaptureHistoryEntry]) {
        self.entries = entries
        targets = entries.map(Target.init)
    }

    func matches(_ current: [CaptureHistoryEntry]) -> Bool {
        !targets.isEmpty && current.map(Target.init) == targets
    }

    /// Decode and encode one image at a time off the UI thread. The cumulative
    /// limit applies to PNG data, not to URLs for already-saved files.
    func prepare(imageBudget: Int = 64 * 1_024 * 1_024) async throws -> [NSPasteboardWriting] {
        guard !entries.isEmpty else { throw CaptureError.cancelled }
        var objects: [NSPasteboardWriting] = []
        var remaining = imageBudget
        let profile = CaptureSettings.colorProfile
        let tooLarge = CaptureError.captureFailed("Copy fewer captures at a time, or save them first.")
        for entry in entries {
            try Task.checkCancellation()
            if entry.kind == .videoRecording {
                guard let movie = entry.playableVideoURL else {
                    throw CaptureError.captureFailed("A selected recording is missing. Nothing was copied.")
                }
                objects.append(movie as NSURL)
                continue
            }
            if let url = entry.fileURL, url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) {
                objects.append(url as NSURL)
                continue
            }
            // One decoded capture must fit the history's default 192 MiB budget.
            guard remaining > 0, entry.pixelWidth > 0, entry.pixelHeight > 0,
                  entry.pixelWidth <= (192 * 1_024 * 1_024 / 4) / entry.pixelHeight else { throw tooLarge }
            let image = await entry.loadImage()
            guard image.width == entry.pixelWidth, image.height == entry.pixelHeight else {
                throw CaptureError.captureFailed("A selected image is unavailable. Nothing was copied.")
            }
            let result = CaptureResult(image: image, globalRect: .zero, scale: entry.scale, kind: entry.kind)
            let data = try await Task.detached(priority: .userInitiated) {
                try ScreenCaptureService.shared.encode(result, format: .png, quality: 1, colorProfile: profile)
            }.value
            guard data.count <= remaining else { throw tooLarge }
            remaining -= data.count
            let item = NSPasteboardItem()
            guard item.setData(data, forType: .png) else { throw CaptureError.encodeFailed }
            objects.append(item)
        }
        return objects
    }
}
