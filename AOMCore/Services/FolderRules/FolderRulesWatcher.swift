import CoreServices
import Foundation

/// Watches the folders that have active rules with one FSEvents stream.
/// ResilientFileWatcher watches a single file with a recovery poll, so it
/// doesn't fit: FSEvents reports changes anywhere below a folder, costs
/// nothing between events, and survives renames of the folder's contents.
/// Events are coalesced (1 s latency) and reported on the main queue as the
/// watched folders they fall under.
public final class FolderRulesWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.folder-rules.events", qos: .utility)
    public private(set) var paths: [String] = []

    /// A watched folder, as it is configured and as macOS names it, and
    /// whether what happens inside its subfolders matters.
    struct Folder: Equatable {
        var watched: String
        var real: String
        var isDeep = false
    }
    private let folders = AOMLocked<[Folder]>([])
    /// Called on the main queue with the watched folder paths that changed.
    public var onChange: (([String]) -> Void)?

    deinit { stop() }

    /// Starts, restarts or stops the stream for exactly these folders.
    /// `deep`: those with a rule that looks into subfolders.
    public func watch(_ newPaths: [String], deep: Set<String> = []) {
        let sorted = Array(Set(newPaths)).sorted()
        guard sorted != paths || (stream == nil && !sorted.isEmpty) else {
            folders.withValue { list in
                for index in list.indices { list[index].isDeep = deep.contains(list[index].watched) }
            }
            return
        }
        stop()
        paths = sorted
        guard !sorted.isEmpty else { return }
        folders.value = sorted.map {
            Folder(watched: $0, real: URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path, isDeep: deep.contains($0))
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
                                             | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderRulesWatcher>.fromOpaque(info).takeUnretainedValue()
            let changed = (Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray) as? [String] ?? []
            var flags: [FSEventStreamEventFlags] = []
            for index in 0..<count { flags.append(eventFlags[index]) }
            watcher.received(changed, flags: flags)
        }
        guard let created = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, sorted as CFArray,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags) else {
            paths = []
            return
        }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            paths = []
            return
        }
        stream = created
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        paths = []
    }

    /// Pure: the watched folders a change matters to. macOS names the folder
    /// whose contents changed. 9.2: one below a watched folder counts only if
    /// a rule looks there. A build or a sync in some subfolder of Downloads had
    /// every item of Downloads read again every few seconds.
    static func hits(_ changed: [String], in folders: [Folder]) -> Set<String> {
        var hits: Set<String> = []
        for path in changed {
            let real = (path as NSString).standardizingPath
            for folder in folders where !hits.contains(folder.watched) {
                let isOwn = real == folder.real || real == folder.watched
                let isBelow = folder.isDeep && (real.hasPrefix(folder.real + "/") || real.hasPrefix(folder.watched + "/"))
                // A parent of the folder changed (WatchRoot: moved or deleted).
                if isOwn || isBelow || folder.real.hasPrefix(real + "/") { hits.insert(folder.watched) }
            }
        }
        return hits
    }

    private func received(_ changed: [String], flags: [FSEventStreamEventFlags]) {
        let hits = Self.hits(changed, in: folders.value)
        guard !hits.isEmpty else { return }
        let folders = Array(hits)
        DispatchQueue.main.async { [weak self] in self?.onChange?(folders) }
    }

    public init() {}
}
