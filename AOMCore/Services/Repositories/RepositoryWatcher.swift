import CoreServices
import Foundation

/// 9.4 (Repositories): tells which repositories something changed in, while
/// their list is on screen. One FSEvents stream; it costs nothing between
/// changes and ends with the window.
public final class RepositoryWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.repositories.events", qos: .utility)
    public private(set) var paths: [String] = []
    /// The real path of each, as macOS names it, with the one asked for.
    private let real = AOMLocked<[(real: String, asked: String)]>([])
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
        real.value = sorted.map { (Self.realPath($0), $0) }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let changed = (Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray) as? [String] ?? []
            Unmanaged<RepositoryWatcher>.fromOpaque(info).takeUnretainedValue().received(changed)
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
        stream = created
        paths = sorted
    }

    public func stop() {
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

    private func received(_ changed: [String]) {
        if let onFiles { onFiles(changed); return }
        let hits = Self.hits(changed, in: real.value)
        guard !hits.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.onChange?(hits) }
    }
}
