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
    static let openableExtensions: Set<String> = ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz",
                                                  "zst", "lzma", "cpio", "xar", "iso", "cab", "lha", "lzh"]

    static func isArchive(_ url: URL) -> Bool { openableExtensions.contains(url.pathExtension.lowercased()) }

    struct Entry: Equatable, Identifiable {
        var path: String
        var size: Int64
        var isDirectory: Bool
        var encrypted: Bool
        var id: String { path }
    }

    enum Failure: LocalizedError, Equatable {
        case open(String), read(String), write(String), needsPassword, passwordNotSupported(String), cancelled
        var errorDescription: String? {
            switch self {
            case .open(let reason): return "The archive couldn't be opened: \(reason)"
            case .read(let reason): return "The archive couldn't be read: \(reason)"
            case .write(let reason): return "The archive couldn't be written: \(reason)"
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
                        isCancelled: () -> Bool = { false }) throws -> ExtractResult {
        let reader = try openReader(url, passphrase: passphrase)
        defer { archive_read_free(reader) }
        var result = ExtractResult()
        let root = folder.standardizedFileURL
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
            if type == AOM_AE_IFDIR {
                try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard type == AOM_AE_IFREG else {
                result.skipped.append("\(path): links and special files aren't extracted"); archive_read_data_skip(reader); continue
            }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Never through an existing link at the destination.
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: target.path)) != nil {
                result.skipped.append("\(path): a link is in the way"); archive_read_data_skip(reader); continue
            }
            let unique = FileManager.default.fileExists(atPath: target.path) ? AOMPathPolicy.uniqueURL(target) : target
            guard FileManager.default.createFile(atPath: unique.path, contents: nil),
                  let handle = try? FileHandle(forWritingTo: unique) else { throw Failure.write(unique.path) }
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
                try handle.write(contentsOf: Data(bytes: buffer, count: read))
            }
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
