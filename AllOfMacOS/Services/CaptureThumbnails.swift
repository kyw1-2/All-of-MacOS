import AOMCore
import AppKit
import SwiftUI

/// The small pictures of captures (9.2): 640 pixels at the longer side, made
/// off the main thread and kept apart from the full bitmaps. An evicted
/// capture's card used to unpack its whole PNG on the main thread each time
/// it was drawn, and kept nothing of it.
enum CaptureThumbnails {
    /// 9.4: 480 before; the gallery draws them as large as its line, without a
    /// well around them.
    static let side: CGFloat = 640

    /// How long the longer side is. A page scrolled over many screens keeps
    /// enough of its width to be read, not a strip of it.
    static func longest(width: CGFloat, height: CGFloat) -> CGFloat {
        let long = max(width, height), short = min(width, height)
        guard short > 0 else { return side }
        return min(long, max(side, min(side * 2, side * 0.45 * long / short)))
    }

    /// About a megabyte each. macOS empties it when memory runs short.
    /// 9.3.1: and it is emptied three minutes after the last look at one. Up to
    /// 60 MB stayed all day after one look at the gallery or the strip.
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

    private static let idle = ClipboardIdleClear(after: 180) { CaptureThumbnails.removeAll() }

    static func cached(_ key: String) -> NSImage? {
        guard let image = cache.object(forKey: key as NSString) else { return nil }
        idle.touch()
        return image
    }

    static func keep(_ image: NSImage, for key: String) {
        idle.touch()
        cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height) * 4)
    }

    static func removeAll() { cache.removeAllObjects() }

    /// Any thread.
    static func make(from image: CGImage) -> NSImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(1, longest(width: width, height: height) / max(width, height))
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
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let limit = longest(width: facts?[kCGImagePropertyPixelWidth] as? CGFloat ?? 0, height: facts?[kCGImagePropertyPixelHeight] as? CGFloat ?? 0)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(limit),
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
    }
}

/// A capture's small picture in its own shape; clear until it is there, so a
/// card keeps its place while its picture is made. 9.3.1: it holds the picture it
/// shows. One it found in the cache was only there, and a card drawn again after
/// the cache let go of it stayed empty.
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
        let image = made?.key == key ? made?.image : CaptureThumbnails.cached(key)
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(interpolation) } else { Color.clear }
        }
        .aspectRatio(aspect, contentMode: contentMode)
        .task(id: key) {
            guard made?.key != key, let picture = await entry.loadThumbnail(), !Task.isCancelled else { return }
            made = (entry.thumbnailKey, picture)
        }
    }
}
