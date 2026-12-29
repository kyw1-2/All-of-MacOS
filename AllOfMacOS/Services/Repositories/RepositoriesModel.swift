import AOMCore
import AppKit

/// 9.4 (Repositories): the repositories in the folders the person chose and
/// those their coding agents worked in, and what each waits for. git runs
/// while the window is on screen, when it opens and after a change; nothing
/// runs otherwise.
@MainActor
final class RepositoriesModel: ObservableObject {
    static let shared = RepositoriesModel()
    static let foldersKey = "AOMRepositories.folders"
    static let agentsKey = "AOMRepositories.agents"
    static let hiddenKey = "AOMRepositories.hidden"
    /// Enough for a month of worktrees; the oldest goes first.
    nonisolated static let agentLimit = 60

    struct Row: Identifiable, Equatable {
        var path: String
        var status: RepositoryStatus?
        /// Why it couldn't be read.
        var problem: String?
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
        var isWaiting: Bool { status.map { !$0.waiting.isEmpty } ?? false }
    }

    @Published private(set) var rows: [Row]
    @Published private(set) var folders: [String]
    @Published private(set) var hasRead = false
    @Published private(set) var isReading = false
    @Published private(set) var problem: String?

    private let defaults: UserDefaults
    private let watcher: RepositoryWatcher
    private var isViewing = false
    private var work: Task<Void, Never>?
    private var changed: Set<String> = []

    init(defaults: UserDefaults = .standard, rows: [Row] = [], watcher: RepositoryWatcher = RepositoryWatcher()) {
        self.watcher = watcher
        self.defaults = defaults
        self.rows = rows
        hasRead = !rows.isEmpty
        folders = defaults.stringArray(forKey: Self.foldersKey) ?? []
        watcher.onChange = { [weak self] paths in self?.readAgain(paths) }
    }

    var waiting: [Row] { rows.filter(\.isWaiting) }
    /// 9.6.2: nothing waits here, and there is something to pull; it stood
    /// under "Up to Date".
    var behind: [Row] { rows.filter { !$0.isWaiting && ($0.status?.behind ?? 0) > 0 } }
    /// Read, and nothing waits. 9.5.9: one git couldn't read counted as up to date.
    var others: [Row] { rows.filter { !$0.isWaiting && $0.status.map { $0.behind == 0 } ?? false } }
    var unread: [Row] { rows.filter { $0.status == nil } }

    /// Pure: what the window says under its name.
    nonisolated static func summary(waiting: Int, unread: Int, behind: Int = 0, all: Int) -> String {
        let first = waiting > 0 ? "\(waiting) of \(all) wait for you" : unread == 0 && behind == 0 ? "All \(all) up to date" : "None waits for you"
        return unread == 0 ? first : first + " · \(unread) couldn’t be checked"
    }
    var agentFolders: [String] { defaults.stringArray(forKey: Self.agentsKey) ?? [] }
    var hidden: [String] { defaults.stringArray(forKey: Self.hiddenKey) ?? [] }

    // MARK: Where to look

    func add(_ urls: [URL]) {
        let new = urls.map { $0.standardizedFileURL.path }
        let hidden = self.hidden.filter { path in !new.contains { path == $0 || path.hasPrefix($0 + "/") } }
        defaults.set(hidden, forKey: Self.hiddenKey)
        setFolders(folders + new.filter { !folders.contains($0) })
    }

    func removeFolder(_ path: String) { setFolders(folders.filter { $0 != path }) }

    private func setFolders(_ list: [String]) {
        folders = list
        defaults.set(list, forKey: Self.foldersKey)
        read()
    }

    /// Out of the list; the repository itself is left as it is.
    func hide(_ row: Row) {
        defaults.set(hidden + [row.path], forKey: Self.hiddenKey)
        rows.removeAll { $0.path == row.path }
        if isViewing { watcher.watch(rows.map(\.path)) }
    }

    func show(_ path: String) {
        defaults.set(hidden.filter { $0 != path }, forKey: Self.hiddenKey)
        read()
    }

    /// An agent said something from this folder (`AgentAlerts`): its
    /// repository is remembered, newest first.
    func noteAgent(folder: String?) {
        guard let folder else { return }
        Task { [weak self] in
            guard let root = await Task.detached(priority: .utility, operation: { RepositoryFinder.root(of: folder) }).value, let self else { return }
            let list = Self.noted(root, in: self.agentFolders)
            if list != self.agentFolders { self.defaults.set(list, forKey: Self.agentsKey) }
        }
    }

    /// Pure.
    nonisolated static func noted(_ root: String, in list: [String]) -> [String] {
        guard list.first != root else { return list }
        return Array(([root] + list.filter { $0 != root }).prefix(agentLimit))
    }

    // MARK: Reading

    func startViewing() {
        guard !isViewing else { return }
        isViewing = true
        read()
    }

    /// Ends the watching and any git that runs.
    func stopViewing() {
        isViewing = false
        work?.cancel()
        work = nil
        isReading = false
        watcher.stop()
    }

    func read() {
        guard isViewing, !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        guard let git = RepositoryFinder.git() else {
            problem = "Repositories needs git. Installing Xcode’s command line tools brings it (xcode-select --install)."
            hasRead = true
            return
        }
        problem = nil
        work?.cancel()
        isReading = true
        changed = []
        let folders = folders, agents = agentFolders, hidden = Set(hidden)
        work = Task { [weak self] in
            let paths = await Task.detached(priority: .userInitiated) {
                Self.paths(folders: folders, agents: agents + AgentProjects.folders(), hidden: hidden)
            }.value
            let found = await Self.statuses(paths, git: git)
            guard let self, !Task.isCancelled else { return }
            self.finishRead(found)
        }
    }

    /// A row can be left out while git is still reading it. Use the
    /// current selection for both the list and the event subscription.
    func finishRead(_ found: [Row]) {
        guard isViewing else { return }
        let excluded = Set(hidden)
        let visible = found.filter { !excluded.contains($0.path) }
        take(visible)
        watcher.watch(visible.map(\.path))
        isReading = false
    }

    /// One that couldn't be read, once more; git only looks.
    func retry(_ row: Row) { readAgain([row.path]) }

    /// Only those something changed in.
    private func readAgain(_ paths: Set<String>) {
        guard isViewing, let git = RepositoryFinder.git() else { return }
        changed.formUnion(paths)
        guard !isReading else { return }
        isReading = true
        work = Task { [weak self] in
            while let next = self?.changed, !next.isEmpty, !Task.isCancelled {
                self?.changed = []
                let found = await Self.statuses(next.sorted(), git: git)
                guard !Task.isCancelled, let self else { return }
                self.take(self.rows.map { row in found.first { $0.path == row.path } ?? row })
            }
            if !Task.isCancelled { self?.isReading = false }
        }
    }

    func take(_ found: [Row]) {
        let sorted = Self.sorted(found)
        if sorted != rows { rows = sorted }
        if !hasRead { hasRead = true }
    }

    /// Pure: those that wait by how much they ask for, then by name.
    nonisolated static func sorted(_ rows: [Row]) -> [Row] {
        rows.sorted { a, b in
            let left = weight(a), right = weight(b)
            if left != right { return left > right }
            let byName = a.name.localizedStandardCompare(b.name)
            return byName == .orderedSame ? a.path < b.path : byName == .orderedAscending
        }
    }

    nonisolated private static func weight(_ row: Row) -> Int {
        switch row.status?.waiting.first {
        case .conflicts: 4
        case .changes: 3
        case .unpushed: 2
        case .noUpstream: 1
        case nil: 0
        }
    }

    nonisolated static func paths(folders: [String], agents: [String], hidden: Set<String>) -> [String] {
        var seen = Set<String>()
        let agents = agents.compactMap { RepositoryFinder.root(of: $0) }
        return (folders.flatMap { RepositoryFinder.repositories(in: $0) } + agents).filter { !hidden.contains($0) && seen.insert($0).inserted }
    }

    /// Eight at a time: thirty take well under a second.
    nonisolated static func statuses(_ paths: [String], git: String, atOnce: Int = 8) async -> [Row] {
        await withTaskGroup(of: (Int, Row).self) { group in
            var rows = [Row?](repeating: nil, count: paths.count)
            var next = 0
            func add() {
                let index = next
                next += 1
                group.addTask { (index, await status(paths[index], git: git)) }
            }
            while next < min(atOnce, paths.count) { add() }
            for await (index, row) in group {
                rows[index] = row
                if next < paths.count, !Task.isCancelled { add() }
            }
            return rows.compactMap { $0 }
        }
    }

    nonisolated static func status(_ path: String, git: String) async -> Row {
        var environment = ProcessInfo.processInfo.environment
        // It must never wait for a password or a pager.
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["LC_ALL"] = "C"
        let result = await AOMProcessRunner.run(git, ["-C", path] + RepositoryStatus.arguments, timeout: 10, environment: environment)
        guard result.succeeded else {
            let why = result.launchError ?? (result.timedOut ? "git took longer than 10 seconds" : firstLine(result.stderrText))
            return Row(path: path, problem: why)
        }
        var status = RepositoryStatus(porcelain: result.stdoutText)
        status.hasRemote = RepositoryFinder.hasRemote(path)
        return Row(path: path, status: status)
    }

    nonisolated private static func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first.map(String.init) ?? "git couldn’t read it"
    }
}
