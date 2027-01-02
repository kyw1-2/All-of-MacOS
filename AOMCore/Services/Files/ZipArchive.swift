import Compression
import Darwin
import Foundation
import zlib

/// 7.5 (Codex F03, BetterZip's selective extract): reads a ZIP's central
/// directory and extracts only the entries picked, so one PDF comes out of
/// a big download without unpacking the rest. Entries are told apart by
/// their place in the directory, so two "report.pdf" in different folders
/// are two entries. Stored and Deflate entries are read; anything else
/// (password-protected, other methods, links, paths that climb out of the
/// folder) is listed with why it can't be extracted.
///
/// Writing never replaces anything: each file is inflated into a hidden
/// temporary file next to where it goes, its CRC-32 and size are checked,
/// and it is renamed to a free name with RENAME_EXCL ("report 2.pdf" when
/// taken). Every path is checked to stay inside the chosen folder, with
/// symbolic links in the folders on the way resolved.
public enum ZipArchive {
    public struct Entry: Identifiable, Equatable, Hashable {
        /// Place in the central directory.
        public let id: Int
        /// "Contracts/2026/report.pdf" (decoded, `/`-separated, as stored).
        public let path: String
        /// The path's parts used for writing (nil when it isn't safe).
        public let components: [String]?
        public let size: Int64
        public let compressedSize: Int64
        public let method: UInt16
        public let crc: UInt32
        public let localHeaderOffset: Int64
        public let isDirectory: Bool
        public let modified: Date?
        /// Why it can't be extracted; nil when it can.
        public let unsupported: String?
        /// A program or a script (9.2): it stays one when it's extracted.
        public var executable = false

        public var name: String { components?.last ?? path.split(separator: "/").last.map(String.init) ?? path }
        /// The folder inside the archive ("" at the top).
        public var folder: String {
            guard let components, components.count > 1 else { return "" }
            return components.dropLast().joined(separator: "/")
        }
    }

    public enum Failure: LocalizedError, Equatable {
        case notZip
        case damaged(String)
        case unsupported(String)
        case outside(String)
        /// More than the asker takes.
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .notZip: return "This isn't a ZIP archive, or its end is missing"
            case .damaged(let detail): return "The archive is damaged: \(detail)"
            case .unsupported(let detail): return detail
            case .outside(let path): return "“\(path)” would be written outside the folder you chose"
            case .tooLarge: return "The archive holds more than can be read here"
            }
        }
    }

    /// Read the file the descriptor refers to. A replaced path must not
    /// block us opening a FIFO or turn a directory/device into an archive.
    /// An existing user-chosen symlink to a regular archive is supported.
    private static func openArchive(_ url: URL) throws -> FileHandle {
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            Darwin.close(fd)
            throw Failure.unsupported("This isn't a regular archive file")
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    /// Pin the directory itself, not its changing mtime as children arrive.
    private static func directoryIdentity(_ url: URL, followingLeaf: Bool = false) -> String? {
        var info = stat()
        let result = followingLeaf ? stat(url.path, &info) : lstat(url.path, &info)
        guard result == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    // MARK: Reading the directory

    /// Every entry in the archive, AppleDouble files (`__MACOSX/`) left out.
    public static func entries(of url: URL) throws -> [Entry] {
        let handle = try openArchive(url)
        defer { try? handle.close() }
        let length = Int64(try handle.seekToEnd())
        let tailLength = Int(min(length, 65_557))
        try handle.seek(toOffset: UInt64(length - Int64(tailLength)))
        let tail = [UInt8](try handle.read(upToCount: tailLength) ?? Data())
        guard let eocd = lastIndex(of: 0x0605_4b50, in: tail), eocd + 22 <= tail.count else { throw Failure.notZip }
        var count = Int64(le16(tail, eocd + 10))
        var directorySize = Int64(le32(tail, eocd + 12))
        var directoryOffset = Int64(le32(tail, eocd + 16))
        // 64-bit fields of a damaged or hostile archive can exceed Int64.max.
        func int64(_ value: UInt64) throws -> Int64 {
            guard value <= UInt64(Int64.max) else { throw Failure.damaged("a size or offset is out of range") }
            return Int64(value)
        }
        // ZIP64: the locator sits just before the end record.
        if eocd >= 20, le32(tail, eocd - 20) == 0x0706_4b50 {
            let recordOffset = try int64(le64(tail, eocd - 20 + 8))
            guard recordOffset >= 0, recordOffset <= length - 56 else { throw Failure.damaged("the ZIP64 end record points past the end") }
            try handle.seek(toOffset: UInt64(recordOffset))
            let record = [UInt8](try handle.read(upToCount: 56) ?? Data())
            guard record.count >= 56, le32(record, 0) == 0x0606_4b50 else { throw Failure.damaged("the ZIP64 end record is missing") }
            count = try int64(le64(record, 32))
            directorySize = try int64(le64(record, 40))
            directoryOffset = try int64(le64(record, 48))
        }
        // 7.6 (Codex Z02): the directory is read in one piece, so it has a ceiling.
        guard directorySize <= maxDirectoryBytes else { throw Failure.unsupported("The archive's list of files is over 256 MB; AOM doesn't open it") }
        guard directoryOffset >= 0, directorySize >= 0, directorySize <= length, directoryOffset <= length - directorySize,
              count >= 0, count < 2_000_000 else {
            throw Failure.damaged("the directory points past the end of the file")
        }
        try handle.seek(toOffset: UInt64(directoryOffset))
        let directory = [UInt8](try handle.read(upToCount: Int(directorySize)) ?? Data())
        var entries: [Entry] = []
        var at = 0
        for index in 0..<Int(count) {
            guard at + 46 <= directory.count, le32(directory, at) == 0x0201_4b50 else {
                throw Failure.damaged("entry \(index + 1) of \(count) can't be read")
            }
            let madeBy = le16(directory, at + 4)
            let flags = le16(directory, at + 8)
            let method = le16(directory, at + 10)
            let time = le16(directory, at + 12), date = le16(directory, at + 14)
            let crc = le32(directory, at + 16)
            var compressed = Int64(le32(directory, at + 20))
            var size = Int64(le32(directory, at + 24))
            let nameLength = Int(le16(directory, at + 28)), extraLength = Int(le16(directory, at + 30)), commentLength = Int(le16(directory, at + 32))
            let external = le32(directory, at + 38)
            var offset = Int64(le32(directory, at + 42))
            let nameStart = at + 46, extraStart = nameStart + nameLength
            guard extraStart + extraLength + commentLength <= directory.count else { throw Failure.damaged("entry \(index + 1) runs past the directory") }
            let rawName = Array(directory[nameStart..<extraStart])
            var name = decodeName(rawName, utf8Flag: flags & 0x0800 != 0)
            // Extra fields: ZIP64 sizes (0x0001), Info-ZIP's UTF-8 name (0x7075).
            var extra = extraStart
            while extra + 4 <= extraStart + extraLength {
                let id = le16(directory, extra), length = Int(le16(directory, extra + 2))
                let body = extra + 4
                guard body + length <= extraStart + extraLength else { break }
                if id == 0x0001 {
                    var field = body
                    if size == 0xFFFF_FFFF, field + 8 <= body + length { size = try int64(le64(directory, field)); field += 8 }
                    if compressed == 0xFFFF_FFFF, field + 8 <= body + length { compressed = try int64(le64(directory, field)); field += 8 }
                    if offset == 0xFFFF_FFFF, field + 8 <= body + length { offset = try int64(le64(directory, field)) }
                } else if id == 0x7075, length > 5, directory[body] == 1 {
                    let nameCRC = le32(directory, body + 1)
                    if nameCRC == rawName.withUnsafeBufferPointer({ UInt32(crc32(0, $0.baseAddress, uInt($0.count))) }),
                       let unicode = String(bytes: directory[(body + 5)..<(body + length)], encoding: .utf8) {
                        name = unicode
                    }
                }
                extra = body + length
            }
            at = extraStart + extraLength + commentLength
            let normalized = name.replacingOccurrences(of: "\\", with: "/")
            if normalized.hasPrefix("__MACOSX/") { continue }
            let isDirectory = normalized.hasSuffix("/")
            let host = madeBy >> 8
            // Unix (3) and OS X (19) keep the file type and permissions in the high bits.
            let mode = host == 3 || host == 19 ? external >> 16 : 0
            let components = safeComponents(normalized)
            var problem: String?
            if components == nil { problem = "Points outside the folder it would go in" }
            else if flags & 0x0001 != 0 || method == 99 { problem = "Password-protected; AOM doesn't open encrypted entries" }
            else if mode & 0xF000 == 0xA000 { problem = "A symbolic link; Archives unpacks it with the rest" }
            else if !isDirectory, method != 0, method != 8 { problem = "Compressed with method \(method), which AOM can't read; Archive Utility may" }
            entries.append(Entry(id: index, path: normalized, components: components, size: size, compressedSize: compressed,
                                 method: method, crc: crc, localHeaderOffset: offset, isDirectory: isDirectory,
                                 modified: dosDate(date: date, time: time), unsupported: problem, executable: mode & 0o111 != 0))
        }
        // AppleDouble files ("._report.pdf" beside "report.pdf") hold Finder
        // metadata, not something to pick.
        let paths = Set(entries.map(\.path))
        return entries.filter { entry in
            let name = entry.name
            guard name.hasPrefix("._"), name.count > 2 else { return true }
            let sibling = (entry.folder.isEmpty ? "" : entry.folder + "/") + name.dropFirst(2)
            return ![sibling, sibling + "/", "/" + sibling, "/" + sibling + "/"].contains(where: paths.contains)
        }
    }

    // POSIX separators are bytes, even before a combining character.
    static func pathParts(_ path: String) -> [String] {
        path.utf8.split(separator: 47).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Pure: a stored path's parts, or nil when it would climb out ("..")
    /// or is empty. A leading "/" is dropped (the path stays inside).
    public static func safeComponents(_ path: String) -> [String]? {
        let parts = pathParts(path).filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(where: { $0.contains("\0") }) else { return nil }
        return parts
    }

    /// Pure: UTF-8 when flagged or when the bytes are valid UTF-8 (macOS
    /// writes it unflagged), else Korean Windows (CP949), else DOS (CP437).
    public static func decodeName(_ bytes: [UInt8], utf8Flag: Bool) -> String {
        if let text = String(bytes: bytes, encoding: .utf8) { return text.precomposedStringWithCanonicalMapping }
        let korean = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        if !utf8Flag, let text = String(bytes: bytes, encoding: korean) { return text }
        let dos = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
        return String(bytes: bytes, encoding: dos) ?? String(decoding: bytes, as: UTF8.self)
    }

    // MARK: Extracting

    public struct Outcome: Equatable {
        public var written: [URL] = []
        /// Entries that weren't written, by their ids, and why.
        public var failures: [AOMJobFailure] = []
        /// Why nothing was: no room, or an archive that can't be opened.
        public var refusal: String?
        public var cancelled = false
    }

    /// Extracts `picked` into `folder`: with `keepFolders` under their
    /// folders inside the archive, else all at the top (a taken name gets a
    /// number). Unsupported entries are reported, never written. 9.3 (U1):
    /// `report` hears how far it is, also inside a big file.
    public static func extract(_ picked: [Entry], from archive: URL, into folder: URL, keepFolders: Bool = true,
                        budget: Int64? = nil, freeSpace: ((URL) -> Int64?)? = nil,
                        isCancelled: () -> Bool = { false }, report: (AOMJobProgress) -> Void = { _ in }) -> Outcome {
        var outcome = Outcome()
        let files = picked.filter { !$0.isDirectory }
        let chosen = folder.standardizedFileURL
        let root = chosen.resolvingSymlinksInPath().standardizedFileURL
        // 7.6 (Codex Z01/Z02): the picked total, counted without overflow, has
        // to fit the job's budget and the free space before anything is written.
        guard let total = totalSize(files.filter { $0.unsupported == nil }) else {
            outcome.refusal = "The picked files' sizes add up past what AOM can count. Nothing was extracted."
            return outcome
        }
        // The progress tally adds a per-entry cost even with no free-space estimate.
        guard total <= Int64.max - Int64(files.count) * AOMJobTally.item else {
            outcome.refusal = "The picked files are too large to track. Nothing was extracted."
            return outcome
        }
        if let budget, total > budget {
            outcome.refusal = "The picked files unpack to \(AOMFormatters.fileSize(total)), over the \(AOMFormatters.fileSize(budget)) this can hold. Nothing was extracted."
            return outcome
        }
        // A chosen root may already be an alias (e.g. Downloads on another
        // disk), but neither that route nor the directory may be replaced
        // after the job has begun. Recheck even between individual entries.
        guard let rootIdentity = directoryIdentity(root),
              directoryIdentity(chosen, followingLeaf: true) == rootIdentity else {
            outcome.refusal = "The extraction folder can't be verified. Choose it again."
            return outcome
        }
        func rootStillOwned() -> Bool {
            directoryIdentity(root) == rootIdentity && directoryIdentity(chosen, followingLeaf: true) == rootIdentity
        }
        if let free = (freeSpace ?? availableSpace)(root), total > free - min(free / 20, 1_000_000_000) {
            outcome.refusal = "The picked files need \(AOMFormatters.fileSize(total)); \(AOMFormatters.fileSize(max(0, free))) is free there. Nothing was extracted."
            return outcome
        }
        guard let handle = try? openArchive(archive) else {
            outcome.refusal = "The archive can't be opened. It may have been moved, or its disk isn't connected."
            return outcome
        }
        defer { try? handle.close() }
        // 7.29 security review (S1): files from a downloaded archive keep its
        // download mark, as Archive Utility's and ditto's do, so Gatekeeper
        // still checks a package or disk image that was inside.
        // The descriptor's own mark takes priority. A marked symbolic
        // link also remains marked when its target has no attribute.
        var sourceInfo = stat()
        let linkMark = lstat(archive.path, &sourceInfo) == 0 && sourceInfo.st_mode & S_IFMT == S_IFLNK
            ? AOMQuarantine.mark(of: archive) : nil
        let mark = AOMQuarantine.mark(ofDescriptor: handle.fileDescriptor) ?? linkMark
        var tally = AOMJobTally(bytes: total, items: files.count)
        for (number, entry) in files.enumerated() {
            if isCancelled() { outcome.cancelled = true; break }
            func say() {
                report(AOMJobProgress("Extracting", done: Int64(number + 1), total: Int64(files.count), part: tally.part, detail: entry.path))
            }
            func failed(_ reason: String) { outcome.failures.append(AOMJobFailure(id: String(entry.id), entry.name, reason)) }
            tally.next(entry.unsupported == nil ? entry.size : 0)
            say()
            if isCancelled() { outcome.cancelled = true; break }
            guard entry.unsupported == nil, let components = entry.components else {
                failed(entry.unsupported ?? "It can't be extracted")
                continue
            }
            let parts = keepFolders ? components : [components[components.count - 1]]
            do {
                guard rootStillOwned() else { throw Failure.outside(entry.path) }
                let parent = try makeFolders(parts.dropLast(), in: root, mark: mark, rootStillOwned: rootStillOwned)
                let parentIdentity = directoryIdentity(parent)
                let written = try write(entry, from: handle, toFolder: parent, name: parts[parts.count - 1], root: root,
                                        parentIdentity: parentIdentity, mark: mark, rootStillOwned: rootStillOwned,
                                        isCancelled: isCancelled) { tally.add($0); say() }
                outcome.written.append(written)
            } catch is CancellationError {
                outcome.cancelled = true
                break
            } catch {
                failed(error.localizedDescription)
            }
        }
        return outcome
    }

    /// Creates the folders on the way (keeping ones already there) and
    /// checks each stays inside `root`.
    private static func makeFolders(_ parts: ArraySlice<String>, in root: URL, mark: Data? = nil,
                                    rootStillOwned: () -> Bool) throws -> URL {
        var folder = root
        for part in parts {
            guard rootStillOwned(), resolvesInside(folder, root) else { throw Failure.outside(part) }
            folder.appendPathComponent(part, isDirectory: true)
            var status = stat()
            if lstat(folder.path, &status) == 0 {
                // A link already there isn't followed, even to a folder inside the destination.
                guard (status.st_mode & S_IFMT) != S_IFLNK else { throw Failure.unsupported("a link named “\(part)” is where its folder would go") }
                guard (status.st_mode & S_IFMT) == S_IFDIR else { throw Failure.unsupported("a file named “\(part)” is where its folder would go") }
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                AOMQuarantine.apply(mark, to: folder)
            }
            // A folder already there may be a link to somewhere else.
            guard rootStillOwned(), resolvesInside(folder, root) else { throw Failure.outside(part) }
        }
        return folder
    }

    /// `url` with every link resolved lies in `root` (or is it).
    public static func resolvesInside(_ url: URL, _ root: URL) -> Bool {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// An entry's bytes, as they come, checked against its size and checksum.
    private static func unpack(_ entry: Entry, from handle: FileHandle, isCancelled: () -> Bool, take: (UnsafeRawBufferPointer) throws -> Void) throws {
        // The local header's name and extra lengths can differ from the directory's.
        try handle.seek(toOffset: UInt64(entry.localHeaderOffset))
        let header = [UInt8](try handle.read(upToCount: 30) ?? Data())
        guard header.count == 30, le32(header, 0) == 0x0403_4b50 else { throw Failure.damaged("\(entry.name)'s header is missing") }
        let (dataStart, overflow) = entry.localHeaderOffset.addingReportingOverflow(30 + Int64(le16(header, 26)) + Int64(le16(header, 28)))
        guard !overflow else { throw Failure.damaged("\(entry.name)'s position is out of range") }
        try handle.seek(toOffset: UInt64(dataStart))

        var crc: uLong = 0
        var produced: Int64 = 0
        func sink(_ bytes: UnsafeRawBufferPointer) throws {
            // A single deflated input block can expand into many output blocks.
            if isCancelled() { throw CancellationError() }
            produced += Int64(bytes.count)
            guard produced <= entry.size else { throw Failure.damaged("\(entry.name) holds more than its listed size") }
            crc = crc32(crc, bytes.bindMemory(to: Bytef.self).baseAddress, uInt(bytes.count))
            try take(bytes)
        }
        var remaining = entry.compressedSize
        let chunk = 1 << 20
        if entry.method == 0 {
            // 9.2: a pool for each chunk, so a large entry isn't in memory whole.
            while remaining > 0 {
                try autoreleasepool {
                    if isCancelled() { throw CancellationError() }
                    guard let data = try handle.read(upToCount: Int(min(Int64(chunk), remaining))), !data.isEmpty else {
                        throw Failure.damaged("\(entry.name) ends early")
                    }
                    remaining -= Int64(data.count)
                    try data.withUnsafeBytes(sink)
                }
            }
        } else {
            let inflater = try Inflater()
            var ended = false
            while remaining > 0, !ended {
                try autoreleasepool {
                    if isCancelled() { throw CancellationError() }
                    guard let data = try handle.read(upToCount: Int(min(Int64(chunk), remaining))), !data.isEmpty else {
                        throw Failure.damaged("\(entry.name) ends early")
                    }
                    remaining -= Int64(data.count)
                    ended = try inflater.process(data, last: remaining == 0, sink: sink)
                }
            }
            guard ended else { throw Failure.damaged("\(entry.name)'s compressed data ends early") }
        }
        guard produced == entry.size else { throw Failure.damaged("\(entry.name) came out \(produced) bytes instead of \(entry.size)") }
        guard UInt32(crc) == entry.crc else { throw Failure.damaged("\(entry.name)'s checksum doesn't match") }
    }

    /// One entry in memory (9.4), for a document that is a zip.
    public static func data(of entry: Entry, in archive: URL, limit: Int64) throws -> Data {
        if let reason = entry.unsupported { throw Failure.unsupported(reason) }
        guard entry.size <= limit else { throw Failure.tooLarge }
        let handle = try openArchive(archive)
        defer { try? handle.close() }
        var data = Data()
        try unpack(entry, from: handle, isCancelled: { false }) { data.append(contentsOf: $0) }
        return data
    }

    /// Deflate without a zip around it.
    public static func inflate(_ data: Data, limit: Int64) throws -> Data {
        let inflater = try Inflater()
        var made = Data()
        let ended = try inflater.process(data, last: true) { bytes in
            guard Int64(made.count + bytes.count) <= limit else { throw Failure.tooLarge }
            made.append(contentsOf: bytes)
        }
        guard ended else { throw Failure.damaged("the compressed data ends early") }
        return made
    }

    private static func write(_ entry: Entry, from handle: FileHandle, toFolder folder: URL, name: String, root: URL,
                              parentIdentity: String?, mark: Data?, rootStillOwned: () -> Bool,
                              isCancelled: () -> Bool, wrote: (Int64) -> Void) throws -> URL {
        guard rootStillOwned(), resolvesInside(folder, root), let parentIdentity,
              directoryIdentity(folder) == parentIdentity else { throw Failure.outside(name) }
        if isCancelled() { throw CancellationError() }
        let temporary = folder.appendingPathComponent(".aom-unzip-\(UUID().uuidString)")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o666)
        guard fd >= 0 else { throw Failure.unsupported("the folder can't be written to") }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var opened = stat()
        guard fstat(fd, &opened) == 0 else { throw Failure.outside(name) }
        var isOpen = true
        func ownsTemporary() -> Bool {
            // A FAT disk numbers a file by where its data begins, so an empty
            // one gets another number with its first bytes: ask again while it is open.
            if isOpen, fstat(fd, &opened) != 0 { return false }
            var current = stat()
            return lstat(temporary.path, &current) == 0 &&
                current.st_dev == opened.st_dev && current.st_ino == opened.st_ino && current.st_mode & S_IFMT == S_IFREG
        }
        var committed = false
        defer {
            if !committed, ownsTemporary() { _ = unlink(temporary.path) }
            try? output.close()
        }
        try unpack(entry, from: handle, isCancelled: isCancelled) { bytes in
            if let reason = AOMFileBytes.write(bytes, to: output.fileDescriptor) { throw Failure.unsupported(reason) }
            wrote(Int64(bytes.count))
        }
        // 7.27: no fsync per file (it made unpacking thousands of small files
        // crawl); the commit is still an exclusive rename of a complete file.
        var status = stat()
        if fstat(output.fileDescriptor, &status) == 0 {
            if entry.executable {
                // For everyone who may read it.
                fchmod(output.fileDescriptor, status.st_mode & 0o777 | (status.st_mode & 0o444) >> 2)
            }
            if let modified = entry.modified {
                let time = timespec(tv_sec: Int(modified.timeIntervalSince1970), tv_nsec: 0)
                _ = futimens(output.fileDescriptor, [status.st_atimespec, time])
            }
        }
        // Metadata belongs to the held inode, never to whatever might have
        // appeared at its temporary or eventual final path since the read.
        AOMQuarantine.apply(mark, toDescriptor: output.fileDescriptor)
        guard ownsTemporary() else { throw Failure.outside(name) }
        isOpen = false
        try output.close()
        // The folder is still the one made or checked before writing.
        guard rootStillOwned(), resolvesInside(folder, root), directoryIdentity(folder) == parentIdentity else { throw Failure.outside(name) }
        // Progress for the last block can itself trigger Stop.
        if isCancelled() { throw CancellationError() }
        guard ownsTemporary() else { throw Failure.outside(name) }
        let final = try commitExclusive(temporary, in: folder, name: name)
        committed = true
        return final
    }

    /// The longest central directory read in one piece.
    public static let maxDirectoryBytes: Int64 = 256 << 20
    /// The most one Quick Look preview unpacks.
    public static let previewBudget: Int64 = 512 << 20

    /// Pure: the sizes added up, or nil past Int64.
    public static func totalSize(_ entries: [Entry]) -> Int64? {
        var total: Int64 = 0
        for entry in entries {
            let (sum, overflow) = total.addingReportingOverflow(max(0, entry.size))
            if overflow { return nil }
            total = sum
        }
        return total
    }

    /// 7.29 security review (B3): the larger of the two figures. "For
    /// important usage" is 0, not nil, on volumes that don't report it
    /// (external and network disks), which read as a full disk here; on the
    /// startup volume it is the larger one already, so nothing changes there.
    public static func availableSpace(_ folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let important: Int64? = values?.volumeAvailableCapacityForImportantUsage
        let plain: Int64? = values?.volumeAvailableCapacity.map { Int64($0) }
        return [important, plain].compactMap { $0 }.max()
    }

    /// Pure: "report.pdf", then "report 2.pdf"; "README" then "README 2".
    public static func numberedName(_ name: String, _ number: Int) -> String {
        guard number > 1 else { return name }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        return ext.isEmpty || base.isEmpty ? "\(name) \(number)" : "\(base) \(number).\(ext)"
    }

    /// Renames `temporary` to the first free name, never replacing a file
    /// (RENAME_EXCL; a move to a name free now where the volume lacks it).
    public static func commitExclusive(_ temporary: URL, in folder: URL, name: String) throws -> URL {
        for number in 1...999 {
            let candidate = folder.appendingPathComponent(numberedName(name, number))
            if renamex_np(temporary.path, candidate.path, UInt32(RENAME_EXCL)) == 0 { return candidate }
            let code = errno
            if code == ENOTSUP || code == EXDEV {
                if FileManager.default.fileExists(atPath: candidate.path) { continue }
                do { try FileManager.default.moveItem(at: temporary, to: candidate); return candidate }
                catch where (error as NSError).code == NSFileWriteFileExistsError { continue }
            }
            guard code == EEXIST else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Raw Deflate through the Compression framework.
    private final class Inflater {
        private let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1 << 16)
        private let bufferSize = 1 << 16

        init() throws {
            guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
                stream.deallocate(); buffer.deallocate()
                throw Failure.unsupported("Deflate isn't available")
            }
        }

        deinit {
            compression_stream_destroy(stream)
            stream.deallocate()
            buffer.deallocate()
        }

        /// True once the Deflate stream ended.
        func process(_ data: Data, last: Bool, sink: (UnsafeRawBufferPointer) throws -> Void) throws -> Bool {
            try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Bool in
                stream.pointee.src_ptr = input.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(buffer)
                stream.pointee.src_size = input.count
                while true {
                    stream.pointee.dst_ptr = buffer
                    stream.pointee.dst_size = bufferSize
                    let status = compression_stream_process(stream, last ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                    let made = bufferSize - stream.pointee.dst_size
                    if made > 0 { try sink(UnsafeRawBufferPointer(start: buffer, count: made)) }
                    switch status {
                    case COMPRESSION_STATUS_END: return true
                    case COMPRESSION_STATUS_OK:
                        if stream.pointee.src_size == 0, made < bufferSize { return false }
                    default: throw Failure.damaged("the compressed data can't be read")
                    }
                }
            }
        }
    }

    // MARK: Bytes

    private static func le16(_ bytes: [UInt8], _ at: Int) -> UInt16 { UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8 }
    private static func le32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }
    private static func le64(_ bytes: [UInt8], _ at: Int) -> UInt64 { UInt64(le32(bytes, at)) | UInt64(le32(bytes, at + 4)) << 32 }

    private static func lastIndex(of signature: UInt32, in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        for index in stride(from: bytes.count - 4, through: 0, by: -1) where le32(bytes, index) == signature { return index }
        return nil
    }

    private static func dosDate(date: UInt16, time: UInt16) -> Date? {
        guard date != 0 else { return nil }
        var components = DateComponents()
        components.year = 1980 + Int(date >> 9)
        components.month = Int((date >> 5) & 0x0F)
        components.day = Int(date & 0x1F)
        components.hour = Int(time >> 11)
        components.minute = Int((time >> 5) & 0x3F)
        components.second = Int(time & 0x1F) * 2
        return Calendar.current.date(from: components)
    }
}
