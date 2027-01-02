import AOMCore
import AppKit

/// 9.5: which apps have a newer version. Asked when the window opens and by
/// its button, never by itself: each app's own update address, and Apple for
/// what is from the App Store. Nothing is installed here.
@MainActor
final class AppUpdatesModel: ObservableObject {
    static let shared = AppUpdatesModel()

    struct Row: Identifiable, Equatable {
        let app: AppUpdates.App
        /// Nil: its place didn't answer, or has nothing for this Mac.
        var latest: AppUpdates.Latest?
        var id: String { app.id }
        var isUpdate: Bool { latest.map { AppUpdates.isUpdate($0, for: app) } ?? false }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var isChecking = false
    @Published private(set) var checkedAt: Date?
    private var work: Task<Void, Never>?

    init(rows: [Row] = [], checkedAt: Date? = nil) { (self.rows, self.checkedAt) = (rows, checkedAt) }

    var updates: [Row] { rows.filter(\.isUpdate) }
    var current: [Row] { rows.filter { $0.latest != nil && !$0.isUpdate } }
    /// The rest: those that tell nobody where their updates are.
    var unknown: [Row] { rows.filter { $0.latest == nil } }

    func opened() {
        if checkedAt.map({ Date().timeIntervalSince($0) > 3600 }) ?? true { check() }
    }

    func check() {
        guard !isChecking, !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        isChecking = true
        let region = Locale.current.region?.identifier ?? "US"
        work = Task { [weak self] in
            let apps = await Task.detached(priority: .userInitiated) { AppUpdates.installed() }.value
            guard !Task.isCancelled else { return }
            let latest = await Self.ask(apps, region: region)
            guard let self, !Task.isCancelled else { return }
            self.rows = apps.map { Row(app: $0, latest: latest[$0.id]) }
            self.checkedAt = Date()
            self.isChecking = false
        }
    }

    func stop() {
        work?.cancel()
        work = nil
        isChecking = false
    }

    private nonisolated static func ask(_ apps: [AppUpdates.App], region: String) async -> [String: AppUpdates.Latest] {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 12
        settings.timeoutIntervalForResource = 60
        settings.httpAdditionalHeaders = ["User-Agent": "AllOfMacOS"]
        settings.httpMaximumConnectionsPerHost = 4
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        @Sendable func get(_ url: URL) async -> Data? {
            // 9.6.2: to a file, whose size is known before it is read. An
            // answer without an end was in memory by the time it was measured.
            guard !Task.isCancelled, let (file, response) = try? await session.download(from: url) else { return nil }
            defer { try? FileManager.default.removeItem(at: file) }
            guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 20_000_000 else { return nil }
            return try? Data(contentsOf: file)
        }
        return await Self.collect(Self.queries(apps), limit: 6) { query in
            switch query {
            case .sparkle(let feed, let apps):
                guard let data = await get(feed), let latest = AppUpdates.sparkle(data) else { return [:] }
                return Dictionary(apps.map { ($0.id, latest) }, uniquingKeysWith: { first, _ in first })
            case .electron(let file, let apps):
                guard let data = await get(file), let latest = AppUpdates.electron(data) else { return [:] }
                return Dictionary(apps.map { ($0.id, latest) }, uniquingKeysWith: { first, _ in first })
            case .store(let apps):
                guard let url = AppUpdates.storeQuestion(apps.map(\.bundleID), region: region), let data = await get(url) else { return [:] }
                let found = AppUpdates.store(data)
                return Dictionary(apps.compactMap { app in found[app.bundleID].map { (app.id, $0) } }, uniquingKeysWith: { first, _ in first })
            }
        }
    }

    enum Query: Equatable, Sendable {
        case sparkle(URL, [AppUpdates.App])
        case electron(URL, [AppUpdates.App])
        case store([AppUpdates.App])
    }

    /// Multiple installed copies sharing a feed need one request, not one
    /// per copy. A URL served in a different format remains a different query.
    nonisolated static func queries(_ apps: [AppUpdates.App]) -> [Query] {
        var sparkle: [URL: [AppUpdates.App]] = [:]
        var electron: [URL: [AppUpdates.App]] = [:]
        var store: [AppUpdates.App] = []
        for app in apps {
            switch app.source {
            case .sparkle(let url): sparkle[url, default: []].append(app)
            case .electron(let url): electron[url, default: []].append(app)
            case .store: store.append(app)
            case nil: break
            }
        }
        var queries = sparkle.keys.sorted { $0.absoluteString < $1.absoluteString }.compactMap { url in
            sparkle[url].map { Query.sparkle(url, $0) }
        }
        queries += electron.keys.sorted { $0.absoluteString < $1.absoluteString }.compactMap { url in
            electron[url].map { Query.electron(url, $0) }
        }
        for start in stride(from: 0, to: store.count, by: 40) {
            queries.append(.store(Array(store[start..<min(start + 40, store.count)])))
        }
        return queries
    }

    /// Per-host URLSession limits do not bound unrelated hosts or parsers.
    /// Only replenish completed work; cancellation never creates new work.
    nonisolated static func collect(_ queries: [Query], limit: Int,
                                     ask: @escaping @Sendable (Query) async -> [String: AppUpdates.Latest]) async -> [String: AppUpdates.Latest] {
        guard limit > 0, !Task.isCancelled else { return [:] }
        return await withTaskGroup(of: [String: AppUpdates.Latest].self) { group in
            var remaining = queries.makeIterator()
            for _ in 0..<min(limit, queries.count) {
                guard let query = remaining.next(), group.addTaskUnlessCancelled(operation: {
                    guard !Task.isCancelled else { return [:] }
                    return await ask(query)
                }) else { break }
            }
            var all: [String: AppUpdates.Latest] = [:]
            while let latest = await group.next() {
                if Task.isCancelled { group.cancelAll(); break }
                all.merge(latest) { first, _ in first }
                if let query = remaining.next() {
                    _ = group.addTaskUnlessCancelled {
                        guard !Task.isCancelled else { return [:] }
                        return await ask(query)
                    }
                }
            }
            return Task.isCancelled ? [:] : all
        }
    }

    /// The App Store's page, or the app: it updates itself once it runs.
    func update(_ row: Row) {
        if let page = row.latest?.page { NSWorkspace.shared.open(page) } else { NSWorkspace.shared.openApplication(at: row.app.url, configuration: .init()) }
    }
}
