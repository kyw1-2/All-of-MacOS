import AppKit
import AOMCore

/// A multi-copy is prepared in gallery order, with no pasteboard side effects.
/// Fail the whole request if any recording is missing: copying a poster or
/// silently dropping one item makes a successful-looking paste misleading.
@MainActor
struct CaptureGalleryClipboard {
    private struct Target: Equatable {
        let id: UUID
        let object: ObjectIdentifier
        let revision: Int
        let association: URL?
        let fileIdentity: String?
        let url: URL?

        init(_ entry: CaptureHistoryEntry) {
            id = entry.id
            object = ObjectIdentifier(entry)
            revision = entry.imageRevision
            association = entry.fileURL
            fileIdentity = entry.fileIdentity
            url = entry.currentCaptureURL
        }
    }

    private let entries: [CaptureHistoryEntry]
    private let targets: [Target]

    init(_ entries: [CaptureHistoryEntry]) {
        self.entries = entries
        targets = entries.map(Target.init)
    }

    /// Called immediately before committing to the pasteboard. Re-resolve
    /// every file, including ones prepared before another image suspended.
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
        for (entry, target) in zip(entries, targets) {
            try Task.checkCancellation()
            if let url = target.url {
                objects.append(url as NSURL)
                continue
            }
            guard entry.kind != .videoRecording else {
                throw CaptureError.captureFailed("A selected recording is missing or unverified. Nothing was copied.")
            }
            // One decoded capture must fit the history's default 192 MiB budget.
            guard remaining > 0, entry.pixelWidth > 0, entry.pixelHeight > 0,
                  entry.pixelWidth <= (192 * 1_024 * 1_024 / 4) / entry.pixelHeight else { throw tooLarge }
            let image = try await entry.readImage()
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
