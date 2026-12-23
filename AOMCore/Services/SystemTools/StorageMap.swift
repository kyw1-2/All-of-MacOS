import CoreGraphics
import Foundation

/// 7.5 (Codex F06, DaisyDisk's map): Folder Sizes as a tree you walk down.
/// One scan reads the whole folder; every folder keeps its largest items
/// (the rest are summed into one "smaller items" entry), so a big home
/// folder stays small in memory. Sizes are allocated space, as Folder
/// Sizes had them, the same number in the list and the map.
///
/// - A hard-linked file counts once (the first path found).
/// - Links are not followed, and a folder on another volume (a mounted
///   disk, a network share) is listed but not entered.
/// - A folder that couldn't be read is marked so; it is not a 0-byte folder.
public final class StorageNode: Identifiable, @unchecked Sendable {
    public enum Kind: Equatable { case folder, file, link, otherVolume, smallerItems(Int) }

    public var id: ObjectIdentifier { ObjectIdentifier(self) }
    public let name: String
    public let kind: Kind
    /// The folder it is in, one string for all that is in it. 9.2: each item
    /// had a URL of its own, with what had been read of the file.
    private let place: Place
    private enum Place { case url(URL), inside(String) }

    public var url: URL {
        switch place {
        case .url(let url): return url
        case .inside(let folder):
            return URL(fileURLWithPath: folder == "/" ? "/" + name : folder + "/" + name, isDirectory: kind == .folder || kind == .otherVolume)
        }
    }
    public private(set) var size: Int64
    public private(set) var fileCount: Int
    /// When a file was last changed, as the scan read it.
    public let modified: Date?
    /// Largest first.
    public private(set) var children: [StorageNode] = []
    /// This folder couldn't be listed.
    public private(set) var unreadable = false
    /// Folders below that couldn't be listed.
    public private(set) var unreadableBelow = 0
    /// 7.6 (Codex SM01): items here and below whose size couldn't be read
    /// (listed, not counted), so a total that misses them says so.
    public private(set) var unreadableItems = 0
    public weak private(set) var parent: StorageNode?

    public init(name: String, url: URL, kind: Kind, size: Int64 = 0, fileCount: Int = 0, modified: Date? = nil) {
        self.name = name
        place = .url(url)
        self.kind = kind
        self.size = size
        self.fileCount = fileCount
        self.modified = modified
    }

    fileprivate init(name: String, inside folder: String, kind: Kind, size: Int64 = 0, fileCount: Int = 0, modified: Date? = nil) {
        self.name = name
        place = .inside(folder)
        self.kind = kind
        self.size = size
        self.fileCount = fileCount
        self.modified = modified
    }

    public var isFolder: Bool { kind == .folder }
    public var canOpen: Bool { kind == .folder && !children.isEmpty }

    /// The folders from the top down to this one.
    public var path: [StorageNode] {
        var nodes: [StorageNode] = [self]
        while let up = nodes.first?.parent { nodes.insert(up, at: 0) }
        return nodes
    }

    fileprivate func finish(children found: [StorageNode], keep: Int, unreadable: Bool) {
        var top = TopItems(keep: keep)
        for child in found { top.add(child) }
        finish(top, unreadable: unreadable, unreadableHere: 0)
    }

    /// The largest items kept as they came in, the rest only summed.
    public func finish(_ top: TopItems, unreadable: Bool, unreadableHere: Int) {
        var top = top
        var kept = top.finalize()
        if top.restCount > 0 {
            let count = top.restCount
            kept.append(StorageNode(name: "\(count) smaller item\(count == 1 ? "" : "s")", url: url, kind: .smallerItems(count),
                                    size: top.restSize, fileCount: top.restFiles))
        }
        for child in kept { child.parent = self }
        children = kept
        size = top.totalSize
        fileCount = top.totalFiles
        self.unreadable = unreadable
        unreadableBelow = top.unreadableBelow
        unreadableItems = top.unreadableItems + unreadableHere
    }
}

/// 7.6 (Codex SM01): a folder's largest items, kept while it is read: the
/// list is cut back to `keep` whenever it doubles, so a folder of 100,000
/// files never holds 100,000 nodes. Totals cover every item.
public struct TopItems {
    public let keep: Int
    /// 9.2: past the first dozen, what is smaller than this is only summed.
    /// Nearly every folder has fewer than `keep` items, so a map of a home
    /// folder held an entry for almost every file in it.
    public var floor: Int64 = 0
    public static let least = 12
    public private(set) var kept: [StorageNode] = []
    public private(set) var restCount = 0
    public private(set) var restSize: Int64 = 0
    public private(set) var restFiles = 0
    public private(set) var totalSize: Int64 = 0
    public private(set) var totalFiles = 0
    public private(set) var unreadableBelow = 0
    public private(set) var unreadableItems = 0
    /// A dozen items are at least this large; -1 before there are so many.
    private var dozen: Int64 = -1

    public init(keep: Int) { self.keep = max(1, keep) }

    public static func ordered(_ a: StorageNode, _ b: StorageNode) -> Bool {
        a.size != b.size ? a.size > b.size : a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    public mutating func add(_ node: StorageNode) {
        totalSize += node.size
        totalFiles += node.fileCount
        unreadableBelow += node.unreadableBelow + (node.unreadable ? 1 : 0)
        unreadableItems += node.unreadableItems
        kept.append(node)
        if kept.count == Self.least { dozen = kept.map(\.size).min() ?? -1 }
        if kept.count >= keep * 2 { trim() }
    }

    /// A file. One that can't stay is summed without an entry of its own: a
    /// dozen are larger, and it is under the part of the whole that is shown,
    /// which only grows (9.2, re-review 12-21).
    mutating func addFile(size: Int64, under floor: Int64, _ node: () -> StorageNode) {
        guard size < floor, size < dozen else { add(node()); return }
        totalSize += size
        totalFiles += 1
        restCount += 1
        restSize += size
        restFiles += 1
    }

    private mutating func trim() {
        kept.sort(by: Self.ordered)
        guard kept.count > keep else { return }
        for node in kept.dropFirst(keep) { sum(node) }
        kept.removeLast(kept.count - keep)
    }

    private mutating func sum(_ node: StorageNode) {
        restCount += 1
        restSize += node.size
        restFiles += node.fileCount
    }

    /// The kept items, largest first, after a last cut (what it cuts joins the rest).
    public mutating func finalize() -> [StorageNode] {
        trim()
        guard floor > 0, kept.count > Self.least else { return kept }
        var stays = Array(kept.prefix(Self.least))
        for node in kept.dropFirst(Self.least) {
            // Another disk and what couldn't be read are small for other reasons.
            if node.size >= floor || node.kind == .otherVolume || node.unreadable || node.unreadableBelow > 0 { stays.append(node) } else { sum(node) }
        }
        kept = stays
        return kept
    }

    public var sortedKept: [StorageNode] {
        var copy = self
        return copy.finalize()
    }
}

public enum StorageMap {
    /// Items kept per folder before the rest are summed.
    public static let keepPerFolder = 120
    /// An item this small a part of what was read so far is only summed.
    static let smallest: Int64 = 200_000

    public struct Progress: Equatable {
        public var items = 0
        public var bytes: Int64 = 0
        public var folder = ""

        public init(items: Int = 0, bytes: Int64 = 0, folder: String = "") { self.items = items; self.bytes = bytes; self.folder = folder }
    }

    public struct Scan {
        public let root: StorageNode
        /// Hard links found more than once and counted once.
        public let hardLinksSkipped: Int
        public let elapsed: TimeInterval
    }

    /// Reads `root` and everything below it. Nil when cancelled.
    public static func scan(_ root: URL, isCancelled: @escaping () -> Bool = { false },
                     progress: @escaping (Progress) -> Void = { _ in }) -> Scan? {
        let started = Date()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                                      .linkCountKey, .volumeIdentifierKey, .contentModificationDateKey]
        let rootVolume = (try? root.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        // 7.27: (device, inode) pairs, not "dev:ino" strings (no allocation
        // per hard link), and the key set built once, not once per item.
        struct InodeKey: Hashable { let device: dev_t; let inode: ino_t }
        var seenLinks = Set<InodeKey>()
        let keySet = Set(keys)
        var skipped = 0
        var counter = Progress()
        var lastReport = Date.distantPast
        // 7.38: a reference, not a captured `var` — the compiler folded
        // `!cancelled` to true across the nested `read` calls and called
        // the nil return unreachable (AOM75Tests' stop cases reach it).
        final class Stop { var requested = false }
        let stop = Stop()

        func report(_ folder: URL) {
            let now = Date()
            guard now.timeIntervalSince(lastReport) > 0.1 else { return }
            lastReport = now
            counter.folder = folder.path
            progress(counter)
        }

        func read(_ folder: URL, _ node: StorageNode) -> StorageNode {
            if stop.requested || isCancelled() { stop.requested = true; return node }
            report(folder)
            let contents: [URL]
            do {
                contents = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])
            } catch {
                node.finish(children: [], keep: 0, unreadable: true)
                return node
            }
            var found = TopItems(keep: keepPerFolder)
            var unreadableHere = 0
            let path = folder.path
            // In name order, so which path of a hard link counts is the same every time.
            let named = contents.map { (name: $0.lastPathComponent, url: $0) }.sorted { $0.name < $1.name }
            for (number, (name, item)) in named.enumerated() {
                if stop.requested || (number % 512 == 511 && isCancelled()) { stop.requested = true; break }
                guard let values = try? item.resourceValues(forKeys: keySet) else { unreadableHere += 1; continue }
                counter.items += 1
                let allocated = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                if values.isSymbolicLink == true {
                    found.add(StorageNode(name: name, inside: path, kind: .link, size: allocated, fileCount: 1))
                } else if values.isDirectory == true {
                    if let volume = values.volumeIdentifier as? NSObject, let rootVolume, !volume.isEqual(rootVolume) {
                        found.add(StorageNode(name: name, inside: path, kind: .otherVolume))
                    } else {
                        // 7.27: a pool per subfolder, so its URLs and resource
                        // values are freed as the walk goes, not at its end.
                        found.add(autoreleasepool { read(item, StorageNode(name: name, inside: path, kind: .folder)) })
                    }
                } else {
                    var size = allocated
                    if (values.linkCount ?? 1) > 1 {
                        var status = stat()
                        if lstat(item.path, &status) == 0, !seenLinks.insert(InodeKey(device: status.st_dev, inode: status.st_ino)).inserted {
                            size = 0
                            skipped += 1
                        }
                    }
                    counter.bytes += size
                    found.addFile(size: size, under: counter.bytes / smallest) {
                        StorageNode(name: name, inside: path, kind: .file, size: size, fileCount: 1, modified: values.contentModificationDate)
                    }
                }
            }
            found.floor = counter.bytes / smallest
            node.finish(found, unreadable: false, unreadableHere: unreadableHere)
            return node
        }

        let top = read(root, StorageNode(name: root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent, url: root, kind: .folder))
        guard !stop.requested else { return nil }
        return Scan(root: top, hardLinksSkipped: skipped, elapsed: Date().timeIntervalSince(started))
    }

    // MARK: Map layout

    /// Pure: squarified treemap (Bruls, Huizing, van Wijk): rectangles for
    /// `sizes` (largest first) filling `rect`, each area in proportion and
    /// as close to square as rows allow. Zero sizes get an empty rect.
    public static func squarify(_ sizes: [Double], in rect: CGRect) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: sizes.count)
        let total = sizes.reduce(0) { $0 + max(0, $1) }
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }
        let scale = Double(rect.width * rect.height) / total
        let order = sizes.indices.filter { sizes[$0] > 0 }.sorted { sizes[$0] > sizes[$1] }
        var free = rect
        var row: [Int] = []

        func worst(_ row: [Int], side: Double) -> Double {
            let areas = row.map { sizes[$0] * scale }
            let sum = areas.reduce(0, +)
            guard let biggest = areas.max(), let smallest = areas.min(), sum > 0, smallest > 0 else { return .infinity }
            let sideSquared = side * side, sumSquared = sum * sum
            return max(sideSquared * biggest / sumSquared, sumSquared / (sideSquared * smallest))
        }

        func place(_ row: [Int]) {
            let areas = row.map { sizes[$0] * scale }
            let sum = areas.reduce(0, +)
            // Rounding can leave a sliver: nothing more fits, so the rest stay empty.
            guard sum > 0, free.width > 0.5, free.height > 0.5 else { return }
            if free.width >= free.height {
                // A column along the left edge.
                let width = CGFloat(sum / Double(free.height))
                var y = free.minY
                for (index, area) in zip(row, areas) {
                    let height = CGFloat(area) / width
                    result[index] = CGRect(x: free.minX, y: y, width: width, height: height)
                    y += height
                }
                free = CGRect(x: free.minX + width, y: free.minY, width: max(0, free.width - width), height: free.height)
            } else {
                // A row along the top edge.
                let height = CGFloat(sum / Double(free.width))
                var x = free.minX
                for (index, area) in zip(row, areas) {
                    let width = CGFloat(area) / height
                    result[index] = CGRect(x: x, y: free.minY, width: width, height: height)
                    x += width
                }
                free = CGRect(x: free.minX, y: free.minY + height, width: free.width, height: max(0, free.height - height))
            }
        }

        for index in order {
            let side = Double(min(free.width, free.height))
            if row.isEmpty || worst(row + [index], side: side) <= worst(row, side: side) {
                row.append(index)
            } else {
                place(row)
                row = [index]
            }
        }
        if !row.isEmpty { place(row) }
        return result
    }
}
