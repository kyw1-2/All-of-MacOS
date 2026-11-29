import AOMMenuBarNative
import Foundation

/// 7.29 (DeepSeek R4, BetterZip / Keka): 7z, RAR, tar and password-protected
/// ZIP archives through the libarchive macOS ships. The ZIP sheet (7.5)
/// refused encrypted entries and read nothing else.
///
/// Reading: every format libarchive reads (zip incl. AES/ZipCrypto, 7z, rar,
/// rar5, tar with gz/bz2/xz/zstd, cpio, iso9660, xar …). Writing: ZIP (AES-256
/// when a password is given), 7z and tar.xz. Passwords go through the API,
/// never a command line (where any process could read them).
///
/// Extraction writes only regular files and folders, and only under the
/// chosen folder: absolute paths, `..`, NUL and links are skipped and named.
///
/// 7.29 security review (docs/security-review-7.29.md, S1–S3): what comes
/// out keeps the archive's download mark (`com.apple.quarantine`, so
/// Gatekeeper still checks a package or disk image that arrived inside a
/// downloaded archive), a link already in the chosen folder is never
/// followed on the way to a file, and an archive that unpacks to more than
/// the volume has free stops instead of filling the disk.
enum AOMArchive {
    enum Format: String, CaseIterable, Identifiable {
        case zip, sevenZip = "7z", tarXZ = "tar.xz"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .zip: return "ZIP"
            case .sevenZip: return "7z"
            case .tarXZ: return "tar.xz"
            }
        }
        var pathExtension: String { rawValue }
        /// libarchive's 7-Zip and tar writers have no encryption.
        var supportsPassword: Bool { self == .zip }
    }

    /// File names the Archives window offers to open (Files shelf menu).
    static let openableExtensions: Set<String> = ["zip", "7z", "rar", "tar", "tgz", "tbz", "tbz2", "txz",
                                                  "cpio", "xar", "iso", "cab", "lha", "lzh"]
    /// Compression alone: libarchive's readers need an archive inside, so
    /// only "x.tar.gz" opens; a lone "x.txt.gz" fails ("Unrecognized archive
    /// format", measured 7.29.1 — security review O7) and isn't offered.
    static let tarCompressions: Set<String> = ["gz", "bz2", "xz", "zst", "lzma", "lz4"]

    static func isArchive(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if openableExtensions.contains(ext) { return true }
        return tarCompressions.contains(ext) && url.deletingPathExtension().pathExtension.lowercased() == "tar"
    }

    struct Entry: Equatable, Identifiable {
        var path: String
        var size: Int64
        var isDirectory: Bool
        var encrypted: Bool
        var id: String { path }
    }

    enum Failure: LocalizedError, Equatable {
        case open(String), read(String), write(String), needsPassword, passwordNotSupported(String), cancelled
        /// The archive unpacks to more than the folder's volume has free.
        case noRoom(String)
        var errorDescription: String? {
            switch self {
            case .open(let reason): return "The archive couldn't be opened: \(reason)"
            case .read(let reason): return "The archive couldn't be read: \(reason)"
            case .write(let reason): return "The archive couldn't be written: \(reason)"
            case .noRoom(let folder): return "This archive unpacks to more than “\(folder)” has free. Extraction stopped; what was already written is still there."
            case .needsPassword: return "This archive is protected; enter its password."
            case .passwordNotSupported(let format): return "\(format) archives can't have a password here; choose ZIP."
            case .cancelled: return "Stopped."
            }
        }
    }

    struct ExtractResult: Equatable {
        var written: [URL] = []
        /// "path: reason" for entries left out (unsafe paths, links).
        var skipped: [String] = []
    }

    // MARK: Pure

    /// A safe relative path for an entry, or nil: no absolute path, no `..`
    /// component, no NUL, nothing empty after cleaning.
    static func safeRelativePath(_ path: String) -> String? {
        guard !path.contains("\0"), !path.hasPrefix("/"), !path.hasPrefix("~") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    /// Pure: how many bytes one extraction may write when `free` bytes are
    /// free there: all but a twentieth (at most 1 GB), the reserve the ZIP
    /// sheet keeps too. Nil (no limit) when the free space is unknown.
    static func writeAllowance(free: Int64?) -> Int64? {
        guard let free else { return nil }
        return max(0, free - min(free / 20, 1_000_000_000))
    }

    /// Makes the folders `parts` under `root`, one level at a time. A link
    /// or a file where a folder would go is refused (nil), never followed:
    /// the chosen folder may already hold a link that leads elsewhere, and
    /// `createDirectory(withIntermediateDirectories:)` walks through it.
    /// Folders made here get the archive's download mark.
    static func makeFolders(_ parts: [String], in root: URL, mark: Data?, known: inout Set<String>) -> URL? {
        var folder = root
        for part in parts {
            folder.appendPathComponent(part, isDirectory: true)
            if known.contains(folder.path) { continue }
            var status = stat()
            if lstat(folder.path, &status) == 0 {
                guard (status.st_mode & S_IFMT) == S_IFDIR else { return nil }
            } else {
                guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else { return nil }
                AOMQuarantine.apply(mark, to: folder)
            }
            known.insert(folder.path)
        }
        return folder
    }

    static func isPasswordError(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return lowered.contains("passphrase") || lowered.contains("password") || lowered.contains("decrypt")
    }

    // MARK: Reading

    private static func openReader(_ url: URL, passphrase: String?) throws -> OpaquePointer {
        guard let reader = archive_read_new() else { throw Failure.open("no memory") }
        archive_read_support_filter_all(reader)
        archive_read_support_format_all(reader)
        if let passphrase, !passphrase.isEmpty { archive_read_add_passphrase(reader, passphrase) }
        guard archive_read_open_filename(reader, url.path, 64 * 1024) == AOM_ARCHIVE_OK else {
            let reason = errorString(reader)
            archive_read_free(reader)
            throw Failure.open(reason)
        }
        return reader
    }

    private static func errorString(_ archive: OpaquePointer?) -> String {
        archive.flatMap { archive_error_string($0) }.map { String(cString: $0) } ?? "unknown error"
    }

    /// The entries, in archive order. Blocking; call off the main thread.
    static func list(_ url: URL, passphrase: String? = nil, limit: Int = 100_000) throws -> [Entry] {
        let reader = try openReader(url, passphrase: passphrase)
        defer { archive_read_free(reader) }
        var entries: [Entry] = []
        var header: OpaquePointer?
        while entries.count < limit {
            let status = archive_read_next_header(reader, &header)
            if status == AOM_ARCHIVE_EOF { break }
            guard status >= AOM_ARCHIVE_WARN, let header else {
                let reason = errorString(reader)
                throw isPasswordError(reason) ? Failure.needsPassword : Failure.read(reason)
            }
            let path = archive_entry_pathname_utf8(header).map { String(cString: $0) } ?? ""
            let type = Int32(archive_entry_filetype(header)) & 0o170000
            entries.append(Entry(path: path, size: archive_entry_size(header), isDirectory: type == AOM_AE_IFDIR,
                                 encrypted: archive_entry_is_encrypted(header) != 0))
            archive_read_data_skip(reader)
        }
        return entries
    }

    /// Extracts the entries (all, or `only`) under `folder`. Blocking.
    static func extract(_ url: URL, to folder: URL, passphrase: String? = nil, only: Set<String>? = nil,
                        freeSpace: ((URL) -> Int64?)? = nil,
                        isCancelled: () -> Bool = { false }) throws -> ExtractResult {
        let reader = try openReader(url, passphrase: passphrase)
        defer { archive_read_free(reader) }
        var result = ExtractResult()
        let root = folder.standardizedFileURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // S1: the mark a browser or Mail put on the archive.
        let mark = AOMQuarantine.mark(of: url)
        // S3: headers can understate sizes, so the bytes written are counted.
        let allowance = writeAllowance(free: (freeSpace ?? ZipArchive.availableSpace)(root))
        var written: Int64 = 0
        var knownFolders = Set<String>()
        var header: OpaquePointer?
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 256 * 1024, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            if isCancelled() { throw Failure.cancelled }
            let status = archive_read_next_header(reader, &header)
            if status == AOM_ARCHIVE_EOF { break }
            guard status >= AOM_ARCHIVE_WARN, let header else {
                let reason = errorString(reader)
                throw isPasswordError(reason) ? Failure.needsPassword : Failure.read(reason)
            }
            let path = archive_entry_pathname_utf8(header).map { String(cString: $0) } ?? ""
            if let only, !only.contains(path) { archive_read_data_skip(reader); continue }
            let type = Int32(archive_entry_filetype(header)) & 0o170000
            guard let relative = safeRelativePath(path) else {
                result.skipped.append("\(path): outside the folder"); archive_read_data_skip(reader); continue
            }
            let target = root.appendingPathComponent(relative)
            guard target.standardizedFileURL.path.hasPrefix(root.path + "/") else {
                result.skipped.append("\(path): outside the folder"); archive_read_data_skip(reader); continue
            }
            let parts = relative.split(separator: "/").map(String.init)
            if type == AOM_AE_IFDIR {
                // S2: level by level, never through a link already there.
                if makeFolders(parts, in: root, mark: mark, known: &knownFolders) == nil {
                    result.skipped.append("\(path): a link or a file is where this folder would go")
                }
                continue
            }
            guard type == AOM_AE_IFREG else {
                result.skipped.append("\(path): links and special files aren't extracted"); archive_read_data_skip(reader); continue
            }
            guard makeFolders(Array(parts.dropLast()), in: root, mark: mark, known: &knownFolders) != nil else {
                result.skipped.append("\(path): a link or a file is where its folder would go"); archive_read_data_skip(reader); continue
            }
            // Never through an existing link at the destination.
            if AOMPathPolicy.isSymlink(atPath: target.path) {
                result.skipped.append("\(path): a link is in the way"); archive_read_data_skip(reader); continue
            }
            let unique = FileManager.default.fileExists(atPath: target.path) ? AOMPathPolicy.uniqueURL(target) : target
            // A new file or nothing: O_EXCL and O_NOFOLLOW refuse a file or a
            // link put at this name after the checks above.
            let descriptor = open(unique.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            guard descriptor >= 0 else { throw Failure.write(unique.path) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            while true {
                if isCancelled() { try? handle.close(); try? FileManager.default.removeItem(at: unique); throw Failure.cancelled }
                let read = archive_read_data(reader, buffer, 256 * 1024)
                if read == 0 { break }
                guard read > 0 else {
                    try? handle.close(); try? FileManager.default.removeItem(at: unique)
                    let reason = errorString(reader)
                    throw isPasswordError(reason) ? Failure.needsPassword : Failure.read(reason)
                }
                written += Int64(read)
                if let allowance, written > allowance {
                    try? handle.close(); try? FileManager.default.removeItem(at: unique)
                    throw Failure.noRoom(root.lastPathComponent)
                }
                try handle.write(contentsOf: Data(bytes: buffer, count: read))
            }
            AOMQuarantine.apply(mark, to: unique)
            result.written.append(unique)
        }
        return result
    }

    // MARK: Writing

    /// Makes an archive of `items` (files and folders, kept under their own
    /// names) at `destination`. Blocking.
    static func create(_ items: [URL], format: Format, passphrase: String? = nil, to destination: URL,
                       isCancelled: () -> Bool = { false }) throws {
        let password = passphrase?.isEmpty == false ? passphrase : nil
        if password != nil, !format.supportsPassword { throw Failure.passwordNotSupported(format.title) }
        guard let writer = archive_write_new() else { throw Failure.write("no memory") }
        defer { archive_write_free(writer) }
        switch format {
        case .zip: archive_write_set_format_zip(writer)
        case .sevenZip: archive_write_set_format_7zip(writer)
        case .tarXZ: archive_write_set_format_pax_restricted(writer); archive_write_add_filter_xz(writer)
        }
        if let password {
            guard archive_write_set_options(writer, "zip:encryption=aes256") == AOM_ARCHIVE_OK,
                  archive_write_set_passphrase(writer, password) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
        }
        guard archive_write_open_filename(writer, destination.path) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: destination) } }
        for item in items {
            let base = item.deletingLastPathComponent()
            var files: [URL] = [item]
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
               let walker = FileManager.default.enumerator(at: item, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
                for case let url as URL in walker { files.append(url) }
            }
            for file in files {
                if isCancelled() { throw Failure.cancelled }
                let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
                if values?.isSymbolicLink == true { continue }
                // An archive saved inside a folder it packs would read itself while it grows.
                if file.standardizedFileURL.path == destination.standardizedFileURL.path { continue }
                let relative = String(file.standardizedFileURL.path.dropFirst(base.standardizedFileURL.path.count + 1))
                guard let entry = archive_entry_new() else { throw Failure.write("no memory") }
                defer { archive_entry_free(entry) }
                archive_entry_set_pathname_utf8(entry, relative)
                archive_entry_set_mtime(entry, time_t(values?.contentModificationDate?.timeIntervalSince1970 ?? 0), 0)
                if values?.isDirectory == true {
                    archive_entry_set_filetype(entry, UInt32(AOM_AE_IFDIR)); archive_entry_set_perm(entry, 0o755)
                    guard archive_write_header(writer, entry) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
                    continue
                }
                archive_entry_set_filetype(entry, UInt32(AOM_AE_IFREG)); archive_entry_set_perm(entry, 0o644)
                archive_entry_set_size(entry, Int64(values?.fileSize ?? 0))
                guard archive_write_header(writer, entry) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
                    if isCancelled() { throw Failure.cancelled }
                    let written = chunk.withUnsafeBytes { archive_write_data(writer, $0.baseAddress, chunk.count) }
                    guard written == chunk.count else { throw Failure.write(errorString(writer)) }
                }
            }
        }
        guard archive_write_close(writer) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
        completed = true
    }
}
