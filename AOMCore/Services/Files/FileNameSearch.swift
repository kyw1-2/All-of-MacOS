import Foundation

/// 9.5: what is typed, and how well a name fits it. Letters are compared
/// without their case; Korean and accented names are found however they are
/// written on the disk (whole syllables, or their parts as Finder has them).
public struct FileNameTerm: Equatable, Sendable {
    struct Word: Equatable, Sendable {
        /// The same word in its two spellings, one where they are alike.
        let spellings: [[UInt8]]
    }

    let words: [Word]
    /// "docs/plan": the last part is in the name, and "docs/" in the path of
    /// its folder. Nil without a folder.
    let path: String?

    /// Nil for what would find half of the disk: a single letter.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // The index uses POSIX separators, including slash before a Unicode
        // combining mark. A query must not match across packed-name delimiters.
        guard !text.utf8.contains(0) else { return nil }
        var path: String?
        if text.utf8.contains(47) {
            let isWhole = text.utf8.first == 47
            let parts = text.utf8.split(separator: 47).map { String(decoding: $0, as: UTF8.self) }
            let folder = parts.dropLast().joined(separator: "/")
            if !folder.isEmpty { path = ((isWhole ? "/" : "") + folder + "/").precomposedStringWithCanonicalMapping }
            text = parts.last ?? ""
        }
        let words = text.split(separator: " ").map(String.init)
        guard let longest = words.map(\.utf8.count).max(), longest > 1 else { return nil }
        self.path = path
        // The longest first: it rules out the most.
        self.words = words.sorted { $0.utf8.count > $1.utf8.count }.map { word in
            let whole = Array(word.precomposedStringWithCanonicalMapping.utf8), parts = Array(word.decomposedStringWithCanonicalMapping.utf8)
            return Word(spellings: whole == parts ? [whole] : [whole, parts])
        }
    }
}

public struct FileNameHit: Equatable, Sendable {
    public let path: String
    public let isFolder: Bool
    /// Smaller is better.
    let rank: Int
    public init(path: String, isFolder: Bool, rank: Int = 0) { (self.path, self.isFolder, self.rank) = (path, isFolder, rank) }
}

extension FileNameIndex {
    /// ASCII letters in lower case, everything else as it is.
    static let lower: [UInt8] = (0...255).map { $0 >= 65 && $0 <= 90 ? UInt8($0 + 32) : UInt8($0) }

    /// How a name fits: the whole of it, all but its extension, its beginning,
    /// the beginning of a word in it, or anywhere.
    static let ranks = 5

    /// Where `needle` is in `bytes`, from `start` on.
    @inline(__always)
    static func find(_ needle: UnsafeBufferPointer<UInt8>, in bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int, _ lower: UnsafeBufferPointer<UInt8>) -> Int? {
        let count = needle.count, first = needle[0], second = count > 1 ? needle[1] : 0
        guard end - start >= count else { return nil }
        var place = start
        let last = end - count
        while place <= last {
            if lower[Int(bytes[place])] == first, count == 1 || lower[Int(bytes[place + 1])] == second {
                var index = 2
                while index < count, lower[Int(bytes[place + index])] == needle[index] { index += 1 }
                if index >= count { return place }
            }
            place += 1
        }
        return nil
    }

    /// A match in one stretch of the names: where the name begins and ends.
    private struct Found {
        let start: Int
        let end: Int
        let rank: Int
    }

    /// The best `limit`, and how many there are.
    public func search(_ term: FileNameTerm, limit: Int = 200, readers: Int = 4) -> (hits: [FileNameHit], total: Int) {
        search(term, limit: limit, readers: readers, excluding: [])
    }

    fileprivate func search(_ term: FileNameTerm, limit: Int, readers: Int, excluding replaced: IndexSet) -> (hits: [FileNameHit], total: Int) {
        guard let long = term.words.first else { return ([], 0) }
        let found = AOMLocked([[Found]](repeating: [], count: Self.ranks)), total = AOMLocked(0)
        let most = term.path == nil ? 400 : 5000
        names.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self), size = bytes.count
            guard size > 0 else { return }
            // Each reader has a stretch of its own, which begins with a name.
            func edge(_ place: Int) -> Int {
                var place = place
                while place > 0, place < size, bytes[place - 1] != 0, bytes[place - 1] != Self.slash { place += 1 }
                return min(place, size)
            }
            DispatchQueue.concurrentPerform(iterations: readers) { reader in
                let from = edge(size / readers * reader), to = reader == readers - 1 ? size : edge(size / readers * (reader + 1))
                var own = [[Found]](repeating: [], count: Self.ranks), count = 0
                // 9.6.2: of a path, before a name takes a place. Those of other
                // folders took them all, and the one looked for wasn't found.
                var fits: [Int: Bool] = [:]
                func isInPath(_ start: Int) -> Bool {
                    guard let wanted = term.path else { return true }
                    let folder = self.folder(at: start)
                    if let known = fits[folder] { return known }
                    let answer = (path(of: folder) + "/").precomposedStringWithCanonicalMapping.lowercased().contains(wanted)
                    fits[folder] = answer
                    return answer
                }
                Self.lower.withUnsafeBufferPointer { lower in
                    for (index, spelling) in long.spellings.enumerated() {
                        spelling.withUnsafeBufferPointer { needle in
                            var place = from
                            while let hit = Self.find(needle, in: bytes, from: place, to: to, lower) {
                                var start = hit, end = hit
                                while start > from, bytes[start - 1] != 0, bytes[start - 1] != Self.slash { start -= 1 }
                                while end < to, bytes[end] != 0, bytes[end] != Self.slash { end += 1 }
                                place = end + 1
                                // FileNameIndex opens only well-formed caches;
                                // still never count or render an unterminated
                                // internal snapshot or cross-name match.
                                guard end < to, hit + needle.count <= end else { continue }
                                if bytes[start] == 46 && (end - start == 1 || (end - start == 2 && bytes[start + 1] == 46)) { continue }
                                if !replaced.isEmpty, replaced.contains(start) { continue }
                                // Found by the other spelling already.
                                if index > 0, long.spellings[0].withUnsafeBufferPointer({ Self.find($0, in: bytes, from: start, to: end, lower) }) != nil { continue }
                                guard term.words.dropFirst().allSatisfy({ word in
                                    word.spellings.contains { $0.withUnsafeBufferPointer { Self.find($0, in: bytes, from: start, to: end, lower) } != nil }
                                }), isInPath(start) else { continue }
                                count += 1
                                let rank = Self.rank(bytes, start: start, end: end, hit: hit, length: needle.count, words: term.words.count)
                                if own[rank].count < most { own[rank].append(Found(start: start, end: end, rank: rank)) }
                            }
                        }
                    }
                }
                found.withValue { all in for rank in own.indices { all[rank] += own[rank] } }
                total.withValue { $0 += count }
            }
        }
        var hits: [FileNameHit] = []
        for one in found.value.joined() {
            let folder = path(of: self.folder(at: one.start)) + "/", hit = folder + name(one.start, one.end)
            hits.append(FileNameHit(path: hit, isFolder: names.withUnsafeBytes { $0[one.end] } == Self.slash, rank: one.rank + Self.remoteness(of: hit)))
        }
        return (Self.best(hits, limit), total.value)
    }

    static func best(_ hits: [FileNameHit], _ limit: Int) -> [FileNameHit] {
        guard limit > 0 else { return [] }
        if FileRankPrefix.worthwhile(count: hits.count, limit: limit) {
            return FileRankPrefix.indices(count: hits.count, limit: limit) { i, j in
                let a = hits[i], b = hits[j]
                if a.rank != b.rank { return a.rank < b.rank }
                let x = a.path.utf8.count, y = b.path.utf8.count
                if x != y { return x < y }
                return a.path == b.path ? i < j : a.path < b.path
            }.map { hits[$0] }
        }
        return Array(hits.map { ($0, $0.path.utf8.count) }.sorted { ($0.0.rank, $0.1, $0.0.path) < ($1.0.rank, $1.1, $1.0.path) }.prefix(limit).map(\.0))
    }

    static func rank(_ bytes: UnsafeBufferPointer<UInt8>, start: Int, end: Int, hit: Int, length: Int, words: Int) -> Int {
        guard hit == start else {
            let before = bytes[hit - 1]
            let isLetter = before >= 0x80 || (before >= 0x30 && before <= 0x39) || (before | 0x20 >= 0x61 && before | 0x20 <= 0x7A)
            return isLetter ? 4 : 3
        }
        guard words == 1 else { return 2 }
        if start + length == end { return 0 }
        // Up to the dot of its extension.
        guard bytes[start + length] == 0x2E, !(start + length + 1..<end).contains(where: { bytes[$0] == 0x2E }) else { return 2 }
        return 1
    }

    /// What a person made comes before what apps keep: hidden, in the Library,
    /// inside an app, and among the parts of a project last.
    static func remoteness(of path: String) -> Int {
        if path.contains("/node_modules/") || path.contains("/.git/") || path.contains("/Caches/") || path.contains("/DerivedData/") { return 20 }
        if path.contains("/.") || path.contains("/Library/") || path.contains(".app/") || path.hasPrefix("/usr/") || path.hasPrefix("/private/") || path.hasPrefix("/opt/") { return 10 }
        return 0
    }

    // MARK: Which folder

    func name(_ start: Int, _ end: Int) -> String {
        names.withUnsafeBytes { String(decoding: $0[start..<end], as: UTF8.self) }
    }

    /// The folder whose names include the one at `place`: the last that begins
    /// there or before, of those with names.
    func folder(at place: Int) -> Int {
        var low = 0, high = folders.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if Int(folders[middle].start) <= place { low = middle } else { high = middle }
        }
        return low
    }

    func path(of folder: Int) -> String {
        if let paths { return paths[folder] }
        var parts: [String] = [], folder = folder
        while folders[folder].parent != Self.none {
            let start = Int(folders[folder].name)
            let end = names.withUnsafeBytes { bytes in
                var end = start
                while end < bytes.count, bytes[end] != 0, bytes[end] != Self.slash { end += 1 }
                return end
            }
            parts.append(name(start, end))
            folder = Int(folders[folder].parent)
        }
        return parts.reversed().reduce(root) { $0 + "/" + $1 }
    }
}

/// What has changed since an index was made: folders that were read again.
/// They stand in for their old names until the next index.
public struct FileNameChanges: Sendable {
    /// Of each folder: its names as in the index.
    private(set) var folders: [String: [UInt8]] = [:]
    /// All of them, to be looked through at once.
    private var index: FileNameIndex?
    // Byte spans of original directories superseded by this event stream.
    private var replaced = IndexSet()
    /// Removed directory trees must stay excluded from the original index
    /// even if a new directory is made later under the same name.
    private var removedTrees = Set<String>()
    private var base: FileNameIndex?
    public var count: Int { folders.count }
    public private(set) var revision: UInt64 = 0

    public init() {}

    /// Kept by apps, and new at every turn: they are as the index has them.
    static let restless = ["/Caches/", "/DerivedData/", "/.build/", "/.git/", "/node_modules/", "/Logs/", "/WebKit/", "/tmp/"]

    /// Reads folders again, and those that are new in them to their end.
    /// False when there are more than `limit`: then a new index is quicker.
    public mutating func read(_ paths: some Sequence<String>, in index: FileNameIndex?, limit: Int = 4000,
                              sparing spared: Set<String> = FileNameIndex.spared) -> Bool {
        if base !== index {
            base = index
            replaced = []
            if let index {
                for path in folders.keys { rememberSpan(path, in: index) }
                for path in removedTrees { replaced.formUnion(index.spans(inTree: path)) }
            }
        }
        var waiting = Array(Set(paths)), known: Set<String> = []
        var touched = false
        defer {
            if touched { join(); revision &+= 1 }
        }
        while let path = waiting.popLast() {
            guard known.count <= limit, folders.count <= limit, removedTrees.count <= limit else { return false }
            guard known.insert(path).inserted, !Self.isSpared(path, spared) else { continue }
            touched = true
            let before = folders[path]
            let span = before == nil ? index.flatMap { rememberSpan(path, in: $0) } : nil
            guard let now = FileNameIndex.names(in: path.isEmpty ? "/" : path) else {
                forgetTree(path, in: index)
                folders[path] = []
                continue
            }
            // A folder moved here brings what is in it, and tells of itself
            // alone. A folder removed/moved away takes all its old names too.
            let old: Set<String>
            if let before { old = Self.folderNames(before) }
            else if removedTrees.contains(where: { Self.isInsideTree(path, root: $0) }) { old = [] }
            else if let span, let index { old = index.names.withUnsafeBytes { Self.folderNames(Array($0[span])) } }
            else { old = [] }
            let new = Set(now.folders)
            for gone in old.subtracting(new) { forgetTree(path + "/" + gone, in: index) }
            folders[path] = now.names
            waiting += new.subtracting(old).map { path + "/" + $0 }
        }
        return folders.count <= limit && removedTrees.count <= limit
    }

    private static func isInsideTree(_ path: String, root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    private mutating func forgetTree(_ path: String, in base: FileNameIndex?) {
        // Supersede descendants from both the original and the overlay. In
        // particular, they must not occupy the capped results before lstat.
        folders = folders.filter { !Self.isInsideTree($0.key, root: path) }
        guard !removedTrees.contains(where: { Self.isInsideTree(path, root: $0) }) else { return }
        removedTrees = removedTrees.filter { !Self.isInsideTree($0, root: path) }
        removedTrees.insert(path)
        if let base { replaced.formUnion(base.spans(inTree: path)) }
    }

    @discardableResult private mutating func rememberSpan(_ path: String, in base: FileNameIndex) -> Range<Int>? {
        guard let folder = base.number(of: path), base.folders.indices.contains(folder) else { return nil }
        let start = Int(base.folders[folder].start)
        let end = folder + 1 < base.folders.count ? Int(base.folders[folder + 1].start) : base.names.count
        guard start < end else { return nil }
        replaced.insert(integersIn: start..<end)
        return start..<end
    }

    /// Filter superseded entries before counting and ranking. Removing
    /// them after taking the first page leaves holes and inflates totals.
    public func search(_ term: FileNameTerm, in original: FileNameIndex, limit: Int = 200) -> (hits: [FileNameHit], total: Int) {
        guard base === original else { return merged(into: original.search(term, limit: limit), for: term, limit: limit) }
        let kept = original.search(term, limit: limit, readers: 4, excluding: replaced)
        guard let index else { return kept }
        let own = index.search(term, limit: limit, readers: 1)
        return (FileNameIndex.best(kept.hits + own.hits, limit), kept.total + own.total)
    }

    private mutating func join() {
        var starts: [FileNameIndex.Folder] = [], names = Data(), paths: [String] = []
        for (path, own) in folders where !own.isEmpty {
            starts.append(.init(start: UInt32(names.count), parent: FileNameIndex.none, name: 0))
            names.append(contentsOf: own)
            paths.append(path)
        }
        index = paths.isEmpty ? nil : FileNameIndex(root: "", folders: starts, names: names, event: 0, made: .distantPast, count: 0, closed: 0, paths: paths)
    }

    static func isSpared(_ path: String, _ spared: Set<String>) -> Bool {
        restless.contains { (path + "/").contains($0) } || spared.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    static func folderNames(_ names: [UInt8]) -> Set<String> {
        var result = Set<String>(), start = 0
        for (place, byte) in names.enumerated() where byte == 0 || byte == FileNameIndex.slash {
            if byte == FileNameIndex.slash { result.insert(String(decoding: names[start..<place], as: UTF8.self)) }
            start = place + 1
        }
        return result
    }

    /// Together with what the index has: a folder that was read again counts
    /// as it is now.
    public func merged(into found: (hits: [FileNameHit], total: Int), for term: FileNameTerm, limit: Int = 200) -> (hits: [FileNameHit], total: Int) {
        guard !folders.isEmpty || !removedTrees.isEmpty else { return found }
        let kept = found.hits.filter { hit in
            let parent = String(hit.path[..<(hit.path.lastIndex(of: "/") ?? hit.path.startIndex)])
            return folders[parent] == nil && !removedTrees.contains { Self.isInsideTree(hit.path, root: $0) }
        }
        let own: (hits: [FileNameHit], total: Int) = index?.search(term, limit: limit, readers: 1) ?? ([], 0)
        return (FileNameIndex.best(kept + own.hits, limit), found.total - (found.hits.count - kept.count) + own.total)
    }
}

extension FileNameIndex {
    /// Name ranges for the directory and all indexed descendants. The table
    /// isn't in depth-first order: follow its child links in the packed names
    /// rather than walking the entire disk index or assuming adjacent spans.
    fileprivate func spans(inTree path: String) -> IndexSet {
        guard let first = number(of: path) else { return [] }
        if first == 0 { return IndexSet(integersIn: 0..<names.count) }
        var ranges = IndexSet()
        var waiting = [first]
        names.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            while let folder = waiting.popLast() {
                let start = Int(folders[folder].start)
                let end = folder + 1 < folders.count ? Int(folders[folder + 1].start) : bytes.count
                guard start < end else { continue }
                ranges.insert(integersIn: start..<end)
                var from = start
                for offset in start..<end where bytes[offset] == 0 || bytes[offset] == Self.slash {
                    if bytes[offset] == Self.slash, let child = byName[UInt32(from)], child > folder {
                        waiting.append(child)
                    }
                    from = offset + 1
                }
            }
        }
        return ranges
    }

    func number(of path: String) -> Int? {
        guard !folders.isEmpty, path == root || path.hasPrefix(root + "/") else { return nil }
        var folder = 0
        for part in path.dropFirst(root.count).split(separator: "/") {
            let start = Int(folders[folder].start), end = folder + 1 < folders.count ? Int(folders[folder + 1].start) : names.count
            let wanted = Array(part.utf8) + [Self.slash]
            let nonASCII = wanted.contains { $0 >= 128 }
            let place: Int? = names.withUnsafeBytes { bytes in
                var from = start
                for index in start..<end where bytes[index] == 0 || bytes[index] == Self.slash {
                    if index + 1 - from == wanted.count, bytes[from...index].elementsEqual(wanted) { return from }
                    if bytes[index] == Self.slash, nonASCII,
                       String(decoding: bytes[from..<index], as: UTF8.self) == part { return from }
                    from = index + 1
                }
                return nil
            }
            guard let place, let next = byName[UInt32(place)] else { return nil }
            folder = next
        }
        return folder
    }
}
