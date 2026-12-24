import AppKit
import CryptoKit
import Foundation

/// An item preserves each pasteboard representation so pasting an image, file,
/// or formatted document does not silently turn it into its text preview.
public struct ClipboardEntry: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case text, link, image, file, color
        public var displayName: String { rawValue.capitalized }
        public var symbol: String {
            switch self {
            case .text: return "text.alignleft"
            case .link: return "link"
            case .image: return "photo"
            case .file: return "doc"
            case .color: return "paintpalette"
            }
        }
    }

    public var id: UUID
    public var title: String
    public var text: String?
    public var kind: Kind
    public var sourceName: String?
    public var sourceBundleID: String?
    public var createdAt: Date
    public var lastCopiedAt: Date
    public var pinboardIDs: Set<UUID>
    public var items: [[String: Data]]
    /// Optional fields keep older clipboard archives readable. OCR stays on device.
    public var recognizedText: String?
    public var recognizedImageDigest: String?
    /// Lines of `recognizedText` with their place in the image (unit boxes,
    /// top-left origin), for highlighting matches and reading a region.
    /// Absent for images indexed before 3.3.3 until their preview opens.
    public var recognizedLines: [ClipboardOCRLine]? {
        get { ocr?.lines }
        set { ocr = newValue.map(ClipboardOCRText.init) }
    }
    private var ocr: ClipboardOCRText? = nil
    /// Set on entries created by `ClipboardStore.duplicate(entryID:)`. It marks
    /// a user-made "Copy" so a later copy of the *original* content is credited
    /// to the original during de-duplication instead of to the copy.
    public var duplicatedFrom: UUID? = nil
    /// Changes only when the payload is edited, never for selection/pinning/OCR.
    /// Optional so older archives retain their original schema compatibility.
    public var contentRevision: UUID? = nil
    public var contentVersion: UUID { contentRevision ?? id }
    /// 7.22: the item leaves history (pinned or not) once this passes. Set
    /// from the card's Expire menu; nil keeps the history limits in charge.
    public var expiresAt: Date? = nil
    /// 7.22: "Paste Once" — the item is deleted (undoably) right after it is
    /// pasted or copied out, and the system clipboard is cleared a minute
    /// later if it still holds that copy.
    public var burnAfterPaste: Bool? = nil
    public var pastesOnce: Bool { burnAfterPaste ?? false }
    /// 8.17 (utility spec v2, U02, after Pastebot's notes and CopyQ's notes
    /// and tags): why the item was kept, and the person's own tags. Separate
    /// from the content, so editing the text keeps them. Optional so older
    /// archives read as "no note, no tags"; stored inside the encrypted archive.
    public var note: String? = nil
    public var tags: [String]? = nil
    public var tagList: [String] { tags ?? [] }
    public var hasNote: Bool { !(note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The names in the archive, one for each stored property: one that is
    /// missing here is not saved. (`ocr` has a name of its own since 9.3.1.)
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, title, text, kind, sourceName, sourceBundleID, createdAt, lastCopiedAt, pinboardIDs, items
        case recognizedText, recognizedImageDigest, ocr = "recognizedLines", duplicatedFrom, contentRevision
        case expiresAt, burnAfterPaste, note, tags
    }

    /// Whether two states of an item look the same on a card, without comparing
    /// the payload: `contentVersion` says when that changed.
    public func looksLike(_ other: ClipboardEntry) -> Bool {
        id == other.id && contentVersion == other.contentVersion && title == other.title && kind == other.kind
            && sourceName == other.sourceName && sourceBundleID == other.sourceBundleID && lastCopiedAt == other.lastCopiedAt
            && pinboardIDs == other.pinboardIDs && expiresAt == other.expiresAt && burnAfterPaste == other.burnAfterPaste
            && note == other.note && tags == other.tags && recognizedImageDigest == other.recognizedImageDigest
            && recognizedText == other.recognizedText && ocr?.count == other.ocr?.count
    }

    /// True once `expiresAt` has passed.
    public func hasExpired(at now: Date) -> Bool { expiresAt.map { $0 <= now } ?? false }

    public init(id: UUID = UUID(), title: String, text: String? = nil, kind: Kind = .text,
         sourceName: String? = nil, sourceBundleID: String? = nil, createdAt: Date = Date(),
         lastCopiedAt: Date? = nil, pinboardIDs: Set<UUID> = [], items: [[String: Data]]) {
        self.id = id
        self.title = title
        self.text = text
        self.kind = kind
        self.sourceName = sourceName
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
        self.lastCopiedAt = lastCopiedAt ?? createdAt
        self.pinboardIDs = pinboardIDs
        self.items = items
        self.recognizedText = nil
        self.recognizedImageDigest = nil
    }

    public var previewText: String {
        if let text, !text.isEmpty { return String(text.prefix(4_000)) }
        let files = fileURLs
        if !files.isEmpty { return files.map(\.lastPathComponent).joined(separator: "\n") }
        return title
    }

    private static let imageTypes = [NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue,
                                     "public.jpeg", "public.heic", "org.webmproject.webp", "com.compuserve.gif"]

    /// Metadata only: a row may have an image beside file URLs or text.
    public var hasImageRepresentation: Bool {
        items.contains { item in Self.imageTypes.contains { item[$0] != nil } }
    }

    /// The kind of picture `imageData` gives.
    public var imageType: String? {
        for item in items { if let type = Self.imageTypes.first(where: { item[$0] != nil }) { return type } }
        return nil
    }

    public var imageData: Data? { imageData(caching: true) }

    /// `caching: false` for one-pass work over many items (the OCR backlog, 7.31).
    public func imageData(caching: Bool) -> Data? {
        for item in items {
            for type in Self.imageTypes {
                // 7.29: a payload kept in its blob is read back here.
                if let data = item[type] { return ClipboardBlobVault.shared.resolve(data, caching: caching) }
            }
        }
        return nil
    }

    /// File URLs are references. Capturing a copy operation must never read,
    /// upload, or duplicate the contents of the referenced files.
    public var fileURLs: [URL] {
        items.compactMap { item in
            guard let data = item[NSPasteboard.PasteboardType.fileURL.rawValue],
                  let string = String(data: data, encoding: .utf8),
                  let url = URL(string: string), url.isFileURL else { return nil }
            return url
        }
    }

    /// 7.29: a payload kept in its blob counts its real size.
    public var byteCount: Int { items.reduce(0) { total, item in total + item.values.reduce(0) { $0 + ClipboardBlobVault.size(of: $1) } } }

    /// Length prefixes and sorted type names make the digest independent of
    /// dictionary iteration order without conflating item boundaries.
    /// 7.29: each payload enters as its size and SHA-256, so an entry whose
    /// payloads wait in their blobs (lazy references carry both) has the same
    /// digest as when they were in memory — de-duplication still matches.
    public var payloadDigest: String {
        var hash = SHA256()
        func append(_ data: Data) {
            var count = UInt64(data.count).bigEndian
            withUnsafeBytes(of: &count) { hash.update(data: Data($0)) }
            hash.update(data: data)
        }
        for item in items {
            var count = UInt64(item.count).bigEndian
            withUnsafeBytes(of: &count) { hash.update(data: Data($0)) }
            for key in item.keys.sorted() {
                append(Data(key.utf8))
                let value = item[key]!
                let (name, size) = ClipboardBlobVault.parse(value) ?? (value.sha256Hex, value.count)
                append(Data("\(size):\(name)".utf8))
            }
        }
        return hash.finalize().hex
    }

    public static func captured(items: [[String: Data]], sourceName: String?, sourceBundleID: String?, at date: Date) -> ClipboardEntry {
        let strings = items.compactMap { item -> String? in
            for type in [NSPasteboard.PasteboardType.string.rawValue, NSPasteboard.PasteboardType.URL.rawValue] {
                if let data = item[type], let value = String(data: data, encoding: .utf8) { return value }
            }
            if let data = item["public.utf16-external-plain-text"],
               let value = String(data: data, encoding: .utf16) { return value }
            if let data = item[NSPasteboard.PasteboardType.color.rawValue],
               let color = NSColor(pasteboardPropertyList: data, ofType: .color),
               let hex = ClipboardColorEditor.hexString(color) { return hex }
            // Some editors expose RTF/RTFD without a plain-text representation.
            // Keep the original payload while making it searchable/plain-pasteable.
            for (type, format) in [(NSPasteboard.PasteboardType.rtf, NSAttributedString.DocumentType.rtf),
                                   (.rtfd, .rtfd)] {
                if let data = item[type.rawValue],
                   let value = try? NSAttributedString(data: data, options: [.documentType: format], documentAttributes: nil) {
                    return value.string
                }
            }
            return nil
        }
        let text = strings.isEmpty ? nil : strings.joined(separator: "\n")
        var entry = ClipboardEntry(title: "Clipboard Item", text: text, sourceName: sourceName,
                                   sourceBundleID: sourceBundleID, createdAt: date, items: items)
        let files = entry.fileURLs
        if !files.isEmpty {
            entry.kind = .file
            entry.title = files.map(\.lastPathComponent).joined(separator: ", ")
        } else if entry.hasImageRepresentation {  // 8.19 perf: a presence test, not a blob read
            entry.kind = .image
            entry.title = "Image"
        } else if let text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if isColor(trimmed) { entry.kind = .color } else if isLink(trimmed) { entry.kind = .link }
            let line = trimmed.prefix(100).prefix { !$0.isNewline }
            entry.title = line.isEmpty ? "Text" : String(line)
        }
        return entry
    }

    // 9.3.1: answered from the start of the text. A long one was searched for
    // a colour, read as an address and cut into all its lines for the first,
    // with every copy.

    private static func isColor(_ trimmed: String) -> Bool {
        guard trimmed.utf8.count <= 40 else { return false }
        return trimmed.range(of: "^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$", options: .regularExpression) != nil
            || ClipboardColorEditor.rgbColor(trimmed) != nil
    }

    private static func isLink(_ trimmed: String) -> Bool {
        guard let colon = trimmed.utf8.prefix(7).firstIndex(of: UInt8(ascii: ":")),
              ["https", "http", "mailto"].contains(trimmed[..<colon].lowercased()),
              !trimmed.contains(where: \.isWhitespace) else { return false }
        return URL(string: trimmed) != nil
    }
}

public struct ClipboardPinboard: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID = UUID()
    public var name: String
    public var color: String = "blue"
    /// Optional for archives created before manual pinboard ordering.
    public var itemOrder: [UUID]? = nil
    /// 8.9 (R-242): a locked pinboard opens only after Touch ID or the login
    /// password, and its items stay out of history, search, the launcher,
    /// suggestions and MCP. Optional, so older archives read as unlocked.
    public var isLocked: Bool? = nil

    public init(id: UUID = UUID(), name: String, color: String = "blue", itemOrder: [UUID]? = nil,
                isLocked: Bool? = nil) {
        self.id = id; self.name = name; self.color = color; self.itemOrder = itemOrder
        self.isLocked = isLocked
    }
}

/// One line of text recognised in an image item. `box` is normalised to the
/// image (0…1) with a top-left origin, independent of any preview size.
public struct ClipboardOCRLine: Codable, Equatable, Sendable {
    public var text: String
    public var box: CGRect

    public init(text: String, box: CGRect) { self.text = text; self.box = box }
}

/// 9.3.1: the recognised lines as they are kept, their letters in one buffer.
/// A history of screenshots has tens of thousands of lines, and each was a
/// piece of memory of its own all day, for a search that shows where it found
/// something in a picture. Saved as the list of lines it always was.
struct ClipboardOCRText: Codable, Equatable, Sendable {
    private let letters: [UInt8]
    /// Where each line ends in `letters`.
    private let ends: [UInt32]
    private let boxes: [CGRect]

    var count: Int { boxes.count }

    init(_ lines: [ClipboardOCRLine]) {
        var letters: [UInt8] = [], ends: [UInt32] = []
        letters.reserveCapacity(lines.reduce(0) { $0 + $1.text.utf8.count })
        ends.reserveCapacity(lines.count)
        for line in lines {
            letters.append(contentsOf: line.text.utf8)
            ends.append(UInt32(letters.count))
        }
        self.letters = letters
        self.ends = ends
        boxes = lines.map(\.box)
    }

    var lines: [ClipboardOCRLine] {
        var start = 0
        return zip(ends, boxes).map { end, box in
            defer { start = Int(end) }
            return ClipboardOCRLine(text: String(decoding: letters[start..<Int(end)], as: UTF8.self), box: box)
        }
    }

    init(from decoder: Decoder) throws { self.init(try [ClipboardOCRLine](from: decoder)) }
    func encode(to encoder: Encoder) throws { try lines.encode(to: encoder) }
}
