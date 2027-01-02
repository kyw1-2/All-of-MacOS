import Foundation
import zlib

/// 9.4 (B5): what is inside a zip or tar, as a page for Quick Look. Only the
/// list is read, nothing is unpacked. Built into the preview extension too, so
/// it needs little of the rest of AOM.
public struct ArchivePage: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var path: String
        public var size: Int64
        public var modified: Date?
        public var isFolder = false
        /// Its name can be read, its contents only with the password.
        public var isProtected = false

        public init(path: String, size: Int64, modified: Date?, isFolder: Bool = false, isProtected: Bool = false) {
            (self.path, self.size, self.modified, self.isFolder, self.isProtected) = (path, size, modified, isFolder, isProtected)
        }
    }

    /// At most this many are shown.
    public static let most = 5_000

    public var rows: [Row] = []
    /// Of all of them, the shown ones included.
    public var files = 0
    public var size: Int64 = 0
    /// The rest of a compressed tar wasn't read: it has no list to look in.
    public var isUnfinished = false
    /// It is cut off or damaged after the rows read.
    public var isDamaged = false

    public init() {}

    public mutating func add(_ row: Row) {
        if !row.isFolder {
            files += 1
            let sum = size.addingReportingOverflow(max(0, row.size))
            size = sum.overflow ? Int64.max : sum.partialValue
        }
        if rows.count < Self.most { rows.append(row) }
    }

    // MARK: Reading

    /// Blocking. `patience`: how long a compressed tar is read for.
    public static func read(_ url: URL, patience: TimeInterval = 2.5) throws -> ArchivePage {
        try read(url, patience: patience, clock: { ProcessInfo.processInfo.systemUptime })
    }

    /// An injected monotonic clock lets the budget be tested independently
    /// of CPU or disk speed.
    static func read(_ url: URL, patience: TimeInterval, clock: @escaping () -> TimeInterval) throws -> ArchivePage {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let start = [UInt8](try handle.read(upToCount: 4) ?? Data())
        try handle.seek(toOffset: 0)
        if start.starts(with: [0x1F, 0x8B]) {
            let started = clock()
            let timeIsUp = { clock() - started >= max(0, patience) }
            let gzip = try TarGzip(handle, timeIsUp: timeIsUp)
            defer { gzip.close() }
            return try tar(gzip, timeIsUp: timeIsUp)
        }
        if start.starts(with: [0x50, 0x4B]) {
            var page = ArchivePage()
            for entry in try ZipArchive.entries(of: url) {
                page.add(Row(path: entry.path, size: entry.size, modified: entry.modified, isFolder: entry.isDirectory,
                             isProtected: entry.unsupported?.hasPrefix("Password") == true))
            }
            return page
        }
        return try tar(TarFile(handle), timeIsUp: { false })
    }

    public enum Failure: Error, Equatable { case notRead }

    static func tar(_ source: TarSource, timeIsUp: () -> Bool) throws -> ArchivePage {
        var page = ArchivePage()
        var longName: String?, longSize: Int64?
        do {
            while true {
                if timeIsUp() { throw TarReadLimit.reached }
                // Some tools leave the end marker out.
                guard let block = try source.read(512), !block.isEmpty else {
                    if page.rows.isEmpty { throw Failure.notRead }
                    break
                }
                guard block.count == 512 else { throw Failure.notRead }
                if block.allSatisfy({ $0 == 0 }) { break }
                guard isHeader(block) else { throw Failure.notRead }
                let kind = block[156]
                var size = number(block[124..<136])
                func body() throws -> [UInt8] {
                    guard size >= 0, size <= 1 << 20, let bytes = try source.read(Int(size)),
                          bytes.count == Int(size) else { throw Failure.notRead }
                    try source.skip(padding(size))
                    return bytes
                }
                switch kind {
                case UInt8(ascii: "L"):
                    longName = text(try body())
                    continue
                case UInt8(ascii: "x"):
                    let facts = pax(try body())
                    longName = facts["path"] ?? longName
                    longSize = facts["size"].flatMap(Int64.init) ?? longSize
                    continue
                case UInt8(ascii: "g"), UInt8(ascii: "K"):
                    _ = try body()
                    continue
                default: break
                }
                if let longSize { size = longSize }
                guard size >= 0 else { throw Failure.notRead }
                let prefix = block[257..<262].elementsEqual("ustar".utf8) ? text(Array(block[345..<500])) : ""
                let short = text(Array(block[0..<100]))
                let path = longName ?? (prefix.isEmpty ? short : prefix + "/" + short)
                (longName, longSize) = (nil, nil)
                let isFolder = kind == UInt8(ascii: "5") || path.hasSuffix("/")
                // macOS's own notes about the file that follows.
                let name = path.split(separator: "/").last ?? ""
                if !name.hasPrefix("._"), !path.isEmpty, path != "./" {
                    page.add(Row(path: path.hasPrefix("./") ? String(path.dropFirst(2)) : path, size: isFolder ? 0 : size,
                                 modified: Date(timeIntervalSince1970: TimeInterval(number(block[136..<148]))), isFolder: isFolder))
                }
                // Links and folders have no bytes of their own, whatever they say.
                if ![UInt8(ascii: "1"), UInt8(ascii: "2"), UInt8(ascii: "5")].contains(kind) {
                    let padded = size.addingReportingOverflow(padding(size))
                    guard !padded.overflow else { throw Failure.notRead }
                    try source.skip(padded.partialValue)
                }
            }
        } catch TarReadLimit.reached {
            page.isUnfinished = true
        } catch Failure.notRead where !page.rows.isEmpty {
            // Cut off or damaged further on: what came before it is still shown.
            page.isUnfinished = true
            page.isDamaged = true
        }
        return page
    }

    private static func padding(_ size: Int64) -> Int64 { (512 - size % 512) % 512 }

    /// Its sum fits, the field itself counted as spaces.
    static func isHeader(_ block: [UInt8]) -> Bool {
        var sum: Int64 = 0
        for (index, byte) in block.enumerated() { sum += (148..<156).contains(index) ? 32 : Int64(byte) }
        return sum == number(block[148..<156])
    }

    /// Octal digits, or a large number in bytes.
    static func number(_ field: ArraySlice<UInt8>) -> Int64 {
        if let first = field.first, first & 0x80 != 0 {
            return field.dropFirst().reduce(Int64(first & 0x7F)) { $0.multipliedReportingOverflow(by: 256).partialValue &+ Int64($1) }
        }
        var value: Int64 = 0
        for byte in field.drop(while: { $0 == 32 || $0 == 0 }) {
            guard (48...55).contains(byte) else { break }
            value = value &* 8 &+ Int64(byte - 48)
        }
        return value
    }

    private static func text(_ bytes: [UInt8]) -> String { ZipArchive.decodeName(Array(bytes.prefix { $0 != 0 }), utf8Flag: false) }

    /// "27 path=some/name\n": the length counts itself.
    static func pax(_ bytes: [UInt8]) -> [String: String] {
        var facts: [String: String] = [:]
        var at = 0
        while at < bytes.count, let space = bytes[at...].firstIndex(of: 32),
              let length = Int(String(decoding: bytes[at..<space], as: UTF8.self)), length > space - at + 1, length <= bytes.count - at {
            let line = bytes[(space + 1)..<(at + length - 1)]
            if let equals = line.firstIndex(of: 61) {
                facts[String(decoding: line[line.startIndex..<equals], as: UTF8.self)] = String(decoding: line[(equals + 1)...], as: UTF8.self).precomposedStringWithCanonicalMapping
            }
            at += length
        }
        return facts
    }

    // MARK: The page

    static func escaped(_ text: String) -> String {
        var safe = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": safe += "&amp;"
            case "<": safe += "&lt;"
            case ">": safe += "&gt;"
            case "\"": safe += "&quot;"
            case "'": safe += "&#39;"
            // Line breaks, and marks that turn the direction of what follows.
            case _ where scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format: safe += "\u{FFFD}"
            default: safe.unicodeScalars.append(scalar)
            }
        }
        return safe
    }

    public func html(name: String, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let bytes = ByteCountFormatter()
        bytes.countStyle = .file
        let dates = DateFormatter()
        (dates.locale, dates.timeZone, dates.dateStyle, dates.timeStyle) = (locale, timeZone, .medium, .short)
        let count = NumberFormatter()
        count.numberStyle = .decimal
        count.locale = locale
        func number(_ value: Int) -> String { count.string(from: NSNumber(value: value)) ?? "\(value)" }
        var facts = ["\(number(files)) \(files == 1 ? "file" : "files")", bytes.string(fromByteCount: size)]
        let hidden = rows.filter(\.isProtected).count
        if hidden > 0 { facts.append("\(number(hidden)) with a password") }
        var note = ""
        if isUnfinished { note = isDamaged ? "Partial list: the archive is cut off or damaged after these." : "Partial list: the preview reached its time limit. The totals include only entries read so far." }
        else if rows.count == Self.most { note = "The first \(number(Self.most)) are shown." }
        let lines = rows.map { row -> String in
            var path = Self.escaped(row.path.hasSuffix("/") ? String(row.path.dropLast()) : row.path)
            // The folders before the name stand back.
            if let slash = path.range(of: "/", options: .backwards) {
                path = "<span class=\"in\">\(path[..<slash.upperBound])</span>\(path[slash.upperBound...])"
            }
            let mark = row.isFolder ? "📁" : row.isProtected ? "🔒" : ""
            return "<tr><td class=\"mark\">\(mark)</td><td class=\"name\">\(path)</td><td class=\"size\">\(row.isFolder ? "" : bytes.string(fromByteCount: row.size))</td><td class=\"date\">\(row.modified.map { Self.escaped(dates.string(from: $0)) } ?? "")</td></tr>"
        }.joined(separator: "\n")
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>\(Self.escaped(name))</title><style>
        :root { color-scheme: light dark; }
        body { font: 13px -apple-system, sans-serif; margin: 0; padding: 20px 24px; background: Canvas; color: CanvasText; }
        h1 { font-size: 17px; margin: 0 0 2px; overflow-wrap: anywhere; }
        p { margin: 0 0 14px; opacity: .65; }
        table { border-collapse: collapse; width: 100%; }
        th { text-align: left; font-weight: 500; opacity: .65; padding: 4px 8px; border-bottom: 1px solid color-mix(in srgb, CanvasText 18%, transparent); }
        td { padding: 4px 8px; vertical-align: top; border-bottom: 1px solid color-mix(in srgb, CanvasText 7%, transparent); }
        .mark { width: 18px; padding-right: 0; }
        .name { overflow-wrap: anywhere; }
        .in { opacity: .55; }
        .size, .date { white-space: nowrap; font-variant-numeric: tabular-nums; }
        .size { text-align: right; }
        </style></head><body>
        <h1>\(Self.escaped(name))</h1><p>\(facts.joined(separator: " · "))\(note.isEmpty ? "" : "<br>\(note)")</p>
        \(rows.isEmpty ? (isUnfinished ? "<p>No entries could be listed within the preview time limit.</p>" : "<p>Nothing is inside.</p>") : "<table><tr><th></th><th>Name</th><th class=\"size\">Size</th><th>Modified</th></tr>\n\(lines)</table>")
        </body></html>
        """
    }

    /// Instead of the list, for one that is damaged or something else.
    public static func apology(name: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><style>:root { color-scheme: light dark; } body { font: 13px -apple-system, sans-serif; padding: 20px 24px; background: Canvas; color: CanvasText; } h1 { font-size: 17px; }</style></head>
        <body><h1>\(escaped(name))</h1><p>The list of files can’t be read. The archive may be damaged or not completely downloaded.</p></body></html>
        """
    }
}

private enum TarReadLimit: Error { case reached }

/// Where the bytes of a tar come from.
protocol TarSource {
    /// Nil at the end.
    func read(_ count: Int) throws -> [UInt8]?
    func skip(_ count: Int64) throws
}

private struct TarFile: TarSource {
    let handle: FileHandle
    init(_ handle: FileHandle) { self.handle = handle }

    func read(_ count: Int) throws -> [UInt8]? {
        guard count > 0 else { return [] }
        return try handle.read(upToCount: count).map { [UInt8]($0) }
    }

    func skip(_ count: Int64) throws {
        guard count > 0 else { return }
        let target = try handle.offset().addingReportingOverflow(UInt64(count))
        guard !target.overflow else { throw ArchivePage.Failure.notRead }
        try handle.seek(toOffset: target.partialValue)
    }
}

/// A gzip stream, read through. What is skipped still has to be decompressed.
private final class TarGzip: TarSource {
    private let handle: FileHandle
    private var stream = z_stream()
    private let input = UnsafeMutablePointer<UInt8>.allocate(capacity: 1 << 16)
    private let scrap = UnsafeMutablePointer<UInt8>.allocate(capacity: 1 << 16)
    private var isOver = false
    private let timeIsUp: () -> Bool

    init(_ handle: FileHandle, timeIsUp: @escaping () -> Bool) throws {
        self.handle = handle
        self.timeIsUp = timeIsUp
        // 16 more than the largest window: a gzip header is expected.
        guard inflateInit2_(&stream, 16 + MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            input.deallocate()
            scrap.deallocate()
            isOver = true
            throw ArchivePage.Failure.notRead
        }
    }

    func close() {
        inflateEnd(&stream)
        input.deallocate()
        scrap.deallocate()
    }

    private func fill(_ target: UnsafeMutablePointer<UInt8>, _ count: Int) throws -> Int {
        stream.next_out = target
        stream.avail_out = uInt(count)
        while stream.avail_out > 0, !isOver {
            // Skipping a huge compressed member is still decompression.
            // Check before each bounded inflate, not just between headers.
            if timeIsUp() { throw TarReadLimit.reached }
            if stream.avail_in == 0 {
                guard let more = try handle.read(upToCount: 1 << 16), !more.isEmpty else { throw ArchivePage.Failure.notRead }
                if timeIsUp() { throw TarReadLimit.reached }
                more.copyBytes(to: input, count: more.count)
                stream.next_in = input
                stream.avail_in = uInt(more.count)
            }
            let status = inflate(&stream, Z_NO_FLUSH)
            if status == Z_STREAM_END { isOver = true } else if status != Z_OK { throw ArchivePage.Failure.notRead }
        }
        return count - Int(stream.avail_out)
    }

    func read(_ count: Int) throws -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard count > 0 else { return bytes }
        let got = try bytes.withUnsafeMutableBufferPointer { try fill($0.baseAddress!, count) }
        return got == 0 ? nil : Array(bytes.prefix(got))
    }

    func skip(_ count: Int64) throws {
        var left = count
        while left > 0 {
            let got = try fill(scrap, Int(min(left, 1 << 16)))
            guard got > 0 else { throw ArchivePage.Failure.notRead }
            left -= Int64(got)
        }
    }
}
