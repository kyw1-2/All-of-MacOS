import AOMCore
import Foundation

/// The history-v3 disk format and its IO. Work on immutable store snapshots on
/// the storage queue. This type cannot observe or mutate the live UI/store.
/// A written index is the commit point; only then can unreferenced blobs go.
enum ClipboardHistoryArchive {
    private typealias StoreError = ClipboardStore.StoreError

    struct Document: Codable, Sendable {
        var version = 1
        var entries: [ClipboardEntry]
        var boards: [ClipboardPinboard]
        /// 7.27.1: 2 = inline payloads that start with a marker are escaped
        /// with `rawEscapeMarker`. nil = a 7.27.0 index, which wrote copied
        /// text such as "AOMBLOB1:…" unescaped.
        var blobFormat: Int?
    }

    /// 7.27 (history-v3): payloads over `blobThreshold` live in their own
    /// content-addressed files (`blobs/<sha256>`, encrypted like the index)
    /// and the index refers to them. A save used to JSON-encode every image as
    /// base64 and encrypt the whole history again (about three times the
    /// history's size in memory at once, every 0.8 s after a change); now it
    /// writes the small index and only the payloads that are new.
    static let blobThreshold = 16 * 1_024
    static let blobMarker = Data("AOMBLOB1:".utf8)
    /// 7.27.1: an inline payload that itself starts with `blobMarker` (or with
    /// this escape) is stored with this prefix, so copying the text
    /// "AOMBLOB1:…" can no longer be read back as a blob reference.
    static let rawEscapeMarker = Data("AOMRAW1:".utf8)
    static let blobFormat = 2

    /// The value the index stores for one payload: a blob reference, an
    /// escaped inline payload, or the payload itself.
    static func indexValue(for data: Data, blobName: String?) -> Data {
        if let blobName { return blobMarker + Data(blobName.utf8) }
        if data.starts(with: blobMarker) || data.starts(with: rawEscapeMarker) { return rawEscapeMarker + data }
        return data
    }

    enum IndexValue: Equatable { case inline(Data), blob(String) }

    /// Reads one index value back. `format` is the index's `blobFormat`.
    static func parseIndexValue(_ data: Data, format: Int?) -> IndexValue {
        if format == blobFormat, data.starts(with: rawEscapeMarker) {
            return .inline(Data(data.dropFirst(rawEscapeMarker.count)))
        }
        guard data.count == blobMarker.count + 64, data.starts(with: blobMarker) else { return .inline(data) }
        let name = String(decoding: data.dropFirst(blobMarker.count), as: UTF8.self)
        guard name.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return .inline(data) }
        return .blob(name)
    }

    /// Writes the index and its payload blobs. Pure file work, so the debounced save runs it on
    /// `queue` and the quit path runs it at once (see `flushForQuit`).
    /// `retained`: blobs an Undo Delete can still bring back (7.59, line
    /// audit W04). Deleted items keep only a reference to their payload, so
    /// sweeping those blobs made Undo restore an empty marker.
    /// `sweeps`: whether blobs nothing refers to are looked for and removed.
    /// Nil when it couldn't be written; else the blobs of the payloads that
    /// were in memory (9.2: they were hashed again on the main thread).
    static func writeIndex(_ document: Document, directory: URL, encrypt: Bool,
                                               retaining retained: Set<String> = [], sweeps: Bool = true) -> [PayloadPlace: String]? {
        var written: [PayloadPlace: String] = [:]
        do {
            try Self.prepare(directory: directory)
            let blobs = directory.appendingPathComponent("blobs", isDirectory: true)
            try Self.prepare(directory: blobs)
            var referenced = Set<String>()
            var index = document
            index.blobFormat = Self.blobFormat
            for entryIndex in index.entries.indices {
                for itemIndex in index.entries[entryIndex].items.indices {
                    for (type, data) in index.entries[entryIndex].items[itemIndex] {
                        // 7.29: a payload still in its blob is written as its reference.
                        // 9.2: one the vault knows is there; the disk was asked
                        // for each of them with every save.
                        if let lazy = ClipboardBlobVault.parse(data),
                           ClipboardBlobVault.shared.isRegistered(lazy.name)
                            || FileManager.default.fileExists(atPath: blobs.appendingPathComponent(lazy.name).path) {
                            referenced.insert(lazy.name)
                            index.entries[entryIndex].items[itemIndex][type] = Self.indexValue(for: data, blobName: lazy.name)
                            continue
                        }
                        guard data.count > Self.blobThreshold else {
                            let value = Self.indexValue(for: data, blobName: nil)
                            if value.count != data.count { index.entries[entryIndex].items[itemIndex][type] = value }
                            continue
                        }
                        let name = data.sha256Hex
                        referenced.insert(name)
                        let file = blobs.appendingPathComponent(name)
                        guard !(try isSymlink(file)) else { throw StoreError.storageUnavailable }
                        let expected = data.count + (encrypt ? ClipboardArchiveEncryption.overhead : 0)
                        let existing = try? FileManager.default.attributesOfItem(atPath: file.path)
                        if existing?[.size] as? Int != expected {
                            try autoreleasepool {
                                let stored = try encrypt ? ClipboardArchiveEncryption.encrypt(data) : data
                                try stored.write(to: file, options: .atomic)
                                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                            }
                        }
                        ClipboardBlobVault.shared.register(name: name, file: file, encrypted: encrypt)
                        written[PayloadPlace(version: index.entries[entryIndex].contentVersion, item: itemIndex, type: type, size: data.count)] = name
                        index.entries[entryIndex].items[itemIndex][type] = Self.indexValue(for: data, blobName: name)
                    }
                }
            }
            let file = directory.appendingPathComponent(encrypt ? "history-v3.encrypted" : "history-v3.json")
            if try Self.isSymlink(file) { throw StoreError.storageUnavailable }
            let plain = try JSONEncoder().encode(index)
            let data = try encrypt ? ClipboardArchiveEncryption.encrypt(plain) : plain
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            // Payloads no entry, and no undoable deletion, refers to any more.
            if sweeps {
                referenced.formUnion(retained)
                for name in (try? FileManager.default.contentsOfDirectory(atPath: blobs.path)) ?? [] where !referenced.contains(name) {
                    let file = blobs.appendingPathComponent(name)
                    guard name.utf8.count == 64, name.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                          let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
                          attributes[.type] as? FileAttributeType == .typeRegular else { continue }
                    try? FileManager.default.removeItem(at: file)
                }
            }
            return written
        } catch { return nil }
    }

    /// One payload of one state of an item.
    struct PayloadPlace: Hashable, Sendable {
        let version: UUID
        let item: Int
        let type: String
        let size: Int
    }
    /// Puts the payloads an index refers to back into its entries.
    static func restoreBlobs(_ document: inout Document, from directory: URL, encrypted: Bool) throws {
        let blobs = directory.appendingPathComponent("blobs", isDirectory: true)
        guard !(try isSymlink(blobs)) else { throw StoreError.invalidArchive }
        let format = document.blobFormat
        for entryIndex in document.entries.indices {
            for itemIndex in document.entries[entryIndex].items.indices {
                for (type, data) in document.entries[entryIndex].items[itemIndex] {
                    switch parseIndexValue(data, format: format) {
                    case .inline(let payload):
                        if payload.count != data.count { document.entries[entryIndex].items[itemIndex][type] = payload }
                    case .blob(let name):
                        let file = blobs.appendingPathComponent(name)
                        // 7.27.1: a 7.27.0 index may hold copied text that only
                        // looks like a reference; without its blob it stays text.
                        if !FileManager.default.fileExists(atPath: file.path) {
                            // A lost blob costs that one payload, not the history.
                            if format == blobFormat { document.entries[entryIndex].items[itemIndex][type] = nil }
                            continue
                        }
                        guard !(try isSymlink(file)) else { throw StoreError.invalidArchive }
                        // 7.29 (audit §2.1): left in its blob; read, decrypted
                        // and checked against its hash when it is needed.
                        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                        guard attributes[.type] as? FileAttributeType == .typeRegular,
                              let size = attributes[.size] as? Int else { throw StoreError.invalidArchive }
                        let plainSize = encrypted ? max(0, size - ClipboardArchiveEncryption.overhead) : size
                        guard plainSize <= ClipboardBlobVault.maximumPayloadBytes else { throw StoreError.invalidArchive }
                        ClipboardBlobVault.shared.register(name: name, file: file, encrypted: encrypted)
                        document.entries[entryIndex].items[itemIndex][type] = ClipboardBlobVault.reference(name: name, size: plainSize)
                    }
                }
            }
        }
    }

    static func isSymlink(_ url: URL) throws -> Bool {
        // 7.27: lstat, so a dangling link counts (fileExists follows it and
        // said false, which let it through).
        AOMPathPolicy.isSymlink(url)
    }

    static func prepare(directory: URL) throws {
        guard !(try isSymlink(directory)) else { throw StoreError.storageUnavailable }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }
}
