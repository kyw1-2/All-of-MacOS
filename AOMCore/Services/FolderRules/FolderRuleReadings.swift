import Darwin
import Foundation

/// What the rules read of their folders, kept from one pass to the next (9.2):
/// a folder whose list is as it was isn't listed again, and of an item that is
/// as it was only its status is asked for. Each pass read thirteen values and
/// four attributes of every item, up to 5,000 of them, and walked through each
/// folder in there for its size, because one of them had changed.
///
/// Used on the runner's queue.
final class FolderRuleReadings {
    /// What macOS changes with every change of an item: its data, name, tags
    /// and attributes for a file; for a folder also what is directly in it.
    struct Stamp: Equatable {
        var device: Int32
        var inode: UInt64
        var size: Int64
        var flags: UInt32
        var modified: Int64
        var changed: Int64

        init(_ status: stat) {
            func nanoseconds(_ time: timespec) -> Int64 { Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec) }
            device = status.st_dev
            inode = UInt64(status.st_ino)
            size = Int64(status.st_size)
            flags = UInt32(status.st_flags)
            modified = nanoseconds(status.st_mtimespec)
            changed = nanoseconds(status.st_ctimespec)
        }

        /// A folder is asked for through a link to it, an item for itself.
        static func of(_ path: String, throughLinks: Bool) -> Stamp? {
            var status = stat()
            guard (throughLinks ? stat(path, &status) : lstat(path, &status)) == 0 else { return nil }
            return Stamp(status)
        }

        func age(_ now: Date) -> TimeInterval { now.timeIntervalSince1970 - Double(max(modified, changed)) / 1_000_000_000 }
    }

    private struct Reading<Value> {
        var stamp: Stamp
        var value: Value
        var at: Date
    }

    /// Some volumes count in whole seconds: a reading right after a change
    /// could miss the next one, so it isn't kept.
    static let settling: TimeInterval = 3
    /// A folder that changed so recently may still be filling.
    static let settledFolder: TimeInterval = FolderRuleStability.settledAge
    /// After this long everything is read again, for what a status doesn't
    /// tell, such as the kind of a file whose app was installed since.
    static let longest: TimeInterval = 3_600

    private let now: () -> Date
    private var lists: [String: Reading<[FolderRuleFileReader.Entry]>] = [:]
    private var items: [String: Reading<FolderRuleFileInfo?>] = [:]
    private var sizes: [String: Reading<FolderRuleFileReader.FolderSize>] = [:]
    /// The folders listed since the last full pass began.
    private var visited: Set<String> = []
    /// A folder below a link and where macOS says its items are: the items of
    /// /tmp/x are listed as /private/tmp/x/….
    private var listedAs: [String: String] = [:]
    /// Whether the folder listed last is on this Mac: macOS doesn't tell what
    /// others change on a server, and what a status says there can be old.
    private(set) var isLocal = true
    /// For the tests: items read in full.
    private(set) var reads = 0

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    func list(_ folder: URL, includeSubfolders: Bool) -> Result<[(url: URL, depth: Int)], FolderRuleFileReader.ListingError> {
        var volume = statfs()
        isLocal = statfs(folder.path, &volume) != 0 || volume.f_flags & UInt32(MNT_LOCAL) != 0
        return FolderRuleFileReader.list(folder, includeSubfolders: includeSubfolders, contents: contents(of:))
    }

    private func contents(of directory: URL) throws -> [FolderRuleFileReader.Entry] {
        let path = directory.path
        visited.insert(path)
        let stamp = isLocal ? Stamp.of(path, throughLinks: true) : nil
        if let kept = value(lists[path], stamp) { return kept }
        let entries = try FolderRuleFileReader.contents(of: directory)
        let parent = entries.first?.url.deletingLastPathComponent().path ?? path
        listedAs[path] = parent == path ? nil : parent
        keep(entries, stamp, in: &lists, path)
        return entries
    }

    /// An item of the folder listed last; nil as in `FolderRuleFileReader.read`.
    func read(_ url: URL, depth: Int, directorySizes: Bool) -> FolderRuleFileInfo? {
        let path = url.path
        let stamp = isLocal ? Stamp.of(path, throughLinks: false) : nil
        var info: FolderRuleFileInfo?
        if let kept = value(items[path], stamp) {
            info = kept
        } else {
            // A list that is kept has URLs that remember what they were asked.
            info = FolderRuleFileReader.read(URL(fileURLWithPath: path, isDirectory: url.hasDirectoryPath))
            reads += 1
            // A file that is still in the cloud says so differently on each provider.
            if info?.isCloudOnly != true { keep(info, stamp, in: &items, path) }
        }
        info?.depth = depth
        if directorySizes, info?.isDirectory == true {
            let counted = size(of: url, stamp)
            info?.size = counted.bytes
            info?.sizeIsWhole = counted.isWhole
        }
        return info
    }

    private func size(of folder: URL, _ stamp: Stamp?) -> FolderRuleFileReader.FolderSize {
        let path = folder.path
        let stamp = stamp.flatMap { $0.age(now()) >= Self.settledFolder ? $0 : nil }
        if let kept = value(sizes[path], stamp) { return kept }
        let size = FolderRuleFileReader.directorySize(folder)
        keep(size, stamp, in: &sizes, path)
        return size
    }

    /// macOS said that the contents of these folders changed: how large they,
    /// and those they are in, were is out of date. Nil: anything may have.
    func changed(_ folders: Set<String>?) {
        guard let folders, !sizes.isEmpty else { sizes = [:]; return }
        for folder in folders {
            var path = folder
            if let (asked, listed) = listedAs.first(where: { folder == $0.key || folder.hasPrefix($0.key + "/") }) {
                path = listed + folder.dropFirst(asked.count)
            }
            while path.count > 1 {
                sizes.removeValue(forKey: path)
                path = (path as NSString).deletingLastPathComponent
            }
        }
    }

    /// Around a pass over every folder: what it doesn't come across is let go.
    func startFullPass() { visited = [] }

    func endFullPass(seen: Set<String>) {
        items = items.filter { seen.contains($0.key) }
        sizes = sizes.filter { seen.contains($0.key) }
        lists = lists.filter { visited.contains($0.key) }
        listedAs = listedAs.filter { visited.contains($0.key) }
    }

    private func value<Value>(_ reading: Reading<Value>?, _ stamp: Stamp?) -> Value? {
        guard let reading, let stamp, reading.stamp == stamp, now().timeIntervalSince(reading.at) < Self.longest else { return nil }
        return reading.value
    }

    private func keep<Value>(_ value: Value, _ stamp: Stamp?, in readings: inout [String: Reading<Value>], _ path: String) {
        guard let stamp, stamp.age(now()) >= Self.settling else { readings.removeValue(forKey: path); return }
        readings[path] = Reading(stamp: stamp, value: value, at: now())
    }
}
