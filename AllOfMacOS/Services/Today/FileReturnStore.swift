import AOMCore
import AppKit

/// 9.8: the files to come back to. Today and the launcher read the same store.
@MainActor
final class FileReturnStore: ObservableObject {
    static let shared = FileReturnStore.local()
    /// Posted on the main queue after `items` changed.
    nonisolated static let didChange = Notification.Name("AOMFileReturnsDidChange")

    enum Kept: Equatable {
        /// macOS will tell it at this moment.
        case notifies(Date)
        /// Kept, but notifications are off for AOM: Today shows it.
        case todayOnly(Date)
        case failed(String)
    }

    enum Place: Equatable {
        case here(URL)
        /// Why it can't be found: "“Backup” isn't connected".
        case missing(String)
    }

    /// By time.
    @Published private(set) var items: [FileReturn] = []
    /// A notification was pressed; the app shows that row.
    var onOpen: ((UUID) -> Void)? {
        didSet {
            if let (id, version) = waiting, let onOpen {
                waiting = nil
                if valid(id, version) { onOpen(id) }
            }
        }
    }

    private var waiting: (UUID, Int)?
    private let alerts: FileReturnAlerts
    private let files: FileReturnFiles
    private let now: () -> Date
    private let save: ([FileReturn]) throws -> Void
    private var started = false
    private var busy = false
    private struct Waiter {
        let id: UUID
        let ready: CheckedContinuation<Bool, Never>
    }
    private var queue: [Waiter] = []
    private var observer: NSObjectProtocol?

    convenience init(items: [FileReturn] = []) {
        self.init(items: items, alerts: FileReturnNotifications(), files: FileReturnFiles(), now: Date.init, save: { _ in })
    }

    init(items: [FileReturn], alerts: FileReturnAlerts, files: FileReturnFiles, now: @escaping () -> Date,
         save: @escaping ([FileReturn]) throws -> Void) {
        self.items = Self.sorted(items)
        self.alerts = alerts
        self.files = files
        self.now = now
        self.save = save
    }

    private static func local() -> FileReturnStore {
        guard !AOMSupportDirectory.isRunningTests, !PresetManager.isUIPreview else { return FileReturnStore() }
        let url = AOMSupportDirectory.file("FileReturns/reminders.plist")
        let restored: [FileReturn]?
        do {
            restored = try PropertyListDecoder().decode([FileReturn].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            restored = []
        } catch {
            restored = nil
        }
        let intact = restored.map { rows in
            Set(rows.map(\.id)).count == rows.count && rows.allSatisfy { $0.version > 0 && $0.version < Int.max }
        } ?? false
        let store = FileReturnStore(items: intact ? (restored ?? []) : [], alerts: FileReturnNotifications(),
                                    files: FileReturnFiles(), now: Date.init) { rows in
            guard intact else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try PropertyListEncoder().encode(rows).write(to: url, options: .atomic)
        }
        store.canReconcile = intact
        return store
    }

    private var canReconcile = true

    func start() {
        guard !started else { return }
        started = true
        alerts.install { [weak self] id, version, opened in
            guard let self, self.valid(id, version) else { return false }
            if opened {
                if let onOpen = self.onOpen { onOpen(id) }
                else { self.waiting = (id, version) }
            }
            return true
        }
        guard canReconcile else { return }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.reconcile() }
        }
        Task { await reconcile() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func valid(_ id: UUID, _ version: Int) -> Bool {
        items.contains { $0.id == id && $0.version == version && $0.notifies }
    }

    private static func sorted(_ rows: [FileReturn]) -> [FileReturn] {
        rows.sorted { ($0.due, $0.created, $0.id.uuidString) < ($1.due, $1.created, $1.id.uuidString) }
    }

    @discardableResult private func commit(_ rows: [FileReturn]) -> Bool {
        let updated = Self.sorted(rows)
        do { try save(updated) } catch { return false }
        items = updated
        keys = BookmarkPositions()
        paths = BookmarkPositions()
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return true
    }

    // Awaiting permission or adding a request releases the main actor. Serialize writers
    // across those suspension points; finish() can still cancel one immediately.
    private func acquire() async -> Bool {
        guard !Task.isCancelled else { return false }
        if !busy { busy = true; return true }
        let id = UUID()
        let granted = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled { continuation.resume(returning: false) }
                else { queue.append(Waiter(id: id, ready: continuation)) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let index = self.queue.firstIndex(where: { $0.id == id }) else { return }
                self.queue.remove(at: index).ready.resume(returning: false)
            }
        }
        guard granted else { return false }
        // Release if cancellation arrived between a grant and resumption.
        if Task.isCancelled { release(); return false }
        return true
    }

    private func release() {
        if queue.isEmpty { busy = false }
        else { queue.removeFirst().ready.resume(returning: true) }
    }

    func existing(for url: URL) -> FileReturn? {
        guard !items.isEmpty, let key = files.identity(url) else { return nil }
        return kept(key, at: FileReturnFiles.place(url))
    }

    /// The same file, or the one saved again under the same name in the same
    /// place: most apps write a new file and put it where the old one was.
    private func kept(_ key: String, at path: @autoclosure () -> String) -> FileReturn? {
        if let i = keys.first(key, in: items, read: files.key) { return items[i] }
        if let i = paths.first(path(), in: items, read: files.path) { return items[i] }
        return nil
    }

    // Cache only decoded metadata of the immutable saved rows, never the identity
    // of a live URL. A new snapshot invalidates both partial indexes. Preserve
    // the first match, including when a later row has the same saved path.
    private var keys = BookmarkPositions()
    private var paths = BookmarkPositions()

    private struct BookmarkPositions {
        private var positions: [String: Int] = [:]
        private var through = 0
        private var bytes = 0

        mutating func first(_ value: String, in rows: [FileReturn], read: (Data) -> String?) -> Int? {
            if let i = positions[value] { return i }
            for i in through..<rows.count {
                let field = read(rows[i].bookmark)
                if i == through, i < 1024, bytes + (field?.utf8.count ?? 0) <= 256 * 1024 {
                    through += 1
                    if let field, positions[field] == nil {
                        bytes += field.utf8.count
                        positions[field] = i
                    }
                }
                if field == value { return i }
            }
            return nil
        }
    }

    func remind(_ url: URL, at date: Date) async -> Kept {
        guard await acquire() else { return .failed("Cancelled.") }
        defer { release() }
        guard date > now(), date.timeIntervalSinceReferenceDate.isFinite else { return .failed("Choose a later time.") }
        let adapter = files
        let booked = await Task.detached(priority: .userInitiated, operation: { adapter.make(url) }).value
        guard !Task.isCancelled else { return .failed("Cancelled.") }
        guard let bookmark = booked, let key = files.key(bookmark) else { return .failed("Choose a local file.") }
        let previous = kept(key, at: FileReturnFiles.place(url))
        var next = previous ?? FileReturn(name: url.lastPathComponent, due: date, created: now())
        next.name = url.lastPathComponent
        next.bookmark = bookmark
        return await keep(next, previous: previous, at: date)
    }

    func move(_ id: UUID, to date: Date) async -> Kept {
        guard await acquire() else { return .failed("Cancelled.") }
        defer { release() }
        guard let row = items.first(where: { $0.id == id }) else { return .failed("Reminder not found.") }
        return await keep(row, previous: row, at: date)
    }

    private func keep(_ item: FileReturn, previous: FileReturn?, at date: Date) async -> Kept {
        guard !Task.isCancelled else { return .failed("Cancelled.") }
        guard date > now(), date.timeIntervalSinceReferenceDate.isFinite, item.version < Int.max else {
            return .failed("Choose a later time.")
        }
        var next = item
        next.version += previous == nil ? 0 : 1
        next.due = date
        next.timeZone = TimeZone.current.identifier
        next.notifies = await alerts.permitted(ask: true)
        guard date > now(), !Task.isCancelled,
              items.first(where: { $0.id == next.id }) == previous else { return .failed("Reminder changed.") }
        let others = items.filter { $0.id != next.id }
        guard commit(others + [next]) else { return .failed("Couldn't save the reminder.") }
        guard next.notifies else {
            alerts.remove(next.id)
            return .todayOnly(date)
        }
        do {
            try await alerts.put(next)
        } catch {
            guard valid(next.id, next.version) else { return .failed("Reminder removed.") }
            // A failed replacement may have left the old request in place.
            let pending = await alerts.pending()
            guard valid(next.id, next.version) else { return .failed("Reminder removed.") }
            if pending[next.id] == next.version { return .notifies(date) }
            let rest = items.filter { $0.id != next.id }
            if let previous, previous.notifies, pending[next.id] == previous.version, commit(rest + [previous]) {
                return .failed("Couldn't change the time. The old reminder remains.")
            }
            next.notifies = false
            alerts.remove(next.id)
            guard commit(rest + [next]) else { return .failed("Couldn't update the reminder.") }
            return .todayOnly(date)
        }
        guard valid(next.id, next.version) else {
            alerts.remove(next.id)
            return .failed("Reminder removed.")
        }
        return .notifies(date)
    }

    func finish(_ id: UUID) {
        guard items.contains(where: { $0.id == id }), commit(items.filter { $0.id != id }) else { return }
        if waiting?.0 == id { waiting = nil }
        alerts.remove(id)
    }

    func find(_ id: UUID) async -> Place {
        guard await acquire() else { return .missing("Cancelled.") }
        defer { release() }
        let missing = Place.missing("Can't find this file. Reconnect it or choose it again.")
        guard var item = items.first(where: { $0.id == id }) else { return missing }
        let adapter = files, data = item.bookmark
        let resolved = await Task.detached(priority: .userInitiated, operation: { adapter.resolve(data) }).value
        guard !Task.isCancelled else { return .missing("Cancelled.") }
        guard let result = resolved, items.contains(item), let key = files.key(data),
              result.isSavedAgain || key == files.key(result.bookmark) else { return missing }
        if result.bookmark != data || item.name != result.url.lastPathComponent {
            item.bookmark = result.bookmark
            item.name = result.url.lastPathComponent
            commit(items.filter { $0.id != id } + [item])
        }
        return .here(result.url)
    }

    func relink(_ id: UUID, to url: URL) async -> Bool {
        guard await acquire() else { return false }
        defer { release() }
        let adapter = files
        guard var item = items.first(where: { $0.id == id }),
              let data = await Task.detached(priority: .userInitiated, operation: { adapter.make(url) }).value,
              !Task.isCancelled, let key = files.key(data), items.contains(item),
              !items.contains(where: { $0.id != id && files.key($0.bookmark) == key }) else { return false }
        item.name = url.lastPathComponent
        item.bookmark = data
        return commit(items.filter { $0.id != id } + [item])
    }

    func reconcile() async {
        guard await acquire() else { return }
        defer { release() }
        let pending = await alerts.pending()
        guard !Task.isCancelled else { return }
        for id in pending.keys where !items.contains(where: { $0.id == id && $0.notifies && $0.due > now() }) {
            alerts.remove(id)
        }
        guard items.contains(where: { $0.notifies && $0.due > now() }) else { return }
        let allowed = await alerts.permitted(ask: false)
        for var row in items where row.notifies && row.due > now() && valid(row.id, row.version) {
            guard !Task.isCancelled else { return }
            if allowed && pending[row.id] == row.version { continue }
            if allowed {
                do {
                    try await alerts.put(row)
                    if !valid(row.id, row.version) { alerts.remove(row.id) }
                    continue
                } catch {
                    // A cancelled repair is not evidence notifications are off.
                    if Task.isCancelled || error is CancellationError { return }
                }
            }
            guard !Task.isCancelled else { return }
            guard valid(row.id, row.version) else { continue }
            row.notifies = false
            if commit(items.filter { $0.id != row.id } + [row]) { alerts.remove(row.id) }
        }
    }
}

/// Keep identity with the bookmark. A file that turns up somewhere else has to
/// be the same one; under the same name in the same place it was saved again.
struct FileReturnFiles: Sendable {
    struct Target: Sendable {
        let url: URL
        let bookmark: Data
        /// Another file by its number, under the same name in the same place.
        var isSavedAgain = false
    }
    private struct Record: Codable {
        let identity: String
        let data: Data
        var path: String?
    }
    var identity: @Sendable (URL) -> String? = { FileReturnFiles.identify($0) }
    var key: @Sendable (Data) -> String? = { (try? PropertyListDecoder().decode(Record.self, from: $0))?.identity }
    var path: @Sendable (Data) -> String? = { (try? PropertyListDecoder().decode(Record.self, from: $0))?.path }
    var make: @Sendable (URL) -> Data? = { FileReturnFiles.bookmark($0) }
    var resolve: @Sendable (Data) -> Target? = { data in
        guard let record = try? PropertyListDecoder().decode(Record.self, from: data) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: record.data, options: [.withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              let identity = FileReturnFiles.identify(url) else { return nil }
        guard identity == record.identity else {
            guard FileReturnFiles.place(url) == record.path, let again = FileReturnFiles.bookmark(url) else { return nil }
            return Target(url: url, bookmark: again, isSavedAgain: true)
        }
        return Target(url: url, bookmark: stale ? (FileReturnFiles.bookmark(url) ?? data) : data)
    }

    /// One way to write it: a bookmark answers /private/var for /var.
    static func place(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    private static func identify(_ url: URL) -> String? {
        guard url.isFileURL, (url.host ?? "").isEmpty else { return nil }
        let clean = URL(fileURLWithPath: url.path)
        guard let values = try? clean.resourceValues(forKeys: [.volumeIsLocalKey, .volumeUUIDStringKey, .isAliasFileKey]),
              values.volumeIsLocal == true, values.isAliasFile != true, let volume = values.volumeUUIDString else { return nil }
        var info = stat()
        guard lstat(clean.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return "\(volume):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
    }

    private static func bookmark(_ url: URL) -> Data? {
        guard let key = identify(url),
              let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
              identify(url) == key else { return nil }
        return try? PropertyListEncoder().encode(Record(identity: key, data: data, path: place(url)))
    }
}
