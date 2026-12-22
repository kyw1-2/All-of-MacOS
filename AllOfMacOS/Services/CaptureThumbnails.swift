import AOMCore
import AppKit
import SwiftUI

/// The small pictures of captures (9.2): 480 pixels at the longer side, made
/// off the main thread and kept apart from the full bitmaps. An evicted
/// capture's card used to unpack its whole PNG on the main thread each time
/// it was drawn, and kept nothing of it.
enum CaptureThumbnails {
    static let side: CGFloat = 480

    /// About half a megabyte each. macOS empties it when memory runs short.
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 60 * 1_024 * 1_024
        return cache
    }()

    /// A few at a time, so a page of cards fills quickly and a scroll past
    /// them leaves no queue behind.
    static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.kyw.allofmacos.capture-thumbnails"
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func cached(_ key: String) -> NSImage? { cache.object(forKey: key as NSString) }

    static func keep(_ image: NSImage, for key: String) {
        cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height) * 4)
    }

    static func removeAll() { cache.removeAllObjects() }

    /// Any thread.
    static func make(from image: CGImage) -> NSImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(1, side / max(width, height))
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
        // Without memory for the small one, the large one drawn small.
        guard let context = AOMBitmap.context(width: Int(size.width), height: Int(size.height)) else {
            return NSImage(cgImage: image, size: NSSize(width: width, height: height))
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        guard let small = context.makeImage() else { return NSImage(cgImage: image, size: NSSize(width: width, height: height)) }
        return NSImage(cgImage: small, size: size)
    }

    /// Straight from the PNG, without the full bitmap in between.
    static func make(from url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(side),
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
    }
}

/// A capture's small picture in its own shape; clear until it is there, so a
/// card keeps its place while its picture is made.
struct CaptureThumbnailView: View {
    let entry: CaptureHistoryEntry
    var interpolation: Image.Interpolation = .medium
    var contentMode: ContentMode = .fit
    @State private var made: (key: String, image: NSImage)?

    private var aspect: CGFloat {
        entry.pixelWidth > 0 && entry.pixelHeight > 0 ? CGFloat(entry.pixelWidth) / CGFloat(entry.pixelHeight) : 1
    }

    var body: some View {
        let key = entry.thumbnailKey
        let image = CaptureThumbnails.cached(key) ?? (made?.key == key ? made?.image : nil)
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(interpolation) } else { Color.clear }
        }
        .aspectRatio(aspect, contentMode: contentMode)
        .task(id: key) {
            guard image == nil, let picture = await entry.loadThumbnail(), !Task.isCancelled else { return }
            made = (entry.thumbnailKey, picture)
        }
    }
}
