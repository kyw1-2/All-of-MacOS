import AOMCore
import AppKit

/// 9.4 (new feature 1): keeps what Claude Code and Codex say of their limits.
/// It wakes when one of them writes, and once when a limit begins anew.
@MainActor
final class AgentLimitsMonitor: ObservableObject, AOMExtraService {
    static let shared = AgentLimitsMonitor()
    static let didChange = Notification.Name("AOMAgentLimitsDidChange")
    static let alertsKey = "AOMAgentLimits.alerts"
    static let toldKey = "AOMAgentLimits.told"

    @Published private(set) var limits: [AgentLimit] = []
    @Published private(set) var paces: [String: [AgentLimits.Sample]] = [:]
    /// Reached limits whose line on the island was put away, until they begin anew.
    private var dismissed: [String: Date] = [:]
    private var watcher: RepositoryWatcher?
    private var renewal: Timer?
    private var isOn = false

    private var alerts: Bool { UserDefaults.standard.object(forKey: Self.alertsKey) as? Bool ?? true }

    /// Read off the main thread, one after the other.
    private final class Reader: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.kyw.allofmacos.agent-limits", qos: .utility)
        private var tail = AgentRecordTail()
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()

        var folders: [String] {
            [AgentLimitsCommand.file.deletingLastPathComponent().path, home.path + "/.codex/sessions", home.path + "/.claude/projects"]
        }

        /// On `queue`.
        func read(_ path: String) -> [AgentLimit] {
            if path.hasSuffix("/" + AgentLimitsCommand.file.lastPathComponent) { return AgentLimitsCommand.stored(in: AgentLimitsCommand.file) ?? [] }
            guard path.hasSuffix(".jsonl") else { return [] }
            if path.contains("/.codex/sessions/") {
                return tail.lines(of: path, with: "\"rate_limits\"").last.map(AgentLimits.codexRecord) ?? []
            }
            return tail.lines(of: path, with: "\"quotaLimits\"").suffix(3).compactMap(AgentLimits.claudeRecord)
        }

        /// On `queue`: what there is as AOM starts. A record of Claude Code's older
        /// than its limits says nothing any more.
        func first() -> [AgentLimit] {
            var found = read(AgentLimitsCommand.file.path)
            for file in AOMAILocalTools.files(of: .codex_sessions, home: home).prefix(3) {
                let limits = read(file.path)
                found += limits
                if !limits.isEmpty { break }
            }
            for file in AOMAILocalTools.files(of: .claude_sessions, home: home).prefix(12) {
                let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                guard Date().timeIntervalSince(changed) < 24 * 3600 else { break }
                found += read(file.path)
            }
            return found
        }
    }
    private let reader = Reader()

    func start() {
        guard !isOn, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        isOn = true
        let reader = reader
        try? FileManager.default.createDirectory(at: AgentLimitsCommand.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let watcher = RepositoryWatcher(latency: 5) { paths in
            reader.queue.async {
                let found = Set(paths).flatMap(reader.read)
                guard !found.isEmpty else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { AgentLimitsMonitor.shared.found(found) } }
            }
        }
        self.watcher = watcher
        watcher.watch(reader.folders.filter { FileManager.default.fileExists(atPath: $0) })
        reader.queue.async {
            let found = reader.first()
            DispatchQueue.main.async { MainActor.assumeIsolated { AgentLimitsMonitor.shared.found(found) } }
        }
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        watcher?.stop()
        watcher = nil
        renewal?.invalidate()
        renewal = nil
        (limits, paces, dismissed) = ([], [:], [:])
        changed()
    }

    private func found(_ new: [AgentLimit]) {
        guard isOn else { return }
        let next = AgentLimits.merged(limits, new), now = Date()
        for limit in new.sorted(by: { $0.seen < $1.seen }) { sample(limit, now: now) }
        guard next != limits else { return }
        limits = next
        var told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) ?? [:]
        let before = told
        for limit in next {
            guard let step = AgentLimits.step(for: limit, told: &told, now: now) else { continue }
            if alerts { say(step, of: limit) }
        }
        if told != before { UserDefaults.standard.setEncoded(told, forKey: Self.toldKey) }
        waitForRenewal()
        changed()
    }

    private func sample(_ limit: AgentLimit, now: Date) {
        var samples = (paces[limit.id] ?? []).filter { now.timeIntervalSince($0.at) <= 1800 }
        if let last = samples.last, limit.used < last.used { samples = [] }
        if samples.last.map({ limit.seen > $0.at }) ?? true { samples.append(.init(at: limit.seen, used: limit.used)) }
        paces[limit.id] = samples
    }

    private func say(_ step: Int, of limit: AgentLimit) {
        let back = limit.resets.map { "back at \(Self.clock($0))" }
        let detail = [limit.name, back].compactMap { $0 }.joined(separator: ", ")
        AOMExtraNotice.say(step >= 100 ? "\(limit.agent.name) is at its limit" : "\(limit.agent.name) used \(limit.percent)%",
                           step >= 100 ? detail : limit.name, symbol: AOMExtra.agentLimits.symbol, key: "agentLimit", for: step >= 100 ? 5 : 3)
    }

    /// "4:10 PM", or with its day when that isn't today.
    static func clock(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    /// By the clock on the wall, so a Mac that slept through it tells on waking.
    private func waitForRenewal() {
        renewal?.invalidate()
        let now = Date()
        guard let next = limits.compactMap(\.resets).filter({ $0 > now }).min() else { renewal = nil; return }
        let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { AgentLimitsMonitor.shared.renewed() }
        }
        RunLoop.main.add(timer, forMode: .common)
        renewal = timer
    }

    private func renewed() {
        let now = Date()
        var told = UserDefaults.standard.decoded([String: AgentLimits.Told].self, forKey: Self.toldKey) ?? [:]
        // Only one that had nearly run out is news.
        let ready = limits.filter { $0.isOver(at: now) && (told[$0.id]?.step ?? 0) >= 90 }
        for limit in limits where limit.isOver(at: now) { told[limit.id] = nil; paces[limit.id] = nil; dismissed[limit.id] = nil }
        UserDefaults.standard.setEncoded(told, forKey: Self.toldKey)
        // The weekly limit may be the one that holds it back.
        if alerts, let limit = ready.first(where: { ready in !limits.contains { $0.agent == ready.agent && $0.isReached && !$0.isOver(at: now) } }) {
            AOMExtraNotice.say("\(limit.agent.name) is ready again", "A new \(limit.name) began", symbol: AOMExtra.agentLimits.symbol, key: "agentLimit", for: 5)
        }
        waitForRenewal()
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        AOMMenuBarStatus.changed()
    }

    // MARK: Shown elsewhere

    /// Beside AOM's icon.
    func text(now: Date) -> String? { AgentLimits.tightest(limits, at: now)?.line(at: now) }

    /// The agents that stand still, for the island.
    func stopped(now: Date) -> [AgentLimit] {
        limits.filter { $0.isReached && !$0.isOver(at: now) && dismissed[$0.id] == nil }
    }

    func dismiss(_ id: String) {
        dismissed[id] = Date()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// "62%, resets 4:10 PM", "New since 4:10 PM".
    static func words(_ limit: AgentLimit, now: Date) -> String {
        if limit.isOver(at: now) { return limit.resets.map { "New since \(clock($0, now: now))" } ?? "New" }
        let state = limit.isReached ? "Limit reached" : "\(limit.percent)% used"
        return [state, limit.resets.map { "resets \(clock($0, now: now))" }].compactMap { $0 }.joined(separator: ", ")
    }

    static func title(_ limit: AgentLimit) -> String { limit.name.prefix(1).uppercased() + limit.name.dropFirst() }

    /// "as of 12 min. ago", once a value is old.
    static func age(_ limit: AgentLimit, now: Date) -> String? {
        limit.isOld(at: now) && !limit.isOver(at: now) ? "as of \(AOMRelativeTime.string(limit.seen, now: now))" : nil
    }

    func menuItem() -> NSMenuItem? {
        guard isOn, !limits.isEmpty else { return nil }
        let now = Date()
        let item = NSMenuItem(title: "Agent Limits", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: AOMExtra.agentLimits.symbol, accessibilityDescription: nil)
        let menu = NSMenu(title: "Agent Limits")
        for agent in CodingAgent.allCases {
            let own = limits.filter { $0.agent == agent }
            guard !own.isEmpty else { continue }
            menu.addItem(.sectionHeader(title: agent.name))
            for limit in own {
                let title = Self.title(limit), words = Self.words(limit, now: now) + (Self.age(limit, now: now).map { ", " + $0 } ?? "")
                let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                if #available(macOS 14.4, *) { row.subtitle = words } else { row.title = "\(title): \(words)" }
                menu.addItem(row)
            }
        }
        menu.addItem(.separator())
        menu.addItem(SystemToolMenuItem(title: "Agent Limits Settings") {
            MainActor.assumeIsolated { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
        })
        item.submenu = menu
        return item
    }
}
