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
    private var registration: Registration?
    public private(set) var paths: [String] = []

    /// A watched folder, as it is configured and as macOS names it, and
    /// whether what happens inside its subfolders matters.
    struct Folder: Equatable {
        var watched: String
        var real: String
        var isDeep = false
    }

    /// What changed: the watched folder, and the folders in it (itself
    /// included) whose contents did; nil when macOS can't say which.
    public typealias Changes = [String: Set<String>?]
    /// Called on the main queue.
    public var onChange: ((Changes) -> Void)?

    deinit { stop() }

    /// Starts, restarts or stops the stream for exactly these folders.
    /// `deep`: those with a rule that looks into subfolders.
    public func watch(_ newPaths: [String], deep: Set<String> = []) {
        let sorted = Array(Set(newPaths)).sorted()
        guard sorted != paths || (stream == nil && !sorted.isEmpty) else {
            registration?.deep.value = deep
            return
        }
        stop()
        guard !sorted.isEmpty else { return }
        let subscription = Registration(sorted, deep: deep) { [weak self] in self?.onChange?($0) }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(subscription).toOpaque(),
            retain: { raw in
                if let raw { _ = Unmanaged<Registration>.fromOpaque(raw).retain() }
                return raw
            }, release: { raw in
                if let raw { Unmanaged<Registration>.fromOpaque(raw).release() }
            }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
                                             | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, eventFlags, _ in
            guard let info else { return }
            let watcher = Unmanaged<Registration>.fromOpaque(info).takeUnretainedValue()
            let changed = (Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray) as? [String] ?? []
            var flags: [FSEventStreamEventFlags] = []
            for index in 0..<count { flags.append(eventFlags[index]) }
            watcher.received(changed, flags: flags)
        }
        guard let created = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, sorted as CFArray,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0, flags) else {
            subscription.stop()
            return
        }
        FSEventStreamSetDispatchQueue(created, subscription.queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            subscription.stop()
            return
        }
        paths = sorted
        registration = subscription
        stream = created
    }

    public func stop() {
        if let old = registration {
            old.stop()
            // A callback may be starting on its queue as the stream lets go of it.
            old.queue.async { withExtendedLifetime(old) {} }
            registration = nil
        }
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
    /// `vague`: those of `changed` below which anything may have changed.
    static func changes(_ changed: [String], vague: Set<String> = [], in folders: [Folder]) -> Changes {
        var changes: Changes = [:]
        for path in changed {
            let real = (path as NSString).standardizingPath
            for folder in folders {
                if real == "/" || folder.real.hasPrefix(real + "/") {
                    // A parent of the folder changed (WatchRoot: moved or
                    // deleted), or macOS lost count.
                    changes.updateValue(nil, forKey: folder.watched)
                    continue
                }
                let below = [folder.real, folder.watched].first { real == $0 || folder.isDeep && real.hasPrefix($0 + "/") }
                guard let below else { continue }
                if vague.contains(path) {
                    changes.updateValue(nil, forKey: folder.watched)
                } else if let known = changes[folder.watched] {
                    if var inside = known {
                        inside.insert(folder.watched + real.dropFirst(below.count))
                        changes.updateValue(inside, forKey: folder.watched)
                    }
                } else {
                    changes.updateValue([folder.watched + real.dropFirst(below.count)], forKey: folder.watched)
                }
            }
        }
        return changes
    }

    static func hits(_ changed: [String], in folders: [Folder]) -> Set<String> { Set(changes(changed, in: folders).keys) }

    // Each stream has its own queue. Subscribe immediately, but resolve links
    // before the first event is matched, without delaying a replacement stream.
    final class Registration: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.kyw.allofmacos.folder-rules.events", qos: .utility)
        let deep: AOMLocked<Set<String>>
        private let active = AOMLocked(true)
        private var folders: [Folder] = [] // event queue only
        private let changed: (Changes) -> Void

        init(_ paths: [String], deep: Set<String>,
             resolve: @escaping @Sendable (String) -> String = { URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path },
             changed: @escaping (Changes) -> Void) {
            self.deep = AOMLocked(deep)
            self.changed = changed
            queue.async { [weak self] in
                guard let self else { return }
                for path in paths {
                    guard active.value else { return }
                    folders.append(Folder(watched: path, real: resolve(path)))
                }
            }
        }

        func stop() { active.value = false }

        func received(_ paths: [String], flags: [FSEventStreamEventFlags]) {
            guard active.value else { return }
            let current = deep.value
            for i in folders.indices { folders[i].isDeep = current.contains(folders[i].watched) }
            let lost = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
            let vague = Set(zip(paths, flags).filter { $1 & lost != 0 }.map(\.0))
            let changes = FolderRulesWatcher.changes(paths, vague: vague, in: folders)
            guard !changes.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, active.value else { return }
                changed(changes)
            }
        }
    }

    public init() {}
}
