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
/// Extraction writes regular files, folders and links, and only under the
/// chosen folder: absolute paths, `..`, NUL and links that lead out of it are
/// skipped and named. A program stays one (9.2): a file's permissions go
/// into an archive, and come out without setuid or others' right to write.
///
/// 7.29 security review (docs/security-review-7.29.md, S1–S3): what comes
/// out keeps the archive's download mark (`com.apple.quarantine`, so
/// Gatekeeper still checks a package or disk image that arrived inside a
/// downloaded archive), a link already in the chosen folder is never
/// followed on the way to a file, and an archive that unpacks to more than
/// the volume has free stops instead of filling the disk.
public enum AOMArchive {
    public enum Format: String, CaseIterable, Identifiable {
        case zip, sevenZip = "7z", tarXZ = "tar.xz"
        public var title: String {
            switch self {
            case .zip: return "ZIP"
            case .sevenZip: return "7z"
            case .tarXZ: return "tar.xz"
            }
        }
        public var pathExtension: String { rawValue }
        /// libarchive's 7-Zip and tar writers have no encryption.
        public var supportsPassword: Bool { self == .zip }
    }

    /// File names the Archives window offers to open (Files shelf menu).
    public static let openableExtensions: Set<String> = ["zip", "7z", "rar", "tar", "tgz", "tbz", "tbz2", "txz",
                                                  "cpio", "xar", "iso", "cab", "lha", "lzh"]
    /// Compression alone: libarchive's readers need an archive inside, so
    /// only "x.tar.gz" opens; a lone "x.txt.gz" fails ("Unrecognized archive
    /// format", measured 7.29.1 — security review O7) and isn't offered.
    public static let tarCompressions: Set<String> = ["gz", "bz2", "xz", "zst", "lzma", "lz4"]

    public static func isArchive(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if openableExtensions.contains(ext) { return true }
        return tarCompressions.contains(ext) && url.deletingPathExtension().pathExtension.lowercased() == "tar"
    }

    public struct Entry: Equatable, Identifiable {
        public var path: String
        public var size: Int64
        public var isDirectory: Bool
        public var encrypted: Bool
        public var isLink = false
        public var id: String { path }
    }

    public enum Failure: LocalizedError, Equatable {
        case open(String), read(String), write(String), needsPassword, passwordNotSupported(String), cancelled
        /// The archive unpacks to more than the folder's volume has free.
        case noRoom(String)
        public var errorDescription: String? {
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

    /// What `listing` read: the entries, and whether it stopped at the limit.
    public struct Listing: Equatable {
        public var entries: [Entry] = []
        public var truncated = false
    }

    public struct ExtractResult: Equatable {
        public var written: [URL] = []
        /// Entries left out, and why (unsafe paths, links that lead out).
        public var skipped: [AOMJobFailure] = []
        /// Why it ended before the last entry; what was written is still there.
        public var problem: Failure?
    }

    // MARK: Pure

    /// A safe relative path for an entry, or nil: no absolute path, no `..`
    /// component, no NUL, nothing empty after cleaning.
    public static func safeRelativePath(_ path: String) -> String? {
        guard !path.contains("\0"), path.utf8.first != 47, !path.hasPrefix("~") else { return nil }
        let parts = ZipArchive.pathParts(path).filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    /// Pure: whether a link in the folder `parts` (under the chosen one) may
    /// lead to `target`: a relative path that stays under the chosen folder.
    /// `..` only at its start: after another link's name it would go up from
    /// wherever that link leads, which the names alone don't show.
    public static func linkStaysInside(_ target: String, from parts: [String]) -> Bool {
        guard !target.isEmpty, !target.contains("\0"), target.utf8.first != 47 else { return false }
        let steps = ZipArchive.pathParts(target).filter { $0 != "." }
        let up = steps.prefix { $0 == ".." }.count
        return up <= parts.count && !steps.dropFirst(up).contains("..")
    }

    /// Pure: an extracted file's permissions: the stored ones without setuid
    /// or others' right to write, always readable and writable by its owner.
    /// A protected entry stays its owner's alone.
    public static func permissions(stored: mode_t, encrypted: Bool) -> mode_t {
        let kept = stored & 0o755 | 0o600
        return encrypted ? kept & 0o700 : kept
    }

    /// Pure: how many bytes one extraction may write when `free` bytes are
    /// free there: all but a twentieth (at most 1 GB), the reserve the ZIP
    /// sheet keeps too. Nil (no limit) when the free space is unknown.
    public static func writeAllowance(free: Int64?) -> Int64? {
        guard let free else { return nil }
        return max(0, free - min(free / 20, 1_000_000_000))
    }

    /// Makes the folders `parts` under `root`, one level at a time. A link
    /// or a file where a folder would go is refused (nil), never followed:
    /// the chosen folder may already hold a link that leads elsewhere, and
    /// `createDirectory(withIntermediateDirectories:)` walks through it.
    /// Folders made here get the archive's download mark.
    public static func makeFolders(_ parts: [String], in root: URL, mark: Data?, known: inout Set<String>) -> URL? {
        var folder = root
        for part in parts {
            folder.appendPathComponent(part, isDirectory: true)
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

    public static func isPasswordError(_ message: String) -> Bool {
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

    /// 9.3.1: a name or a link's target. One that isn't UTF-8 (a protected ZIP
    /// or an old RAR from a Korean Windows) was read as nothing, and its file
    /// left out as "outside the folder". Composed, as from the ZIP sheet:
    /// libarchive takes the letters of a Korean name apart on a Mac, and Windows
    /// then shows it in pieces.
    private static func text(_ utf8: UnsafePointer<CChar>?, stored: @autoclosure () -> UnsafePointer<CChar>?) -> String {
        guard let bytes = utf8 ?? stored() else { return "" }
        return ZipArchive.decodeName([UInt8](UnsafeRawBufferPointer(start: bytes, count: Int(strlen(bytes)))), utf8Flag: false)
    }

    /// The entries, in archive order. Blocking; call off the main thread.
    public static func list(_ url: URL, passphrase: String? = nil, limit: Int = 100_000) throws -> [Entry] {
        try listing(url, passphrase: passphrase, limit: limit).entries
    }

    /// The first `limit` entries, and whether more follow (7.29.2: the
    /// window said nothing when it stopped at 100,000).
    public static func listing(_ url: URL, passphrase: String? = nil, limit: Int = 100_000,
                               isCancelled: () -> Bool = { false }) throws -> Listing {
        let names = AOMArchiveNamesBegin()
        defer { AOMArchiveNamesEnd(names) }
        let reader = try openReader(url, passphrase: passphrase)
        defer { archive_read_free(reader) }
        var entries: [Entry] = []
        var header: OpaquePointer?
        while true {
            let status = archive_read_next_header(reader, &header)
            if status == AOM_ARCHIVE_EOF { break }
            if entries.count >= limit { return Listing(entries: entries, truncated: true) }
            if isCancelled() { throw Failure.cancelled }
            guard status >= AOM_ARCHIVE_WARN, let header else {
                let reason = errorString(reader)
                throw isPasswordError(reason) ? Failure.needsPassword : Failure.read(reason)
            }
            let path = text(archive_entry_pathname_utf8(header), stored: archive_entry_pathname(header))
            let type = Int32(archive_entry_filetype(header)) & 0o170000
            entries.append(Entry(path: path, size: archive_entry_size(header), isDirectory: type == AOM_AE_IFDIR,
                                 encrypted: archive_entry_is_encrypted(header) != 0, isLink: type == AOM_AE_IFLNK))
            archive_read_data_skip(reader)
        }
        return Listing(entries: entries)
    }

    /// Extracts the entries (all, or `only`) under `folder`. Blocking.
    public static func extract(_ url: URL, to folder: URL, passphrase: String? = nil, only: Set<String>? = nil,
                               freeSpace: ((URL) -> Int64?)? = nil, isCancelled: () -> Bool = { false }) throws -> ExtractResult {
        var result = ExtractResult()
        try extract(url, to: folder, passphrase: passphrase, only: only, expecting: nil, freeSpace: freeSpace,
                    isCancelled: isCancelled, report: { _ in }, into: &result)
        return result
    }

    /// 9.3 (U1): the same as a task, which says what it did also when it ended
    /// early, and `report`s how far it is: by the archive's bytes, which are
    /// known without its list. `expecting`: how many files come out, if known.
    public static func unpack(_ url: URL, to folder: URL, passphrase: String? = nil, only: Set<String>? = nil, expecting: Int? = nil,
                              isCancelled: () -> Bool = { false }, report: (AOMJobProgress) -> Void = { _ in }) -> ExtractResult {
        var result = ExtractResult()
        do {
            try extract(url, to: folder, passphrase: passphrase, only: only, expecting: expecting, freeSpace: nil,
                        isCancelled: isCancelled, report: report, into: &result)
        } catch {
            result.problem = error as? Failure ?? .write(error.localizedDescription)
        }
        return result
    }

    private static func extract(_ url: URL, to folder: URL, passphrase: String?, only: Set<String>?, expecting: Int?,
                                freeSpace: ((URL) -> Int64?)?, isCancelled: () -> Bool, report: (AOMJobProgress) -> Void,
                                into result: inout ExtractResult) throws {
        let names = AOMArchiveNamesBegin()
        defer { AOMArchiveNamesEnd(names) }
        let reader = try openReader(url, passphrase: passphrase)
        defer { archive_read_free(reader) }
        let whole = Double((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        var number: Int64 = 0, part = 0.0
        /// The last filter's place is the archive file's own.
        func say(_ path: String) {
            if whole > 0 { part = max(part, Double(archive_filter_bytes(reader, -1)) / whole) }
            report(AOMJobProgress("Extracting", done: number, total: expecting.map { max(Int64($0), number) }, part: whole > 0 ? min(1, part) : nil,
                                  detail: path))
        }
        let root = folder.standardizedFileURL
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // S1: the mark a browser or Mail put on the archive.
        let mark = AOMQuarantine.mark(of: url)
        // S3: headers can understate sizes, so the bytes written are counted.
        let allowance = writeAllowance(free: (freeSpace ?? ZipArchive.availableSpace)(root))
        var written: Int64 = 0
        var knownFolders = Set<String>()
        // Cleaned entry path → the file written for it, for hard links.
        var extracted: [String: AOMFileSlot] = [:]
        func charge(_ size: Int64) throws {
            let (total, overflow) = written.addingReportingOverflow(size)
            guard size >= 0, !overflow, total <= (allowance ?? Int64.max) else { throw Failure.noRoom(root.lastPathComponent) }
            written = total
        }
        // Made last, so nothing in the archive is ever written through one.
        var links: [(path: String, target: URL, parts: [String], leadsTo: String)] = []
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
            let path = text(archive_entry_pathname_utf8(header), stored: archive_entry_pathname(header))
            if let only, !only.contains(path) { archive_read_data_skip(reader); continue }
            let type = Int32(archive_entry_filetype(header)) & 0o170000
            if type != AOM_AE_IFDIR { number += 1 }
            say(path)
            guard let relative = safeRelativePath(path) else {
                result.skipped.append(AOMJobFailure(path, "outside the folder")); archive_read_data_skip(reader); continue
            }
            // `safeRelativePath` already refused ".." and absolute paths. Not
            // standardized: once the file exists, standardizing turns
            // "/private/tmp/…" into "/tmp/…" and a second entry of the same
            // name looked outside (7.29.2, measured).
            let target = root.appendingPathComponent(relative)
            guard target.path.hasPrefix(root.path + "/") else {
                result.skipped.append(AOMJobFailure(path, "outside the folder")); archive_read_data_skip(reader); continue
            }
            let parts = ZipArchive.pathParts(relative)
            // 7.29.2: a tar or cpio hard link carries no data of its own;
            // written as a plain file it came out empty. It becomes a copy of
            // the file it names when that one was unpacked here, else it's
            // left out. (One that carries the data is unpacked as usual.)
            let hardlink = text(archive_entry_hardlink_utf8(header), stored: archive_entry_hardlink(header))
            let linkCarriesData = archive_entry_size_is_set(header) != 0 && archive_entry_size(header) > 0
            if !hardlink.isEmpty, !linkCarriesData {
                guard let original = safeRelativePath(hardlink).flatMap({ extracted[$0] }),
                      let stamp = original.stamp, AOMFileSlot(original.url) == original else {
                    result.skipped.append(AOMJobFailure(path, "a hard link to a file that wasn't unpacked")); archive_read_data_skip(reader); continue
                }
                guard let destination = destination(for: target, parts: parts, root: root, mark: mark, known: &knownFolders,
                                                    path: path, skipped: &result.skipped) else { archive_read_data_skip(reader); continue }
                try charge(stamp.size)
                do { try FileManager.default.copyItem(at: original.url, to: destination) } catch {
                    result.skipped.append(AOMJobFailure(path, error.localizedDescription)); archive_read_data_skip(reader); continue
                }
                AOMQuarantine.apply(mark, to: destination)
                extracted[relative] = AOMFileSlot(destination)
                result.written.append(destination)
                archive_read_data_skip(reader)
                continue
            }
            if type == AOM_AE_IFDIR {
                // S2: level by level, never through a link already there.
                if makeFolders(parts, in: root, mark: mark, known: &knownFolders) == nil {
                    result.skipped.append(AOMJobFailure(path, "a link or a file is where this folder would go"))
                }
                continue
            }
            if type == AOM_AE_IFLNK {
                let leadsTo = text(archive_entry_symlink_utf8(header), stored: archive_entry_symlink(header))
                if linkStaysInside(leadsTo, from: parts.dropLast()) { links.append((path, target, parts, leadsTo)) } else {
                    result.skipped.append(AOMJobFailure(path, "a link that leads outside the folder"))
                }
                archive_read_data_skip(reader)
                continue
            }
            guard type == AOM_AE_IFREG else {
                result.skipped.append(AOMJobFailure(path, "special files aren't extracted")); archive_read_data_skip(reader); continue
            }
            guard let unique = destination(for: target, parts: parts, root: root, mark: mark, known: &knownFolders,
                                           path: path, skipped: &result.skipped) else { archive_read_data_skip(reader); continue }
            // A new file or nothing: O_EXCL and O_NOFOLLOW refuse a file or a
            // link put at this name after the checks above. A protected
            // entry stays readable by the owner only (7.29.2; was 0644).
            let mode = permissions(stored: archive_entry_perm(header), encrypted: archive_entry_is_encrypted(header) != 0)
            let descriptor = open(unique.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
            // 7.29.2: one entry that can't be created (a name too long, a
            // character the volume refuses) is left out, not the whole rest.
            guard descriptor >= 0 else {
                let reason = String(cString: strerror(errno))
                result.skipped.append(AOMJobFailure(path, reason)); archive_read_data_skip(reader); continue
            }
            defer { Darwin.close(descriptor) }
            /// What was written of it goes.
            func ownsOutput() -> Bool {
                var opened = stat(), current = stat()
                return fstat(descriptor, &opened) == 0 && lstat(unique.path, &current) == 0 &&
                    opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
            }
            func leaving(_ failure: Failure) -> Failure {
                if ownsOutput() { _ = unlink(unique.path) }
                return failure
            }
            while true {
                if isCancelled() { throw leaving(.cancelled) }
                let read = archive_read_data(reader, buffer, 256 * 1024)
                if read == 0 { break }
                guard read > 0 else {
                    let reason = errorString(reader)
                    throw leaving(isPasswordError(reason) ? .needsPassword : .read(reason))
                }
                do { try charge(Int64(read)) } catch { throw leaving(.noRoom(root.lastPathComponent)) }
                if let reason = AOMFileBytes.write(UnsafeRawBufferPointer(start: buffer, count: read), to: descriptor) {
                    throw leaving(.write("\(unique.lastPathComponent): \(reason)"))
                }
                say(path)
            }
            // 9.3.1: the file's own date, as from the ZIP sheet and from Finder;
            // everything unpacked was dated now.
            if archive_entry_mtime_is_set(header) != 0 {
                let modified = timespec(tv_sec: archive_entry_mtime(header), tv_nsec: archive_entry_mtime_nsec(header))
                futimens(descriptor, [timespec(tv_sec: time(nil), tv_nsec: 0), modified])
            }
            guard ownsOutput() else { throw Failure.write("The extracted file was moved or replaced.") }
            AOMQuarantine.apply(mark, to: unique)
            // cpio (newc) puts a hard-linked file's data on its last name; the
            // names before it came with none and were written empty.
            let completed = AOMFileSlot(unique)
            if !hardlink.isEmpty, let key = safeRelativePath(hardlink), let original = extracted[key],
               original.stamp?.size == 0, let size = completed.stamp?.size {
                try charge(size)
                if AOMFileSlot(original.url) == original, unlink(original.url.path) == 0,
                   (try? FileManager.default.copyItem(at: unique, to: original.url)) != nil {
                    AOMQuarantine.apply(mark, to: original.url)
                    extracted[key] = AOMFileSlot(original.url)
                } else {
                    result.written.removeAll { $0 == original.url }
                    result.skipped.append(AOMJobFailure(hardlink, "its data came with \(path) and couldn't be copied back"))
                }
            }
            extracted[relative] = completed
            result.written.append(unique)
        }
        for link in links {
            guard let place = destination(for: link.target, parts: link.parts, root: root, mark: mark, known: &knownFolders,
                                          path: link.path, skipped: &result.skipped) else { continue }
            if symlink(link.leadsTo, place.path) == 0 { result.written.append(place) } else {
                result.skipped.append(AOMJobFailure(link.path, String(cString: strerror(errno))))
            }
        }
    }

    /// Where a file entry goes: its folders made level by level (S2), never
    /// through a link at the name, a fresh name when one is taken. Nil, with
    /// the reason added to `skipped`, when it can't go anywhere safe.
    private static func destination(for target: URL, parts: [String], root: URL, mark: Data?, known: inout Set<String>,
                                    path: String, skipped: inout [AOMJobFailure]) -> URL? {
        guard makeFolders(Array(parts.dropLast()), in: root, mark: mark, known: &known) != nil else {
            skipped.append(AOMJobFailure(path, "a link or a file is where its folder would go")); return nil
        }
        if AOMPathPolicy.isSymlink(atPath: target.path) {
            skipped.append(AOMJobFailure(path, "a link is in the way")); return nil
        }
        return FileManager.default.fileExists(atPath: target.path) ? AOMPathPolicy.uniqueURL(target) : target
    }

    /// Pure: `file`'s path under `base`, by components (7.29.2: dropping
    /// `base.path.count + 1` characters cut "/Users" to "sers" when the base
    /// was the disk's top "/"). Nil when `file` isn't under `base`. By the
    /// folder it's in: a link that leads nowhere counts as no file, and
    /// "/private/tmp" is made "/tmp" only for files that exist.
    public static func relativePath(of file: URL, under base: URL) -> String? {
        let baseParts = base.standardizedFileURL.pathComponents
        let parts = file.deletingLastPathComponent().standardizedFileURL.pathComponents
        guard parts.starts(with: baseParts) else { return nil }
        return (parts.dropFirst(baseParts.count) + [file.lastPathComponent]).joined(separator: "/")
    }

    // MARK: Writing

    /// A regular file selected by lstat can become a symbolic link or a pipe
    /// before it is opened. Refuse those paths without following or waiting.
    /// Validate the opened file rather than trusting its name again.
    static func openPackedRegular(_ file: URL, expected: AOMFileSlot.Stamp) throws -> FileHandle {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw Failure.write("\(file.lastPathComponent) couldn't be opened as the reviewed file.") }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              AOMFileSlot.Stamp(info) == expected else {
            Darwin.close(descriptor)
            throw Failure.write("\(file.lastPathComponent) changed before it was packed.")
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// A timestamp-only touch does not change the archive's bytes. A moved
    /// or replaced leaf and a changed size must nevertheless prevent publish.
    private static func isSamePackedFile(_ before: AOMFileSlot.Stamp, _ now: stat) -> Bool {
        let current = AOMFileSlot.Stamp(now)
        return before.device == current.device && before.file == current.file && before.kind == current.kind && before.size == current.size
    }

    /// Makes an archive of `items` (files and folders, kept under their own
    /// names, with their permissions; a link as a link) at `destination`.
    /// Blocking. Returns what can't be packed (a socket), and why. 9.3 (U1):
    /// everything is counted first, for `report` to say how far it is. 9.4:
    /// `forWindows`: names that Windows shows as they are here, without what
    /// only a Mac has a use for. 9.6.2: `slot`: the destination as it was when
    /// somebody chose it; what was put there since is left as it is.
    @discardableResult
    public static func create(_ items: [URL], format: Format, passphrase: String? = nil, forWindows: Bool = false, to destination: URL,
                              over slot: AOMFileSlot? = nil, isCancelled: () -> Bool = { false }, report: (AOMJobProgress) -> Void = { _ in }) throws -> [AOMJobFailure] {
        let password = passphrase?.isEmpty == false ? passphrase : nil
        if password != nil, !format.supportsPassword { throw Failure.passwordNotSupported(format.title) }
        let slot = slot ?? AOMFileSlot(destination)
        guard slot.url.path.utf8.elementsEqual(destination.path.utf8) else {
            throw AOMFileSlot.Failure.changed(destination.lastPathComponent)
        }
        if let destinationStamp = slot.stamp, items.contains(where: { AOMFileSlot($0).stamp == destinationStamp }) {
            throw Failure.write("The destination is one of the selected items. Choose another name.")
        }
        let names = AOMArchiveNamesBegin()
        defer { AOMArchiveNamesEnd(names) }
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
        // 7.59 (line audit W03): written beside the destination and moved over
        // it only when complete, so a failed or cancelled archive leaves a file
        // of that name as it was (it used to be truncated, then deleted).
        let partial = slot.staged()
        guard archive_write_open_filename(writer, partial.path) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
        // 7.29.2: a protected archive is the owner's alone (ZIP keeps the
        // names readable; umask made it 0644). Set while it's still empty.
        if password != nil { chmod(partial.path, 0o600) }
        let held = open(partial.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard held >= 0 else { throw Failure.write("The partial archive could not be verified.") }
        defer { Darwin.close(held) }
        func ownsPartial() -> Bool {
            var opened = stat(), current = stat()
            return fstat(held, &opened) == 0 && lstat(partial.path, &current) == 0 &&
                opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
        }
        var completed = false
        defer { if !completed, ownsPartial() { _ = unlink(partial.path) } }
        var archiveFile = stat()
        guard fstat(held, &archiveFile) == 0 else { throw Failure.write("The partial archive could not be verified.") }
        let own: Set<String> = [destination.standardizedFileURL.path, partial.standardizedFileURL.path]
        var skipped: [AOMJobFailure] = []
        var files: [(url: URL, path: String, size: Int64)] = []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        var windowsPaths = WindowsNames.ArchivePaths()
        for (selection, item) in items.enumerated() {
            let base = item.deletingLastPathComponent()
            func add(_ file: URL) throws {
                if isCancelled() { throw Failure.cancelled }
                // An archive saved inside a folder it packs would read itself while it grows.
                guard !own.contains(file.standardizedFileURL.path), var relative = relativePath(of: file, under: base) else { return }
                let facts = try? file.resourceValues(forKeys: Set(keys))
                if forWindows {
                    if facts?.isSymbolicLink == true { skipped.append(AOMJobFailure(relative, "a link, which Windows can't follow")); return }
                    guard let path = windowsPaths.path(relative, isDirectory: facts?.isDirectory == true, selection: selection) else { return }
                    relative = path
                }
                files.append((file, relative, Int64(facts?.fileSize ?? 0)))
                report(AOMJobProgress("Reading", done: Int64(files.count), unit: .items, detail: relative))
            }
            try add(item)
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
               let walker = FileManager.default.enumerator(at: item, includingPropertiesForKeys: keys, options: [], errorHandler: { url, error in
                   // A folder that can't be opened was left out without a word.
                   skipped.append(AOMJobFailure(relativePath(of: url, under: base) ?? url.lastPathComponent, error.localizedDescription))
                   return true
               }) {
                for case let url as URL in walker { try autoreleasepool { try add(url) } }
            }
        }
        var tally = AOMJobTally(bytes: files.reduce(0) { $0 + $1.size }, items: files.count)
        for (number, item) in files.enumerated() {
            if isCancelled() { throw Failure.cancelled }
            let (file, relative) = (item.url, item.path)
            func say() {
                report(AOMJobProgress("Packing", done: Int64(number + 1), total: Int64(files.count), unit: .items, part: tally.part, detail: relative))
            }
            tally.next(item.size)
            say()
            var status = stat()
            guard lstat(file.path, &status) == 0 else { throw Failure.write("\(relative): \(String(cString: strerror(errno)))") }
            // Also exclude the same staging file reached through an alias.
            if status.st_dev == archiveFile.st_dev && status.st_ino == archiveFile.st_ino { continue }
            guard let entry = archive_entry_new() else { throw Failure.write("no memory") }
            defer { archive_entry_free(entry) }
            archive_entry_set_pathname(entry, relative.precomposedStringWithCanonicalMapping)
            archive_entry_set_mtime(entry, status.st_mtimespec.tv_sec, 0)
            archive_entry_set_perm(entry, status.st_mode & 0o777)
            switch status.st_mode & S_IFMT {
            case S_IFREG:
                archive_entry_set_filetype(entry, UInt32(AOM_AE_IFREG))
                archive_entry_set_size(entry, Int64(status.st_size))
            case S_IFDIR, S_IFLNK:
                let isLink = status.st_mode & S_IFMT == S_IFLNK
                archive_entry_set_filetype(entry, UInt32(isLink ? AOM_AE_IFLNK : AOM_AE_IFDIR))
                if isLink {
                    if forWindows { skipped.append(AOMJobFailure(relative, "a link, which Windows can't follow")); continue }
                    archive_entry_set_symlink(entry, try FileManager.default.destinationOfSymbolicLink(atPath: file.path))
                }
                guard archive_write_header(writer, entry) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
                continue
            default:
                // Reading a pipe would wait for whoever writes to it.
                skipped.append(AOMJobFailure(relative, "not a file, folder or link"))
                continue
            }
            guard archive_write_header(writer, entry) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
            let before = AOMFileSlot.Stamp(status)
            let handle = try openPackedRegular(file, expected: before)
            defer { try? handle.close() }
            var supplied: Int64 = 0
            // 9.2: a pool for each chunk, so a large file isn't in memory
            // whole before the next one is read.
            while try autoreleasepool(invoking: { () throws -> Bool in
                guard let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty else { return false }
                if isCancelled() { throw Failure.cancelled }
                let written = chunk.withUnsafeBytes { archive_write_data(writer, $0.baseAddress, chunk.count) }
                guard written == chunk.count else { throw Failure.write(errorString(writer)) }
                supplied += Int64(written)
                tally.add(Int64(chunk.count))
                say()
                return true
            }) {}
            // A short input can be silently zero-padded to the declared size
            // when libarchive closes an entry. Refuse that archive instead; a
            // file only written to meanwhile (a database, a log) stops nothing.
            var finished = stat(), named = stat()
            guard supplied == Int64(status.st_size), fstat(handle.fileDescriptor, &finished) == 0,
                  lstat(file.path, &named) == 0, isSamePackedFile(before, finished), isSamePackedFile(before, named) else {
                throw Failure.write("\(relative) changed while it was being packed.")
            }
        }
        if isCancelled() { throw Failure.cancelled }
        guard archive_write_close(writer) == AOM_ARCHIVE_OK else { throw Failure.write(errorString(writer)) }
        // Finalizing a compressed stream can outlast the last progress update.
        if isCancelled() { throw Failure.cancelled }
        guard ownsPartial() else { throw Failure.write("The partial archive was moved or replaced.") }
        try slot.publish(partial)
        completed = true
        return skipped
    }
}
