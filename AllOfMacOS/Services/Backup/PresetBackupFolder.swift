import AOMCore
import CryptoKit
import Darwin
import Foundation

/// A user-selected folder is not an app-owned directory. Keep the receipts
/// *outside* it: neither a matching filename nor a copied pair constitutes
/// permission to delete a file or load it automatically at launch.
final class PresetBackupFolder {
    fileprivate struct FileID: Codable, Equatable {
        let inode: ino_t
        let size: Int64
        let seconds, nanos: Int

        init(_ info: stat) {
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    fileprivate struct Artifact: Codable {
        let file: FileID
        let sha256: Data
    }

    struct Pair: Codable {
        let name: String
        fileprivate let preset: Artifact
        fileprivate let settings: Artifact
        var sidecar: String { String(name.dropLast(5)) + ".settings.plist" }
    }

    private struct Receipts: Codable {
        var pairs: [Pair] = []
        var mirror: Artifact?
    }

    private let folder: URL
    private let root: FileHandle
    private var fd: Int32 { root.fileDescriptor }
    private let device: dev_t
    private let inode: ino_t
    private let receiptFile: URL
    private var receipts: Receipts
    private static let limit = 8 << 20

    init(_ directory: URL) throws {
        guard directory.isFileURL else { throw CocoaError(.fileReadInvalidFileName) }
        let handle = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard handle >= 0 else {
            throw CocoaError(errno == ENOENT ? .fileReadNoSuchFile : .fileReadNoPermission)
        }
        root = FileHandle(fileDescriptor: handle, closeOnDealloc: true)
        var info = stat()
        guard fstat(handle, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        folder = directory
        device = info.st_dev
        inode = info.st_ino
        let born = info.st_birthtimespec
        let key = "\(info.st_dev)-\(info.st_ino)-\(born.tv_sec)-\(born.tv_nsec)"
        receiptFile = AOMSupportDirectory.resolve("PresetBackupReceipts", preview: AOMUIPreview.directory)
            .appendingPathComponent(key + ".json")
        var index = stat()
        if lstat(receiptFile.path, &index) != 0 {
            guard errno == ENOENT else { throw CocoaError(.fileReadNoPermission) }
            receipts = Receipts()
        } else {
            guard index.st_mode & S_IFMT == S_IFREG, index.st_nlink == 1,
                  index.st_uid == geteuid() else { throw CocoaError(.fileReadNoPermission) }
            let bytes = try BoundedFileData.read(from: receiptFile, maximumBytes: Self.limit)
            receipts = try JSONDecoder().decode(Receipts.self, from: bytes)
        }
    }

    private var stillSelected: Bool {
        var info = stat()
        return lstat(folder.path, &info) == 0 && info.st_dev == device && info.st_ino == inode
    }

    private func save(_ updated: Receipts) throws {
        guard stillSelected else { throw CocoaError(.fileWriteUnknown) }
        let bytes = try JSONEncoder().encode(updated)
        guard bytes.count <= Self.limit else { throw CocoaError(.fileWriteOutOfSpace) }
        try AOMAtomicFileStore.write(bytes, to: receiptFile)
        receipts = updated
    }

    private func status(_ name: String) -> FileID? {
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_dev == device,
              info.st_nlink == 1, info.st_uid == geteuid() else { return nil }
        return FileID(info)
    }

    /// List by cheap metadata; recheck both hashes on use, not every render.
    var pairs: [Pair] {
        guard stillSelected else { return [] }
        return receipts.pairs.filter { pair in
            let url = folder.appendingPathComponent(pair.name, isDirectory: false)
            return url.lastPathComponent == pair.name && !pair.name.utf8.contains(0)
                && PresetManager.isPresetBackup(url)
                && status(pair.name) == pair.preset.file && status(pair.sidecar) == pair.settings.file
        }
    }

    func url(_ pair: Pair) -> URL { folder.appendingPathComponent(pair.name, isDirectory: false) }

    private func read(_ name: String, matching artifact: Artifact) throws -> Data {
        guard stillSelected, status(name) == artifact.file else { throw CocoaError(.fileReadUnknown) }
        let handle = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard handle >= 0 else { throw CocoaError(.fileReadUnknown) }
        let stream = FileHandle(fileDescriptor: handle, closeOnDealloc: true)
        var info = stat()
        guard fstat(handle, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_dev == device,
              FileID(info) == artifact.file, info.st_size >= 0, info.st_size <= Self.limit else {
            throw CocoaError(.fileReadUnknown)
        }
        var data = Data()
        while data.count <= Self.limit {
            guard let chunk = try stream.read(upToCount: min(65536, Self.limit + 1 - data.count)), !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard data.count == artifact.file.size, status(name) == artifact.file,
              Data(SHA256.hash(data: data)) == artifact.sha256 else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    func contents(_ pair: Pair) throws -> (preset: Data, settings: Data) {
        let preset = try read(pair.name, matching: pair.preset)
        let settings = try read(pair.sidecar, matching: pair.settings)
        guard status(pair.name) == pair.preset.file, stillSelected else { throw CocoaError(.fileReadUnknown) }
        return (preset, settings)
    }

    /// Never let a timestamp collision overwrite a pre-existing entry.
    private func create(_ data: Data, as name: String) throws -> Artifact {
        guard stillSelected, data.count <= Self.limit,
              !name.isEmpty, !name.contains("/"), !name.utf8.contains(0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard handle >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let stream = FileHandle(fileDescriptor: handle, closeOnDealloc: true)
        defer { try? stream.close() }
        var info = stat()
        do {
            try stream.write(contentsOf: data)
        } catch {
            if fstat(handle, &info) == 0, status(name) == FileID(info) {
                _ = unlinkat(fd, name, 0)
            }
            throw error
        }
        guard fstat(handle, &info) == 0, info.st_size == data.count,
              status(name) == FileID(info) else { throw CocoaError(.fileWriteUnknown) }
        return Artifact(file: FileID(info), sha256: Data(SHA256.hash(data: data)))
    }

    /// A non-recursive unlink only for an unchanged single-link regular file.
    private func remove(_ name: String, matching artifact: Artifact) {
        guard stillSelected, status(name) == artifact.file else { return }
        _ = unlinkat(fd, name, 0)
    }

    /// The days before today whose last backup is kept beside the rolling ones.
    static let keptDays = 7

    /// The private receipt publishes the pair only after *both* writes.
    /// A crash before publication cannot create an automatic fallback.
    /// `replacing`: a pair the new one takes the place of.
    func publish(_ preset: Data, settings: Data, name: String, protecting: URL?, replacing: Pair? = nil) throws -> URL {
        guard PresetManager.isPresetBackup(folder.appendingPathComponent(name)) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let json = try create(preset, as: name)
        let sidecar = String(name.dropLast(5)) + ".settings.plist"
        var published = false
        defer { if !published { remove(name, matching: json) } }
        let plist = try create(settings, as: sidecar)
        defer { if !published { remove(sidecar, matching: plist) } }
        let fresh = Pair(name: name, preset: json, settings: plist)
        var updated = receipts
        updated.pairs = [fresh] + pairs
        var rolling = 0, safety = 0
        let keep = protecting?.resolvingSymlinksInPath().path
        let rollingLimit = PresetManager.maxBackups
        let today = Calendar.current.startOfDay(for: PresetManager.backupDate(name) ?? Date())
        var days = Set<Date>()
        let excess = updated.pairs.filter { pair in
            let backup = url(pair)
            let over: Bool
            if pair.name == replacing?.name, keep == nil || backup.resolvingSymlinksInPath().path != keep { return true }
            if PresetManager.isSafetySnapshot(backup) {
                safety += 1
                over = safety > PresetManager.maxSafetySnapshots
            } else {
                rolling += 1
                // Newest first, so the first of a day is the last one made that day.
                let day = PresetManager.backupDate(pair.name).map(Calendar.current.startOfDay)
                let isLastOfDay = day.map { days.insert($0).inserted
                    && $0 >= today.addingTimeInterval(-Double(Self.keptDays) * 86_400) } ?? false
                over = rolling > rollingLimit && !isLastOfDay
            }
            return over && (keep == nil || backup.resolvingSymlinksInPath().path != keep)
        }
        let retired = Set(excess.map(\.name))
        updated.pairs.removeAll { retired.contains($0.name) }
        guard status(name) == json.file, status(sidecar) == plist.file else { throw CocoaError(.fileWriteUnknown) }
        try save(updated)
        published = true
        for old in excess where (try? contents(old)) != nil {
            remove(old.name, matching: old.preset)
            remove(old.sidecar, matching: old.settings)
        }
        return url(fresh)
    }

    /// New bytes for the preset of a pair, which stays listed: the receipt
    /// follows the file.
    func rewrite(_ pair: Pair, preset: Data) throws {
        _ = try contents(pair)
        let temporary = ".aom-preset-\(UUID().uuidString).tmp"
        let staged = try create(preset, as: temporary)
        defer { remove(temporary, matching: staged) }
        guard status(pair.name) == pair.preset.file, status(temporary) == staged.file,
              let index = receipts.pairs.firstIndex(where: { $0.name == pair.name }),
              renameat(fd, temporary, fd, pair.name) == 0 else { throw CocoaError(.fileWriteUnknown) }
        var updated = receipts
        updated.pairs[index] = Pair(name: pair.name, preset: staged, settings: pair.settings)
        try save(updated)
    }

    /// The compatibility file is optional. A legacy or edited file at that
    /// name is never adopted. A failed update cannot invalidate a saved pair.
    func updateMirror(_ data: Data) throws {
        let name = PresetManager.settingsBackupFileName
        if let current = status(name) {
            guard let owned = receipts.mirror, current == owned.file else {
                throw CocoaError(.fileWriteFileExists)
            }
            // Reusing the rolling pair is the common case. Do not write a
            // temporary file, swap the mirror, or republish its receipt.
            if Data(SHA256.hash(data: data)) == owned.sha256 { return }
        }
        let temporary = ".aom-settings-\(UUID().uuidString).tmp"
        let staged = try create(data, as: temporary)
        defer { remove(temporary, matching: staged) }
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            guard let owned = receipts.mirror, (try? read(name, matching: owned)) != nil,
                  status(temporary) == staged.file, status(name) == owned.file,
                  renameat(fd, temporary, fd, name) == 0 else { throw CocoaError(.fileWriteFileExists) }
        } else {
            guard errno == ENOENT, stillSelected, status(temporary) == staged.file,
                  renameatx_np(fd, temporary, fd, name, UInt32(RENAME_EXCL)) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        var updated = receipts
        updated.mirror = staged
        try save(updated)
    }
}
