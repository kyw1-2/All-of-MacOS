import CoreServices
import Foundation

/// 9.4: the files that appear in some folders, or get a name there, at any
/// depth. Costs nothing between them. `FolderRulesWatcher` tells which folder
/// changed, and one has to look for what; this one names the file.
public final class NewFileWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.new-files", qos: .utility)
    public private(set) var folders: [String] = []
    /// On `queue`.
    private let found: ([String]) -> Void

    public init(_ found: @escaping ([String]) -> Void) { self.found = found }
    deinit { stop() }

    @discardableResult
    public func watch(_ wanted: [String]) -> Bool {
        guard wanted != folders || stream == nil else { return true }
        stop()
        guard !wanted.isEmpty else { return true }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let named = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed)
            let list = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray) as? [String] ?? []
            let new = (0..<min(count, list.count)).filter { flags[$0] & named != 0 }.map { list[$0] }
            if !new.isEmpty { Unmanaged<NewFileWatcher>.fromOpaque(info).takeUnretainedValue().found(new) }
        }
        guard let created = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, wanted as CFArray,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, flags) else { return false }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        stream = created
        folders = wanted
        return true
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        folders = []
    }
}
