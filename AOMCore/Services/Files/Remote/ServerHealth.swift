import Foundation

/// How a server is, read over SSH from what Linux tells of itself (9.4, new
/// feature 7). Nothing is installed there and nothing is changed.
public struct ServerHealth: Equatable, Sendable {
    public struct Disk: Equatable, Sendable {
        /// Where it is in the server's folders.
        public var place: String
        public var used: Double

        public init(place: String, used: Double) { (self.place, self.used) = (place, used) }
    }

    public struct Service: Equatable, Sendable {
        public var name: String
        /// systemd's word: active, inactive, failed, activating, unknown.
        public var state: String
        public var runs: Bool { ["active", "activating", "reloading"].contains(state) }

        public init(name: String, state: String) { (self.name, self.state) = (name, state) }
    }

    /// Of the last minute, nil where the server didn't tell, and how many cores share it.
    public var load: Double?
    public var cores = 0
    /// Shares from 0 to 1; nil where the server didn't tell.
    public var processor: Double?
    public var memory: Double?
    /// The fullest first.
    public var disks: [Disk] = []
    public var uptime: TimeInterval?
    /// Those that stopped first, then as the person named them.
    public var services: [Service] = []
    /// Docker's, where the server lets this user ask.
    public var containers: (running: Int, all: Int)?

    public init() {}

    public var stopped: [Service] { services.filter { !$0.runs } }

    public static func == (one: Self, two: Self) -> Bool {
        one.load == two.load && one.cores == two.cores && one.processor == two.processor && one.memory == two.memory && one.disks == two.disks
            && one.uptime == two.uptime && one.services == two.services && one.containers?.running == two.containers?.running
            && one.containers?.all == two.containers?.all
    }

    public enum Failure: LocalizedError, Equatable {
        case notLinux(String), noAnswer, cutShort

        public var errorDescription: String? {
            switch self {
            case .notLinux(let system): return "This works with Linux servers; this one runs \(system)."
            case .cutShort: return "The answer ended early. AOM asks again later."
            case .noAnswer: return "The server let AOM in but runs no commands for it."
            }
        }
    }

    // MARK: What is asked

    public static let mostServices = 12

    /// Letters, digits and . _ @ - only: a name goes into a command.
    public static func isServiceName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 80 && name.utf8.first != 45 && name.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || [46, 95, 64, 45].contains(byte)
        }
    }

    /// "nginx, postgresql" as it is typed; those that can't be asked for apart.
    public static func services(typed text: String) -> (names: [String], refused: [String]) {
        var names: [String] = [], refused: [String] = []
        for word in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init) {
            if !isServiceName(word) { refused.append(word) } else if !names.contains(word) { names.append(word) }
        }
        return (Array(names.prefix(mostServices)), refused + names.dropFirst(mostServices))
    }

    /// One fixed bundle that only reads. In the server's own `sh`, whichever
    /// shell the person signs in to; there is no ' in it.
    public static func command(services: [String]) -> String {
        let names = services.filter(isServiceName).prefix(mostServices).joined(separator: " ")
        let script = [
            "LC_ALL=C; export LC_ALL",
            "echo @system; uname -s",
            "echo @load; cat /proc/loadavg",
            "echo @cores; grep -c ^processor /proc/cpuinfo",
            "echo @memory; cat /proc/meminfo",
            "echo @uptime; cat /proc/uptime",
            "echo @disks; df -Pk",
            names.isEmpty ? nil : "echo @services; systemctl is-active \(names)",
            "echo @containers; docker ps -a --format \"{{.State}}\"",
            "echo @before; head -n 1 /proc/stat; sleep 1; echo @after; head -n 1 /proc/stat",
            "echo @end",
        ].compactMap { $0 }.joined(separator: "; ")
        return "sh -c '\(script)' 2>/dev/null"
    }

    // MARK: What is answered

    public static func read(_ text: String, services names: [String]) throws -> ServerHealth {
        var parts: [String: [String]] = [:], part = ""
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("@") { part = String(line.dropFirst()); parts[part] = [] } else { parts[part]?.append(line) }
        }
        guard let system = parts["system"]?.first?.trimmingCharacters(in: .whitespaces), !system.isEmpty else { throw Failure.noAnswer }
        guard system == "Linux" else { throw Failure.notLinux(String(system.prefix(40))) }

        // 9.6.2: half an answer read as a server at rest that had just begun.
        guard parts["end"] != nil else { throw Failure.cutShort }

        var health = ServerHealth()
        health.load = parts["load"]?.first.flatMap { $0.split(separator: " ").first }.flatMap { Double($0) }
        health.cores = parts["cores"]?.first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0
        health.uptime = parts["uptime"]?.first.flatMap { $0.split(separator: " ").first }.flatMap { Double($0) }
        health.memory = memory(parts["memory"] ?? [])
        health.disks = disks(parts["disks"] ?? [])
        if let before = parts["before"]?.first, let after = parts["after"]?.first { health.processor = processor(before, after) }

        // One word for each, in the order they were asked for.
        let states = (parts["services"] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }, asked = names.filter(isServiceName).prefix(mostServices)
        if states.count == asked.count {
            let all = zip(asked, states).map { Service(name: $0, state: $1) }
            health.services = all.filter { !$0.runs } + all.filter(\.runs)
        }
        let containers = parts["containers"] ?? []
        if !containers.isEmpty { health.containers = (containers.filter { $0.hasPrefix("running") }.count, containers.count) }
        return health
    }

    /// What programs hold. Linux keeps files in what is left, and gives that
    /// back when asked: MemAvailable counts it as free.
    private static func memory(_ lines: [String]) -> Double? {
        var sizes: [String: Double] = [:]
        for line in lines {
            let words = line.split(separator: ":", maxSplits: 1)
            guard words.count == 2, let size = words[1].split(separator: " ").first.flatMap({ Double($0) }) else { continue }
            sizes[String(words[0])] = size
        }
        guard let total = sizes["MemTotal"], total > 0 else { return nil }
        // Before Linux 3.14 there is no MemAvailable.
        let free = sizes["MemAvailable"] ?? (sizes["MemFree"] ?? 0) + (sizes["Buffers"] ?? 0) + (sizes["Cached"] ?? 0)
        return min(1, max(0, 1 - free / total))
    }

    /// Real disks, each once: a server lists its memory, its containers' layers
    /// and its packages as disks as well, and some of them are always full.
    private static func disks(_ lines: [String]) -> [Disk] {
        var found: [String: Disk] = [:]
        for line in lines.dropFirst() {
            let words = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true).map(String.init)
            guard words.count == 6, let used = Double(words[2]), let free = Double(words[3]), used + free > 0 else { continue }
            let (device, place) = (words[0], words[5].trimmingCharacters(in: .whitespaces))
            guard device.hasPrefix("/dev/") || device.contains(":") || place == "/", !device.hasPrefix("/dev/loop"),
                  !["/boot", "/snap", "/efi", "/proc", "/sys", "/dev"].contains(where: { place == $0 || place.hasPrefix($0 + "/") }) else { continue }
            // The same disk at another place too: the shorter place is its own.
            if let other = found[device], other.place.count <= place.count { continue }
            found[device] = Disk(place: place, used: used / (used + free))
        }
        return found.values.sorted { ($0.used, $1.place) > ($1.used, $0.place) }
    }

    /// The share of the time between two readings that wasn't idle.
    private static func processor(_ before: String, _ after: String) -> Double? {
        func times(_ line: String) -> [Double] { line.split(separator: " ").dropFirst().prefix(8).compactMap { Double($0) } }
        let one = times(before), two = times(after)
        guard one.count >= 4, one.count == two.count else { return nil }
        let spent = zip(two, one).map { max(0, $0 - $1) }, all = spent.reduce(0, +)
        guard all > 0 else { return nil }
        // Waiting for a disk is idle too.
        return min(1, max(0, 1 - (spent[3] + (spent.count > 4 ? spent[4] : 0)) / all))
    }
}

extension SFTPClient {
    /// How the server is, over the connection its files use.
    public func health(services: [String]) async throws -> ServerHealth {
        guard Self.isSafeDestination(destination) else { throw RemoteError.badAddress }
        let result = await AOMProcessRunner.run("/usr/bin/ssh", healthArguments(services: services, in: FileManager.default.temporaryDirectory), timeout: 20)
        if result.cancelled { throw CancellationError() }
        if result.timedOut { throw RemoteError.sftp(ConnectFailureReason.timeout.sentence) }
        // ssh says 255 when it didn't get there; anything else is of the commands.
        if let error = result.launchError { throw RemoteError.sftp(error) }
        if result.status == 255 { throw RemoteError.sftp(Self.explain(result.stderrText, destination: destination)) }
        return try ServerHealth.read(result.stdoutText, services: services)
    }

    func healthArguments(services: [String], in temporary: URL) -> [String] {
        ["-T", "-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2"]
            + (port > 0 ? ["-p", String(port)] : []) + Self.sharing(destination: destination, port: port, in: temporary)
            + ["--", destination, ServerHealth.command(services: services)]
    }
}

/// What is worth saying about the servers, from one reading to the next.
public struct ServerNews: Equatable, Sendable {
    public enum Item: Equatable, Sendable {
        case stopped(service: String, server: String)
        case full(place: String, percent: Int, server: String)
        case away(server: String)
    }

    /// Said already, and still so. Kept over a restart of AOM.
    public var told: Set<String>
    /// Failures in a row while this Mac was online.
    private var misses: [UUID: Int] = [:]

    public init(told: Set<String> = []) { self.told = told }

    public static let fullFrom = 0.9
    /// It has to go below this before it is said again.
    static let roomFrom = 0.87

    public mutating func read(_ health: ServerHealth, id: UUID, name: String) -> [Item] {
        misses[id] = 0
        told.remove("\(id) away")
        var news: [Item] = []
        for service in health.services where service.state != "unknown" {
            if service.runs { told.remove("\(id) service \(service.name)") } else if told.insert("\(id) service \(service.name)").inserted {
                news.append(.stopped(service: service.name, server: name))
            }
        }
        for disk in health.disks {
            let key = "\(id) disk \(disk.place)"
            if disk.used < Self.roomFrom { told.remove(key) } else if disk.used >= Self.fullFrom, told.insert(key).inserted {
                news.append(.full(place: disk.place, percent: Int((disk.used * 100).rounded(.down)), server: name))
            }
        }
        return news
    }

    /// Only the second in a row counts, and only while this Mac is online.
    public mutating func missed(id: UUID, name: String, isOnline: Bool) -> [Item] {
        guard isOnline else { return [] }
        misses[id, default: 0] += 1
        guard misses[id, default: 0] >= 2, told.insert("\(id) away").inserted else { return [] }
        return [.away(server: name)]
    }

    public mutating func forget(_ id: UUID) {
        misses[id] = nil
        told = told.filter { !$0.hasPrefix(id.uuidString) }
    }
}
