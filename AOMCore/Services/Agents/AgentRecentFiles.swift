import Foundation

/// A bounded newest-first index of metadata only. Never cut an unordered
/// directory traversal off at an arbitrary number of old files.
public enum AgentRecentFiles {
    public struct Entry: Equatable {
        public let url: URL
        public let date: Date

        public init(url: URL, date: Date) {
            self.url = url
            self.date = date
        }

        fileprivate func precedes(_ other: Entry) -> Bool {
            if date != other.date { return date < other.date }
            return url.path > other.url.path
        }
    }

    /// The oldest retained item is at the root. Inserting N candidates costs
    /// O(N log K) time and O(K) memory, for K requested files.
    public struct Newest {
        private let limit: Int
        private var heap: [Entry] = []

        public init(limit: Int) { self.limit = max(0, limit) }

        public mutating func add(_ entry: Entry) {
            guard limit > 0 else { return }
            if heap.count < limit {
                heap.append(entry)
                var i = heap.count - 1
                while i > 0 {
                    let parent = (i - 1) / 2
                    guard heap[i].precedes(heap[parent]) else { break }
                    heap.swapAt(i, parent)
                    i = parent
                }
            } else {
                guard heap[0].precedes(entry) else { return }
                heap[0] = entry
                var i = 0
                while 2 * i + 1 < heap.count {
                    let left = 2 * i + 1, right = left + 1
                    let child = right < heap.count && heap[right].precedes(heap[left]) ? right : left
                    guard heap[child].precedes(heap[i]) else { break }
                    heap.swapAt(i, child)
                    i = child
                }
            }
        }

        public var sorted: [Entry] { heap.sorted { $1.precedes($0) } }
    }

    public struct Listing {
        public var entries: [Entry]
        /// False means cancellation, timeout, or something could not be read.
        public var complete: Bool
        /// Cancellation, the time limit or an unreadable root ended it early.
        public var isCut = false

        /// A listing cut short cannot establish which files are newest. Useful
        /// for callers that must not treat an old quota as the current one. One
        /// file that went, or one folder that can't be read, doesn't stop it.
        public var confirmedNewest: [Entry]? { isCut ? nil : entries }
    }

    public enum Layout: Equatable {
        case codex, claude
    }

    public static func listing(home: URL, layout: Layout, limit: Int, deadline: Date? = nil) -> Listing {
        var newest = Newest(limit: limit)
        guard limit > 0 else { return Listing(entries: [], complete: true) }
        let manager = FileManager.default
        // ~/.codex and ~/.claude are links where they are kept elsewhere (dotfiles, another disk).
        let root = home.appendingPathComponent(layout == .codex ? ".codex/sessions" : ".claude/projects").resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        // Missing source is an empty listing. Other enumeration errors are not.
        do {
            let values = try root.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else {
                return Listing(entries: [], complete: false, isCut: true)
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return Listing(entries: [], complete: true)
        } catch {
            return Listing(entries: [], complete: false, isCut: true)
        }
        var complete = true, isCut = false
        guard let walker = manager.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles],
                                              errorHandler: { _, _ in complete = false; return true }) else {
            return Listing(entries: [], complete: false, isCut: true)
        }
        for case let url as URL in walker {
            if Task.isCancelled || deadline.map({ Date() >= $0 }) == true { (complete, isCut) = (false, true); break }
            let depth = walker.level
            guard let values = try? url.resourceValues(forKeys: keys) else { complete = false; walker.skipDescendants(); continue }
            // Do not follow individual aliases out of these record roots.
            if values.isSymbolicLink == true { walker.skipDescendants(); continue }
            if layout == .claude {
                // Claude logs are direct files of a project, not memory,
                // subagents or arbitrary descendant JSONL files.
                if depth >= 2 { walker.skipDescendants() }
                guard depth == 2 else { continue }
            }
            guard url.pathExtension == "jsonl", values.isRegularFile == true,
                  let date = values.contentModificationDate else { continue }
            newest.add(Entry(url: url, date: date))
        }
        return Listing(entries: newest.sorted, complete: complete, isCut: isCut)
    }
}
