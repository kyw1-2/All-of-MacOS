import AOMCore
import Foundation
import Network

/// 9.4 (new feature 7): "Server watch". How the SFTP servers in Files are:
/// every 10 seconds while their rows are on the screen, every 15 minutes for
/// the alerts, and otherwise never.
@MainActor
final class ServerWatch: ObservableObject, AOMExtraService {
    static let shared = ServerWatch()

    static let alertsKey = "AOMServerWatch.alerts"
    static let servicesKey = "AOMServerWatch.services"
    static let toldKey = "AOMServerWatch.told"

    struct State: Equatable {
        var health: ServerHealth?
        /// Why there is nothing newer.
        var problem: String?
        var at: Date?
    }

    @Published private(set) var states: [RemoteConnection.ID: State] = [:]
    /// The services of each server, by its id.
    @Published private(set) var services: [String: [String]] = [:]

    private let defaults: UserDefaults
    private let connections: @MainActor () -> [RemoteConnection]
    private let ask: (RemoteConnection, [String]) async throws -> ServerHealth
    private let say: @MainActor (ServerNews.Item) -> Void
    private let isOnline: () -> Bool
    private var isRunning = false
    private var views = 0
    /// While rows are on the screen.
    private var looking: Task<Void, Never>?
    private var alerts: Timer?
    private var round: Task<Void, Never>?
    private var news = ServerNews()
    private var path: NWPathMonitor?

    /// The tests ask servers of their own.
    init(defaults: UserDefaults = .standard,
         connections: @escaping @MainActor () -> [RemoteConnection] = { RemoteFilesModel.shared.connections },
         ask: @escaping (RemoteConnection, [String]) async throws -> ServerHealth = { try await ServerWatch.ask($0, $1) },
         isOnline: (() -> Bool)? = nil, say: @escaping @MainActor (ServerNews.Item) -> Void = { ServerWatch.say($0) }) {
        self.defaults = defaults
        self.connections = connections
        self.ask = ask
        self.say = say
        let online = Online()
        self.isOnline = isOnline ?? { online.isOn }
        self.online = isOnline == nil ? online : nil
        services = defaults.dictionary(forKey: Self.servicesKey) as? [String: [String]] ?? [:]
        news = ServerNews(told: Set(defaults.stringArray(forKey: Self.toldKey) ?? []))
    }

    private final class Online: @unchecked Sendable {
        private let lock = NSLock()
        private var value = true
        var isOn: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }
    private let online: Online?

    nonisolated static func ask(_ server: RemoteConnection, _ services: [String]) async throws -> ServerHealth {
        try await SFTPClient(destination: server.address, port: server.port).health(services: services)
    }

    var servers: [RemoteConnection] { connections().filter { $0.kind == .sftp } }

    // MARK: On and off

    func start() {
        guard !isRunning else { return }
        isRunning = true
        settingsChanged()
        look()
    }

    func stop() {
        isRunning = false
        looking?.cancel()
        looking = nil
        round?.cancel()
        round = nil
        setAlerts(false)
        states = [:]
    }

    func settingsChanged() { setAlerts(isRunning && defaults.bool(forKey: Self.alertsKey)) }

    private func setAlerts(_ on: Bool) {
        guard on != (alerts != nil) else { return }
        guard on else {
            alerts?.invalidate()
            alerts = nil
            path?.cancel()
            path = nil
            return
        }
        if let online {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { online.isOn = $0.status == .satisfied }
            monitor.start(queue: .global(qos: .utility))
            path = monitor
        }
        let timer = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.askAll() }
        }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        alerts = timer
        askAll()
    }

    /// A page with the rows is on the screen, or went away.
    func shown(_ isShown: Bool) {
        views = max(0, views + (isShown ? 1 : -1))
        look()
    }

    private func look() {
        guard isRunning, views > 0 else {
            looking?.cancel()
            looking = nil
            return
        }
        guard looking == nil else { return }
        looking = Task { [weak self] in
            while !Task.isCancelled {
                await self?.readAll()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    private func askAll() {
        guard round == nil, looking == nil else { return }
        round = Task { [weak self] in
            await self?.readAll()
            self?.round = nil
        }
    }

    // MARK: Reading

    func readAll() async {
        let servers = servers
        for id in states.keys where !servers.contains(where: { $0.id == id }) { states[id] = nil }
        await withTaskGroup(of: Void.self) { group in
            for server in servers { group.addTask { await self.read(server) } }
        }
    }

    private func read(_ server: RemoteConnection) async {
        let names = services[server.id.uuidString] ?? []
        do {
            let health = try await ask(server, names)
            // Other services were chosen meanwhile: theirs is on its way.
            guard !Task.isCancelled, isRunning, names == services[server.id.uuidString] ?? [] else { return }
            states[server.id] = State(health: health, at: Date())
            tell(news.read(health, id: server.id, name: server.name))
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, isRunning else { return }
            var state = states[server.id] ?? State()
            state.problem = error.localizedDescription
            states[server.id] = state
            // One that isn't Linux answered.
            guard !(error is ServerHealth.Failure) else { return }
            tell(news.missed(id: server.id, name: server.name, isOnline: isOnline()))
        }
    }

    private func tell(_ items: [ServerNews.Item]) {
        guard defaults.bool(forKey: Self.alertsKey) else { return }
        defaults.set(news.told.sorted(), forKey: Self.toldKey)
        items.forEach(say)
    }

    static func say(_ item: ServerNews.Item) {
        let (title, detail) = words(item)
        AOMExtraNotice.say(title, detail, symbol: AOMExtra.serverWatch.symbol, key: "server.\(title)", for: 5)
    }

    nonisolated static func words(_ item: ServerNews.Item) -> (title: String, detail: String) {
        switch item {
        case .stopped(let service, let server): ("\(service) stopped", server)
        case .full(let place, let percent, let server): ("Disk \(percent)% full", place == "/" ? server : "\(place) on \(server)")
        case .away(let server): ("\(server) can't be reached", "Tried twice")
        }
    }

    // MARK: Which services

    func setServices(_ names: [String], of server: RemoteConnection) {
        services[server.id.uuidString] = names.isEmpty ? nil : names
        defaults.set(services, forKey: Self.servicesKey)
        guard isRunning else { return }
        Task { await read(server) }
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// For the pictures: servers that aren't there.
    func showSample(_ samples: [(RemoteConnection, State)]) {
        states = Dictionary(uniqueKeysWithValues: samples.map { ($0.0.id, $0.1) })
    }
#endif
}

// MARK: - In words

extension ServerHealth {
    /// "2 services stopped: nginx, cron", nil while all run.
    var trouble: String? {
        let stopped = stopped
        guard let first = stopped.first else { return nil }
        if stopped.count == 1 { return first.state == "unknown" ? "\(first.name) isn't on this server" : "\(first.name) stopped" }
        return "\(stopped.count) services stopped: " + stopped.map(\.name).joined(separator: ", ")
    }

    /// "All 3 services run · load 0.42 of 4 cores · up 12 days".
    var line: String {
        var parts: [String] = []
        if trouble == nil, !services.isEmpty { parts.append(services.count == 1 ? "\(services[0].name) runs" : "All \(services.count) services run") }
        if let containers { parts.append("\(containers.running) of \(containers.all) container\(containers.all == 1 ? "" : "s") run\(containers.running == 1 ? "s" : "")") }
        if let load { parts.append("Load \(load.formatted(.number.precision(.fractionLength(2))))" + (cores > 0 ? " on \(cores) core\(cores == 1 ? "" : "s")" : "")) }
        if let uptime { parts.append("up \(Self.length(uptime))") }
        return parts.joined(separator: " · ")
    }

    static func length(_ seconds: TimeInterval) -> String {
        func counted(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 60 { return counted(minutes, "minute") }
        return minutes < 48 * 60 ? counted(minutes / 60, "hour") : counted(minutes / 1_440, "day")
    }
}
