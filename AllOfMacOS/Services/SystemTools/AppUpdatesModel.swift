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
            guard let (file, response) = try? await session.download(from: url) else { return nil }
            defer { try? FileManager.default.removeItem(at: file) }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 20_000_000 else { return nil }
            return try? Data(contentsOf: file)
        }
        return await withTaskGroup(of: [String: AppUpdates.Latest].self) { group in
            for app in apps {
                switch app.source {
                case .sparkle(let feed): group.addTask { await get(feed).flatMap { AppUpdates.sparkle($0) }.map { [app.id: $0] } ?? [:] }
                case .electron(let file): group.addTask { await get(file).flatMap(AppUpdates.electron).map { [app.id: $0] } ?? [:] }
                case .store, nil: break
                }
            }
            let bought = apps.filter { $0.source == .store }
            for start in stride(from: 0, to: bought.count, by: 40) {
                let some = Array(bought[start..<min(start + 40, bought.count)])
                group.addTask {
                    guard let url = AppUpdates.storeQuestion(some.map(\.bundleID), region: region), let data = await get(url) else { return [:] }
                    let found = AppUpdates.store(data)
                    return Dictionary(some.compactMap { app in found[app.bundleID].map { (app.id, $0) } }, uniquingKeysWith: { first, _ in first })
                }
            }
            return await group.reduce(into: [:]) { $0.merge($1) { first, _ in first } }
        }
    }

    /// The App Store's page, or the app: it updates itself once it runs.
    func update(_ row: Row) {
        if let page = row.latest?.page { NSWorkspace.shared.open(page) } else { NSWorkspace.shared.openApplication(at: row.app.url, configuration: .init()) }
    }
}
