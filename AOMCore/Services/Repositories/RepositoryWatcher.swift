import CoreServices
import Foundation

/// 9.4 (Repositories): tells which repositories something changed in, while
/// their list is on screen. One FSEvents stream; it costs nothing between
/// changes and ends with the window.
public final class RepositoryWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.repositories.events", qos: .utility)
    public private(set) var paths: [String] = []
    private var registration: Registration?
    /// Called on the main queue.
    public var onChange: ((Set<String>) -> Void)?
    /// Instead of that, for who follows files and not repositories: the files
    /// that changed, on the queue they are told on.
    private let onFiles: (([String]) -> Void)?
    private let latency: TimeInterval

    public init() { (onFiles, latency) = (nil, 1) }
    public init(latency: TimeInterval, onFiles: @escaping ([String]) -> Void) { (self.onFiles, self.latency) = (onFiles, latency) }
    deinit { stop() }

    public func watch(_ repositories: [String]) {
        let sorted = Array(Set(repositories)).sorted()
        guard sorted != paths else { return }
        stop()
        guard !sorted.isEmpty else { return }
        // Let the stream retain its own registration, never a dangling
        // pointer to the watcher or the paths from a later subscription.
        let subscription = Registration(sorted.map { (Self.realPath($0), $0) }, files: onFiles) { [weak self] in
            self?.onChange?($0)
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(subscription).toOpaque(),
            retain: { raw in
                if let raw { _ = Unmanaged<Registration>.fromOpaque(raw).retain() }
                return raw
            }, release: { raw in
                if let raw { Unmanaged<Registration>.fromOpaque(raw).release() }
            }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let changed = (Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray) as? [String] ?? []
            Unmanaged<Registration>.fromOpaque(info).takeUnretainedValue().receive(changed)
        }
        guard let created = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, sorted as CFArray,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                                FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | (onFiles == nil ? 0 : kFSEventStreamCreateFlagFileEvents))) else { return }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        registration = subscription
        stream = created
        paths = sorted
    }

    public func stop() {
        registration?.stop()
        registration = nil
        paths = []
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// The path as macOS names it in its events. Foundation leaves `/private`
    /// out of it, and no change in a folder there was ever told.
    static func realPath(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    /// Pure: the innermost repository each change lies in. git's own store of
    /// objects fills up during a fetch and says nothing new by itself.
    static func hits(_ changed: [String], in repositories: [(real: String, asked: String)]) -> Set<String> {
        Set(changed.compactMap { path -> String? in
            let path = path.hasSuffix("/") ? String(path.dropLast()) : path
            guard !path.contains("/.git/objects"), !path.contains("/node_modules/") else { return nil }
            return repositories.filter { path == $0.real || path.hasPrefix($0.real + "/") }.max { $0.real.count < $1.real.count }?.asked
        })
    }

    final class Registration: @unchecked Sendable {
        private let active = AOMLocked(true)
        private let paths: [(real: String, asked: String)]
        private let files: (([String]) -> Void)?
        private let change: (Set<String>) -> Void

        init(_ paths: [(real: String, asked: String)], files: (([String]) -> Void)?, change: @escaping (Set<String>) -> Void) {
            self.paths = paths
            self.files = files
            self.change = change
        }

        func stop() { active.value = false }

        func receive(_ changed: [String]) {
            guard active.value else { return }
            if let files { files(changed); return }
            let hits = RepositoryWatcher.hits(changed, in: paths)
            guard !hits.isEmpty else { return }
            DispatchQueue.main.async { [self] in
                if active.value { change(hits) }
            }
        }
    }
}
