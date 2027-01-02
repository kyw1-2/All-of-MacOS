import Darwin
import Foundation

/// 9.5: the names of every file and folder on the startup disk, hidden ones
/// and those inside apps too, in one file that is mapped while something is
/// looked for and takes no memory of its own in between. Reading the disk's
/// own catalog without an index (`searchfs`) took 13 to 24 seconds for 1.4
/// million files on an M1.
///
/// The names of a folder lie one after the other, each followed by a 0 (a file)
/// or a "/" (a folder), and a table tells where each folder begins and which
/// one it is in. So a file costs its name and one byte.
public final class FileNameIndex: @unchecked Sendable {
    struct Folder: Equatable {
        /// Where its own names begin.
        var start: UInt32
        /// Its number in the table, `none` for the first one.
        var parent: UInt32
        /// Where its name is, among its parent's.
        var name: UInt32
    }

    static let none = UInt32.max
    static let slash = UInt8(ascii: "/")

    /// The path of the first folder: "" for the disk.
    let root: String
    let folders: [Folder]
    let names: Data
    /// What had changed on the disk by then, as FSEvents counts it.
    public let event: UInt64
    public let made: Date
    public let count: Int
    /// Folders that macOS keeps AOM out of.
    public let closed: Int
    /// Folders that lie here and there have their paths instead of a parent.
    let paths: [String]?
    /// A folder's number by where its name is. Made when something has changed.
    private(set) lazy var byName: [UInt32: Int] = Dictionary(folders.enumerated().dropFirst().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })

    init(root: String, folders: [Folder], names: Data, event: UInt64, made: Date, count: Int, closed: Int, paths: [String]? = nil) {
        (self.root, self.folders, self.names, self.paths) = (root, folders, names, paths)
        (self.event, self.made, self.count, self.closed) = (event, made, count, closed)
    }

    // MARK: Reading the disk

    /// Not looked into: other volumes, what macOS keeps for itself, and the
    /// files of macOS, which nobody looks for by name.
    public static let spared: Set<String> = [
        "/System/Volumes", "/System/Library", "/dev", "/Volumes", "/private/var/folders", "/private/var/db", "/private/var/vm",
        "/private/var/networkd", "/.Spotlight-V100", "/.fseventsd", "/.DocumentRevisions-V100", "/.TemporaryItems", "/.vol",
        "/Library/Developer/CoreSimulator/Volumes",
    ]

    /// Where other volumes are.
    static func mountPoints() -> Set<String> {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&list, MNT_NOWAIT)
        guard let list, count > 0 else { return [] }
        return Set((0..<Int(count)).map { index in
            withUnsafeBytes(of: list[index].f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }).subtracting(["/"])
    }

    /// One reader's share.
    struct Part {
        var folders: [Folder] = []
        var names: [UInt8] = []
        var count = 0
        var closed = 0
    }

    private struct Waiting {
        let path: String
        let parent: UInt32
        let name: UInt32
    }

    /// Reads a folder and what is in it. `limit`: it stops when so many folders
    /// wait, and gives those back.
    private static func read(_ first: [Waiting], into part: inout Part, sparing spared: Set<String>, limit: Int = .max, isCancelled: () -> Bool) -> [Waiting] {
        var waiting = first, next = 0
        while next < waiting.count {
            if limit != .max, waiting.count - next >= limit { return Array(waiting[next...]) }
            if part.folders.count % 256 == 0, isCancelled() { return [] }
            // The last one first, so that few wait; in the order they come while they are being shared out.
            let folder: Waiting
            if limit == .max { folder = waiting.removeLast() } else { folder = waiting[next]; next += 1 }
            let number = UInt32(part.folders.count)
            part.folders.append(Folder(start: UInt32(part.names.count), parent: folder.parent, name: folder.name))
            guard let stream = opendir(folder.path.isEmpty ? "/" : folder.path) else {
                if errno == EPERM { part.closed += 1 }
                continue
            }
            defer { closedir(stream) }
            while let entry = readdir(stream) {
                let length = Int(entry.pointee.d_namlen), type = entry.pointee.d_type
                withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                    pointer.withMemoryRebound(to: UInt8.self, capacity: length + 1) { bytes in
                        if bytes[0] == 0x2E, length == 1 || (length == 2 && bytes[1] == 0x2E) { return }
                        let place = UInt32(part.names.count)
                        part.names.append(contentsOf: UnsafeBufferPointer(start: bytes, count: length))
                        part.names.append(type == DT_DIR ? slash : 0)
                        part.count += 1
                        guard type == DT_DIR else { return }
                        let path = folder.path + "/" + String(decoding: UnsafeBufferPointer(start: bytes, count: length), as: UTF8.self)
                        if !spared.contains(path) { waiting.append(Waiting(path: path, parent: number, name: place)) }
                    }
                }
            }
        }
        return []
    }

    /// A folder of a cloud drive that isn't on this Mac would be fetched by
    /// looking into it. For this thread, and only while `body` runs.
    private static func leavingTheCloudAlone<T>(_ body: () -> T) -> T {
        let before = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, before) }
        return body()
    }

    /// Nil when it was cancelled. `root` is "" for the disk.
    public static func build(root: String = "", sparing: Set<String> = FileNameIndex.spared, event: UInt64, readers: Int = 4,
                             isCancelled: @escaping @Sendable () -> Bool = { false }) -> FileNameIndex? {
        let spared = sparing.union(mountPoints()), made = Date()
        var trunk = Part()
        let shares = leavingTheCloudAlone { read([Waiting(path: root, parent: none, name: 0)], into: &trunk, sparing: spared, limit: 600, isCancelled: isCancelled) }
        let parts = AOMLocked([Part?](repeating: nil, count: shares.count)), turn = AOMLocked(0)
        DispatchQueue.concurrentPerform(iterations: max(1, readers)) { _ in
            leavingTheCloudAlone {
                while !isCancelled() {
                    let index = turn.withValue { turn -> Int in defer { turn += 1 }; return turn }
                    guard index < shares.count else { return }
                    var part = Part()
                    _ = read([Waiting(path: shares[index].path, parent: none, name: 0)], into: &part, sparing: spared, isCancelled: isCancelled)
                    parts.withValue { $0[index] = part }
                }
            }
        }
        guard !isCancelled() else { return nil }
        // Put together: each part's numbers move up by what is before it.
        let all = parts.value.compactMap { $0 }
        guard all.count == shares.count else { return nil }
        var folders = trunk.folders, names = Data(capacity: trunk.names.count + all.reduce(0) { $0 + $1.names.count })
        names.append(contentsOf: trunk.names)
        folders.reserveCapacity(folders.count + all.reduce(0) { $0 + $1.folders.count })
        for (part, share) in zip(all, shares) {
            let firstName = UInt32(names.count), firstFolder = UInt32(folders.count)
            for (index, folder) in part.folders.enumerated() {
                folders.append(index == 0 ? Folder(start: firstName, parent: share.parent, name: share.name)
                               : Folder(start: folder.start + firstName, parent: folder.parent + firstFolder, name: folder.name + firstName))
            }
            names.append(contentsOf: part.names)
        }
        return FileNameIndex(root: root, folders: folders, names: names, event: event, made: made,
                             count: trunk.count + all.reduce(0) { $0 + $1.count }, closed: trunk.closed + all.reduce(0) { $0 + $1.closed })
    }

    /// The names in one folder, without what is in its folders.
    static func names(in path: String) -> (names: [UInt8], folders: [String])? {
        guard let stream = leavingTheCloudAlone({ opendir(path) }) else { return nil }
        defer { closedir(stream) }
        var names: [UInt8] = [], folders: [String] = []
        while let entry = readdir(stream) {
            let length = Int(entry.pointee.d_namlen), isFolder = entry.pointee.d_type == DT_DIR
            withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: UInt8.self, capacity: length + 1) { bytes in
                    if bytes[0] == 0x2E, length == 1 || (length == 2 && bytes[1] == 0x2E) { return }
                    let name = UnsafeBufferPointer(start: bytes, count: length)
                    names.append(contentsOf: name)
                    names.append(isFolder ? slash : 0)
                    if isFolder { folders.append(String(decoding: name, as: UTF8.self)) }
                }
            }
        }
        return (names, folders)
    }

    // MARK: On the disk

    private static let mark: [UInt8] = Array("AOMNAME1".utf8)

    public func write(to url: URL) throws {
        var data = Data(capacity: 64 + folders.count * MemoryLayout<Folder>.stride + names.count)
        data.append(contentsOf: Self.mark)
        for number in [event, UInt64(max(0, made.timeIntervalSince1970)), UInt64(count), UInt64(closed), UInt64(folders.count), UInt64(names.count)] {
            withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
        }
        folders.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(names)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        // Names tell a lot: for this person alone, and not in a backup.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var values = URLResourceValues(), url = url
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// The names stay on the disk until they are looked at. Nil for a file that
    /// isn't whole.
    public convenience init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count > 56, Array(data.prefix(8)) == Self.mark else { return nil }
        let numbers = data.withUnsafeBytes { bytes in (0..<6).map { UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: 8 + $0 * 8, as: UInt64.self)) } }
        let stride = MemoryLayout<Folder>.stride
        guard numbers[4] > 0, numbers[4] < UInt64(UInt32.max), numbers[5] < UInt64(UInt32.max),
              let total = Int(exactly: numbers[2]), let closed = Int(exactly: numbers[3]),
              numbers[2] <= numbers[5] / 2, numbers[3] <= numbers[4] else { return nil }
        let table = 56 + Int(numbers[4]) * stride
        guard data.count == table + Int(numbers[5]) else { return nil }
        let folders = [Folder](unsafeUninitializedCapacity: Int(numbers[4])) { buffer, count in
            data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer), from: 56..<table)
            count = Int(numbers[4])
        }
        let names = data[table...]
        guard Self.validTable(folders, names: names) else { return nil }
        self.init(root: "", folders: folders, names: names, event: numbers[0], made: Date(timeIntervalSince1970: Double(numbers[1])),
                  count: total, closed: closed)
    }

    /// Validate the mapped representation without unpacking the entire
    /// index into path strings. Every directory points to a unique folder
    /// name in its own parent's range, and no search reads a missing final
    /// delimiter or an offset that splits a packed name.
    private static func validTable(_ folders: [Folder], names: Data) -> Bool {
        guard let first = folders.first, first.parent == none, first.start == 0,
              first.name == 0 else { return false }
        return names.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self), count = bytes.count
            func delimiter(_ byte: UInt8) -> Bool { byte == 0 || byte == slash }
            guard count == 0 || delimiter(bytes[count - 1]) else { return false }
            var previous = 0
            for folder in folders {
                let start = Int(folder.start)
                guard start >= previous, start <= count,
                      start == 0 || delimiter(bytes[start - 1]) else { return false }
                previous = start
            }
            var used = Set<UInt32>()
            for index in folders.indices.dropFirst() {
                let folder = folders[index], parent = Int(folder.parent)
                guard parent < index, used.insert(folder.name).inserted else { return false }
                let from = Int(folders[parent].start)
                // Parent always precedes this row, so the next offset exists.
                let to = Int(folders[parent + 1].start), name = Int(folder.name)
                guard name >= from, name < to, name == from || delimiter(bytes[name - 1]),
                      !delimiter(bytes[name]) else { return false }
                var end = name
                while end < to, !delimiter(bytes[end]) { end += 1 }
                guard end < to, bytes[end] == slash else { return false }
                // These cannot be names returned by readdir's recorded
                // entries. A damaged directory record cannot climb upward.
                if bytes[name] == 46 && (end - name == 1 || (end - name == 2 && bytes[name + 1] == 46)) { return false }
            }
            return true
        }
    }
}
