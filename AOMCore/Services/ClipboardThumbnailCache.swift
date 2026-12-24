import Foundation
import ImageIO
import os

/// Decode bounded previews off the UI thread; selection never decodes full clipboard images.
public final class ClipboardThumbnailCache: @unchecked Sendable {
    public static let shared = ClipboardThumbnailCache()
    public final class Preview: NSObject, @unchecked Sendable {
        public let image: CGImage?
        public let dimensions: String
        public init(image: CGImage?, dimensions: String) { self.image = image; self.dimensions = dimensions }
    }
    private let cache: NSCache<NSString, Preview>
    private let queue: DispatchQueue
    /// 9.3.1: the pictures go three minutes after the last look at one. Up to
    /// 48 MB of them stayed for as long as macOS had memory to spare.
    public static let idleSeconds: Double = 180
    private let idle: ClipboardIdleClear

    public init(queue: DispatchQueue = DispatchQueue(label: "com.kyw.allofmacos.clipboard-thumbnails", qos: .userInitiated)) {
        self.queue = queue
        let cache = NSCache<NSString, Preview>()
        cache.totalCostLimit = 48 * 1024 * 1024
        cache.countLimit = 150
        self.cache = cache
        idle = ClipboardIdleClear(after: Self.idleSeconds) { cache.removeAllObjects() }
    }

    /// A cancelled request skips queued work and discards results from an
    /// ImageIO call already underway (ImageIO itself isn't interruptible).
    public func cancellablePreview(id: UUID, revision: UUID? = nil, data: Data) async -> Preview? {
        await cancellablePreview(id: id, revision: revision, maximumPixels: 600, load: { data })
    }

    /// The original bytes are read only on a miss on the bounded worker.
    /// This matters for a vault-backed image even when its preview is tiny.
    public func cancellablePreview(id: UUID, revision: UUID? = nil, maximumPixels: Int,
                                   load: @escaping @Sendable () -> Data?) async -> Preview? {
        guard !Task.isCancelled else { return nil }
        idle.touch()
        let pixels = min(max(1, maximumPixels), 600)
        let key = "\(id.uuidString):\((revision ?? id).uuidString):\(pixels)"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let preview: Preview? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    guard !cancelled.withLock({ $0 }) else { continuation.resume(returning: nil); return }
                    if let cached = cache.object(forKey: key as NSString) { continuation.resume(returning: cached); return }
                    guard let data = load(), !cancelled.withLock({ $0 }) else { continuation.resume(returning: nil); return }
                    var image: CGImage?
                    var dimensions = "Image"
                    if !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) {
                        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                           let width = properties[kCGImagePropertyPixelWidth] as? Int,
                           let height = properties[kCGImagePropertyPixelHeight] as? Int {
                            dimensions = "\(width) × \(height)"
                        }
                        guard !cancelled.withLock({ $0 }) else { continuation.resume(returning: nil); return }
                        image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: pixels,
                            kCGImageSourceShouldCacheImmediately: true
                        ] as CFDictionary)
                    }
                    let result = Preview(image: image, dimensions: dimensions)
                    let didCache = cancelled.withLock { didCancel -> Bool in
                        guard !didCancel else { return false }
                        cache.setObject(result, forKey: key as NSString, cost: (image?.bytesPerRow ?? 0) * (image?.height ?? 0))
                        return true
                    }
                    continuation.resume(returning: didCache ? result : nil)
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
        return Task.isCancelled ? nil : preview
    }
}

extension ClipboardThumbnailCache {
    /// An image item's preview. 9.2: its file is read, decrypted and checked
    /// only when the picture isn't here yet; every card did that first and
    /// asked afterwards. Nil when the image can't be read, or the asker left.
    public func preview(of entry: ClipboardEntry, maximumPixels: Int = 600) async -> Preview? {
        await cancellablePreview(id: entry.id, revision: entry.contentVersion, maximumPixels: maximumPixels,
                                 load: { entry.imageData(caching: false) })
    }
}
