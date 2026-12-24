import AppKit

/// 7.30 (modularization / memory pass): one cache for the Finder's file
/// icons and Quick Look thumbnails. Before, the Files page and the shelf
/// each kept a dictionary that cleared all its entries at once when full
/// (and Automation kept an unused app-icon cache, now removed).
/// `NSCache` drops entries under memory pressure and keeps at most
/// `countLimit`; icons are cheap to read again.
///
/// 9.3.1: they go when no list has asked for one in a while. After one look
/// at a folder of photos its thumbnails stayed until AOM quit.
public enum AOMIconCache {
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        cache.name = "AOMIconCache.icons"
        return cache
    }()

    private static let thumbnails: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 200
        cache.name = "AOMIconCache.thumbnails"
        return cache
    }()

    // Whatever still shows a picture keeps that one.
    private static let iconsIdle = ClipboardIdleClear(after: 600) { icons.removeAllObjects() }
    private static let thumbnailsIdle = ClipboardIdleClear(after: 180) { thumbnails.removeAllObjects() }

    /// The icon of the file or folder at `path`.
    public static func file(_ path: String) -> NSImage {
        iconsIdle.touch()
        let key = "file:\(path)" as NSString
        if let cached = icons.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons.setObject(image, forKey: key)
        return image
    }

    /// The icon of the app with this bundle ID, if it is installed.
    public static func app(_ bundleID: String) -> NSImage? {
        iconsIdle.touch()
        let key = "app:\(bundleID)" as NSString
        if let cached = icons.object(forKey: key) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = file(url.path)
        icons.setObject(image, forKey: key)
        return image
    }

    public static func thumbnail(forKey key: String) -> NSImage? {
        thumbnailsIdle.touch()
        return thumbnails.object(forKey: key as NSString)
    }

    public static func setThumbnail(_ image: NSImage, forKey key: String) {
        thumbnailsIdle.touch()
        thumbnails.setObject(image, forKey: key as NSString)
    }

    /// Tests and diagnostics.
    public static func removeAll() { icons.removeAllObjects(); thumbnails.removeAllObjects() }
}
