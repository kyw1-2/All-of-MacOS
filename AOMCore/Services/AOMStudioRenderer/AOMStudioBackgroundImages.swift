import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

/// Background pictures for the Studio canvas, decoded once (down-sampled to
/// at most 4096 px) and shared by the preview and the export threads.
public enum AOMStudioBackgroundImages {
    public static let maximumPixels = 4096
    private static let lock = NSLock()
    // Keep recent backgrounds without flushing every image at capacity.
    // This bounds retained decoded pixels, not the renderer's GPU allocations.
    public static let maximumCachedBytes = 96 * 1024 * 1024
    private static var cache = emptyCache()
    private static func emptyCache() -> BoundedLRUCache<String, CIImage> { .init(countLimit: 4, costLimit: maximumCachedBytes) }
    private static var unreadable = BoundedLRUCache<String, Bool>(countLimit: 64)

    public static func image(atPath path: String) -> CIImage? {
        guard path.hasPrefix("/"), path.utf8.count <= 4096 else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let image = cache[path] { return image }
        if unreadable[path] != nil { return nil }
        // 7.27: a regular file of at most 50 MB (a FIFO or device path in a
        // project would block the decoder).
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true, (values?.fileSize ?? .max) <= 50_000_000 else {
            unreadable[path] = true
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary) else {
            unreadable[path] = true
            return nil
        }
        var maximumSide = maximumPixels
        var picture: CGImage?
        // High-bit-depth images can exceed the budget even at 4096 px.
        // Reduce those before caching, so exports do not decode the same
        // uncacheable image again for every video frame.
        for _ in 0..<4 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumSide
            ]
            guard let candidate = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  candidate.width > 0, candidate.height > 0 else { break }
            if candidate.bytesPerRow <= maximumCachedBytes / candidate.height {
                picture = candidate
                break
            }
            maximumSide = max(1, maximumSide / 2)
        }
        guard let picture else {
            unreadable[path] = true
            return nil
        }
        let image = CIImage(cgImage: picture)
        cache.insert(image, forKey: path, cost: picture.bytesPerRow * picture.height)
        return image
    }

    /// Nothing is drawn with them just now.
    static func forgetPictures() {
        lock.lock(); defer { lock.unlock() }
        cache = emptyCache()
    }

    /// Forget a path, so a file chosen again (or replaced) is read afresh.
    public static func invalidate(_ path: String?) {
        guard let path else { return }
        lock.lock(); defer { lock.unlock() }
        cache.removeValue(forKey: path)
        unreadable.removeValue(forKey: path)
    }
}
