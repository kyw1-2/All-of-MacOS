import AppKit
import Foundation
import ImageIO

/// Keeps full-clip statistics and bounded preview decoding off the input loop.
/// Cached immutable render content includes attributed text; its UTF-16 size
/// contributes to the cache budget. Original image bytes are not retained.
public final class ClipboardPreviewCache: @unchecked Sendable {
    public static let shared = ClipboardPreviewCache()

    public final class Content: NSObject, @unchecked Sendable {
        public let summary: String
        public let characterCount: Int?
        public let image: CGImage?
        public let attributedText: NSAttributedString?

        public init(summary: String, characterCount: Int?, image: CGImage?, attributedText: NSAttributedString? = nil) {
            self.summary = summary
            self.characterCount = characterCount
            self.image = image
            self.attributedText = attributedText
        }
    }

    private let cache: NSCache<NSString, Content>
    private let counts = NSCache<NSString, NSNumber>()
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.clipboard-preview", qos: .userInitiated)
    /// 9.3.1: previews go after two minutes without a look at one. NSCache lets
    /// go only when memory runs short, so up to 64 MB of them stayed all day.
    private let idle: ClipboardIdleClear

    private init() {
        let cache = NSCache<NSString, Content>()
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 200
        self.cache = cache
        idle = ClipboardIdleClear(after: 120) { cache.removeAllObjects() }
        counts.countLimit = 2_000
    }

    /// How many characters a text clip has, by itself. 9.2: a card that shows
    /// the number had the whole preview made for it, the formatted text
    /// included, and kept for as long as there was room.
    public func characterCount(of entry: ClipboardEntry) async -> Int? {
        let key = "\(entry.id.uuidString):\(entry.contentVersion.uuidString)" as NSString
        if let known = counts.object(forKey: key) { return known.intValue }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                let count = entry.text?.count
                if let count { counts.setObject(NSNumber(value: count), forKey: key) }
                continuation.resume(returning: count)
            }
        }
    }

    public func content(for entry: ClipboardEntry) async -> Content {
        let key = "\(entry.id.uuidString):\(entry.contentVersion.uuidString)" as NSString
        idle.touch()
        if let cached = cache.object(forKey: key) { return cached }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                if let cached = cache.object(forKey: key) {
                    continuation.resume(returning: cached)
                    return
                }
                let result = Self.makeContent(for: entry)
                let cost = (result.image?.bytesPerRow ?? 0) * (result.image?.height ?? 0)
                    + result.summary.utf8.count + (result.attributedText?.length ?? 0) * 2
                cache.setObject(result, forKey: key, cost: cost)
                continuation.resume(returning: result)
            }
        }
    }

    private static func makeContent(for entry: ClipboardEntry) -> Content {
        var image: CGImage?
        var dimensions: String?
        if let data = entry.imageData(caching: false), !data.isEmpty,
           let source = CGImageSourceCreateWithData(data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary) {
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = properties[kCGImagePropertyPixelWidth] as? Int,
               let height = properties[kCGImagePropertyPixelHeight] as? Int {
                dimensions = "\(width) × \(height) pixels"
            }
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_200,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }

        let summary: String
        let characterCount: Int?
        let attributedText: NSAttributedString?
        if let text = entry.text {
            let counts = Self.summary(of: text)
            summary = counts.line
            characterCount = counts.characters
            if let rtf = entry.payload(NSPasteboard.PasteboardType.rtf.rawValue),
               let rich = try? NSAttributedString(data: rtf,
                    options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil),
               rich.string == text {
                attributedText = rich
            } else {
                attributedText = NSAttributedString(string: text,
                    attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
            }
        } else {
            characterCount = nil
            attributedText = nil
            let files = entry.fileURLs
            if !files.isEmpty { summary = Self.counted(files.count, "file") }
            else { summary = dimensions ?? entry.kind.displayName }
        }
        return Content(summary: summary, characterCount: characterCount, image: image, attributedText: attributedText)
    }

    /// "24 characters · 4 words · 1 line".
    public static func summary(of text: String) -> (line: String, characters: Int) {
        var characters = 0, words = 0, lines = text.isEmpty ? 0 : 1
        var inWord = false
        // Stream graphemes once, without allocating arrays of every word
        // and line. CRLF is one line break, as it is one Character.
        for character in text {
            characters += 1
            if character.isNewline { lines += 1 }
            if character.isWhitespace { inWord = false }
            else if !inWord { words += 1; inWord = true }
        }
        return ([counted(characters, "character"), counted(words, "word"), counted(lines, "line")].joined(separator: " · "), characters)
    }

    /// "1 line", "2 lines" (3.4.0: the summary said "1 lines" and "1 file(s)").
    public static func counted(_ count: Int, _ noun: String) -> String {
        "\(count.formatted()) \(count == 1 ? noun : noun + "s")"
    }
}
