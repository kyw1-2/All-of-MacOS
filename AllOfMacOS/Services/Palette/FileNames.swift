import AOMCore
import AppKit
import CoreServices

/// 9.5: files by their name, as fast as it is typed: hidden ones and those
/// inside apps too, which Spotlight leaves out. A list of all names is on the
/// disk; it is opened with the launcher's search and let go with it, and only
/// then macOS is asked what has changed since. In between nothing runs.
@MainActor
final class FileNames: ObservableObject, AOMExtraService {
    static let shared = FileNames()

    enum State: Equatable {
        case off, needsAccess, making, ready(count: Int, made: Date), failed
    }

    @Published private(set) var state: State = .off
    /// Folders macOS keeps AOM out of.
    @Published private(set) var closed = 0
    private var isOn = false
    private var opening: Task<Void, Never>?
    /// More is known than at the last answer.
    var changed: (() -> Void)?
    private var making: Task<Void, Never>?
    private let shelf = Shelf()

    nonisolated static var file: URL {
        AOMSupportDirectory.file("FileNames/names.index")
    }

    /// The day's changes are read on top; a list older than that is made anew.
    static let freshFor: TimeInterval = 24 * 3600

    // MARK: On and off

    func start() {
        guard !isOn, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        isOn = true
        if FileManager.default.fileExists(atPath: Self.file.path) {
            state = .ready(count: 0, made: (try? FileManager.default.attributesOfItem(atPath: Self.file.path)[.modificationDate] as? Date) ?? .distantPast)
        } else {
            make()
        }
    }

    /// The list goes with the switch.
    func stop() {
        guard isOn else { return }
        isOn = false
        making?.cancel()
        making = nil
        close()
        (state, closed) = (.off, 0)
        try? FileManager.default.removeItem(at: Self.file.deletingLastPathComponent())
    }

    func settingsChanged() {}

    /// Without full access every protected folder would ask in turn.
    private var mayRead: Bool { AOMPermission.fullDiskAccessGranted == true }

    func make() {
        guard isOn, making == nil else { return }
        guard mayRead else { state = .needsAccess; return }
        if case .ready = state {} else { state = .making }
        let stopped = AOMLocked(false)
        // 9.6.2: under a name of its own until it is seen that it is still
        // wanted. Turned off while it was written, the list came back.
        let staged = Self.file.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).partial")
        making = Task { [weak self, shelf] in
            let isWritten = await withTaskCancellationHandler {
                await Task.detached(priority: .utility) { () -> Bool in
                    guard let index = FileNameIndex.build(event: FSEventsGetCurrentEventId(), isCancelled: { stopped.value }),
                          !stopped.value, (try? index.write(to: staged)) != nil else { return false }
                    return true
                }.value
            } onCancel: { stopped.withValue { $0 = true } }
            guard let self, self.isOn, !Task.isCancelled else {
                try? FileManager.default.removeItem(at: staged)
                if self?.isOn != true { try? FileManager.default.removeItem(at: Self.file.deletingLastPathComponent()) }
                return
            }
            let isNamed = isWritten && rename(staged.path, Self.file.path) == 0
            if !isNamed { try? FileManager.default.removeItem(at: staged) }
            let made = isNamed ? await Task.detached(priority: .utility) { FileNameIndex(contentsOf: Self.file) }.value : nil
            guard self.isOn, !Task.isCancelled else { return }
            self.making = nil
            guard let made else { self.state = .failed; return }
            self.tell(made)
            if self.opening != nil { self.put(made) }
        }
    }

    private func tell(_ index: FileNameIndex) {
        state = .ready(count: index.count, made: index.made)
        closed = index.closed
    }

    // MARK: While something is looked for

    /// With the first letter.
    func open() {
        guard isOn, opening == nil else { return }
        opening = Task { [weak self] in
            let index = await Task.detached(priority: .userInitiated) { FileNameIndex(contentsOf: Self.file) }.value
            guard let self, self.isOn, !Task.isCancelled, self.opening != nil else { return }
            guard let index else { self.make(); return }
            self.put(index)
            if Date().timeIntervalSince(index.made) > Self.freshFor { self.make() }
        }
    }

    /// The launcher is gone.
    func close() {
        opening?.cancel()
        opening = nil
        changed = nil
        shelf.close()
    }

    private func put(_ index: FileNameIndex) {
        tell(index)
        shelf.open(index, changed: { [weak self] in self?.changed?() }, overflow: { [weak self] in self?.overflowed() })
        changed?()
    }

    /// More has changed than is worth reading one by one.
    private func overflowed() {
        guard case .ready(_, let made) = state, Date().timeIntervalSince(made) > 1800 else { return }
        make()
    }

    struct Answer: Sendable {
        let hits: [PaletteFileHit]
        let total: Int
    }

    /// Nil while there is no list, or for a term that names nothing.
    func find(_ text: String) async -> Answer? {
        guard isOn, let term = FileNameTerm(text) else { return nil }
        await opening?.value
        guard !Task.isCancelled, isOn, opening != nil else { return nil }
        let shelf = shelf
        return await Task.detached(priority: .userInitiated) { () -> Answer? in
            guard let found = shelf.find(term) else { return nil }
            // What is gone since is not shown.
            let hits = found.hits.compactMap { hit -> PaletteFileHit? in
                var facts = stat()
                guard lstat(hit.path, &facts) == 0 else { return nil }
                return PaletteFileHit(url: URL(fileURLWithPath: hit.path, isDirectory: hit.isFolder),
                                      date: Date(timeIntervalSince1970: Double(facts.st_mtimespec.tv_sec)), isFolder: hit.isFolder)
            }
            return Answer(hits: hits, total: max(hits.count, found.total - (found.hits.count - hits.count)))
        }.value
    }

    // MARK: The open list

    /// The list and what has changed since, for whoever looks something up.
    private final class Shelf: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.kyw.allofmacos.file-names", qos: .userInitiated)
        private let current = AOMLocked<Observation?>(nil)
        private var stream: FSEventStreamRef?

        func open(_ index: FileNameIndex, changed: @escaping @MainActor () -> Void, overflow: @escaping @MainActor () -> Void) {
            close()
            let session = Observation(index, changed: changed, overflow: overflow)
            current.value = session
            var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(session).toOpaque(),
                retain: { raw in
                    if let raw { _ = Unmanaged<Observation>.fromOpaque(raw).retain() }
                    return raw
                }, release: { raw in
                    if let raw { Unmanaged<Observation>.fromOpaque(raw).release() }
                }, copyDescription: nil)
            let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
                guard let info else { return }
                let list = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray) as? [String] ?? []
                let lost = (0..<count).contains { flags[$0] & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 }
                Unmanaged<Observation>.fromOpaque(info).takeUnretainedValue().changed(list, lost: lost)
            }
            guard let made = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, ["/"] as CFArray, index.event, 0.3,
                                                 FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes)) else { return }
            FSEventStreamSetDispatchQueue(made, queue)
            guard FSEventStreamStart(made) else {
                FSEventStreamInvalidate(made)
                FSEventStreamRelease(made)
                return
            }
            stream = made
        }

        func close() {
            current.value?.close()
            current.value = nil
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
            stream = nil
        }

        func find(_ term: FileNameTerm) -> (hits: [FileNameHit], total: Int)? {
            current.value?.find(term)
        }
    }

    /// Each stream has its own state. Closing invalidates queued deliveries
    /// without waiting for the file event queue to finish directory I/O.
    final class Observation: @unchecked Sendable {
        private let index: FileNameIndex
        private let changes = AOMLocked<FileNameChanges?>(FileNameChanges())
        private let told: @MainActor () -> Void
        private let overflow: @MainActor () -> Void
        private var reportedLoss = false // serial event queue only

        init(_ index: FileNameIndex, changed: @escaping @MainActor () -> Void, overflow: @escaping @MainActor () -> Void) {
            self.index = index
            self.told = changed
            self.overflow = overflow
        }

        func close() { changes.value = nil }

        func changed(_ paths: [String], lost: Bool, sparing spared: Set<String> = FileNameIndex.spared) {
            guard var next = changes.value else { return }
            let before = next.revision
            let data = "/System/Volumes/Data"
            let folders = paths.map { path -> String in
                let path = path.hasPrefix(data) ? String(path.dropFirst(data.count)) : path
                return path.hasSuffix("/") ? String(path.dropLast()) : path
            }
            let isWhole = next.read(folders, in: index, sparing: spared)
            let didRead = before != next.revision
            let needsRebuild = !reportedLoss && (!isWhole || lost)
            guard didRead || needsRebuild else { return }
            if didRead { changes.withValue { if $0 != nil { $0 = next } } }
            if needsRebuild { reportedLoss = true }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.changes.value != nil else { return }
                if didRead { self.told() }
                if needsRebuild, self.changes.value != nil { self.overflow() }
            }
        }

        func find(_ term: FileNameTerm) -> (hits: [FileNameHit], total: Int)? {
            changes.value?.search(term, in: index)
        }
    }
}
