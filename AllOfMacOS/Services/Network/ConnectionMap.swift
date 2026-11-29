import AppKit

/// 7.28 (DeepSeek roadmap-16 §2.1, Little Snitch, unsigned form): which
/// process talks to which address, from `nettop -L 1 -n -x -J state`
/// (measured 2026-11-29: 35 ms, every process, no permission). Blocking
/// needs a Network Extension content filter, which macOS loads only from a
/// Developer ID app with that entitlement (see HotspotSaver.swift), so AOM
/// lists and alerts instead, and quits the app on request.
///
/// The window refreshes every 3 s while open. "Alert on new connections"
/// reads every 10 s and shows a HUD for a process reaching an address it
/// hadn't reached since watching began; it is off by default.
@MainActor
final class ConnectionMap: ObservableObject {
    static let shared = ConnectionMap()
    static let watchKey = "AOMConnectionAlerts"

    struct Connection: Hashable, Identifiable {
        var proto: String
        var local: String
        var remoteHost: String
        var remotePort: String
        var state: String
        var id: String { "\(proto) \(local) \(remoteHost) \(remotePort)" }
    }

    struct ProcessRow: Identifiable, Equatable {
        var name: String
        var pid: Int
        var connections: [Connection]
        var id: Int { pid }
    }

    struct Event: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let process: String
        let pid: Int
        let remote: String
    }

    @Published private(set) var processes: [ProcessRow] = []
    @Published private(set) var events: [Event] = []
    @Published private(set) var problem: String?
    @Published var isPresented = false

    private var viewTimer: Timer?
    private var watchTimer: Timer?
    private var reading = false
    private var known: Set<String>?

    var watches: Bool { UserDefaults.standard.bool(forKey: Self.watchKey) }

    // MARK: Lifecycle

    /// The window's 3 s refresh.
    func startViewing() {
        guard viewTimer == nil else { return }
        refresh()
        let timer = Timer(timeInterval: 3, repeats: true) { _ in MainActor.assumeIsolated { ConnectionMap.shared.refresh() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        viewTimer = timer
    }

    func stopViewing() { viewTimer?.invalidate(); viewTimer = nil }

    /// At launch and when the switch moves.
    func refreshWatching() {
        if watches, !PresetManager.isRunningTests, !PresetManager.isUIPreview {
            guard watchTimer == nil else { return }
            known = nil
            let timer = Timer(timeInterval: 10, repeats: true) { _ in MainActor.assumeIsolated { ConnectionMap.shared.refresh() } }
            timer.tolerance = 2
            RunLoop.main.add(timer, forMode: .common)
            watchTimer = timer
            refresh()
        } else {
            watchTimer?.invalidate(); watchTimer = nil
            known = nil
        }
    }

    func setWatching(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.watchKey)
        refreshWatching()
        objectWillChange.send()
    }

    func refresh() {
        guard !reading, !PresetManager.isRunningTests else { return }
        reading = true
        Task.detached(priority: .utility) {
            let result = await AOMProcessRunner.run("/usr/bin/nettop", ["-L", "1", "-n", "-x", "-J", "state"],
                                              timeout: 5, outputLimit: 8 << 20)
            let parsed = result.succeeded ? Self.parse(result.stdoutText) : nil
            await MainActor.run {
                let map = ConnectionMap.shared
                map.reading = false
                guard let parsed else { map.problem = "nettop didn't answer"; return }
                map.problem = nil
                map.processes = parsed.map { process in
                    var named = process
                    if let app = NSRunningApplication(processIdentifier: pid_t(process.pid)), let name = app.localizedName { named.name = name }
                    return named
                }
                map.noticeNew()
            }
        }
    }

    private func noticeNew() {
        guard watchTimer != nil else { return }
        let pairs = Self.pairs(processes)
        guard let known else { self.known = pairs; return }
        let fresh = pairs.subtracting(known)
        self.known = known.union(pairs)
        guard !fresh.isEmpty else { return }
        var added: [Event] = []
        for process in processes {
            for connection in process.connections where fresh.contains("\(process.name)|\(connection.remoteHost)") {
                if added.contains(where: { $0.process == process.name && $0.remote.hasPrefix(connection.remoteHost) }) { continue }
                added.append(Event(date: Date(), process: process.name, pid: process.pid,
                                   remote: "\(connection.remoteHost):\(connection.remotePort)"))
            }
        }
        events = Array((added + events).prefix(200))
        if let first = added.first {
            let more = added.count > 1 ? " and \(added.count - 1) more" : ""
            GestureHUD.shared.show(title: "New connection", detail: "\(first.process) → \(first.remote)\(more)",
                                   icon: "point.3.connected.trianglepath.dotted")
        }
    }

    func clearEvents() { events.removeAll() }

    /// Quits the process's app (or asks a plain process to end).
    func quit(pid: Int) {
        if let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
            _ = app.terminate()
        } else {
            kill(pid_t(pid), SIGTERM)
        }
        refresh()
    }

    // MARK: Pure

    /// "process|remote host" for every connection with a remote end.
    static func pairs(_ processes: [ProcessRow]) -> Set<String> {
        var result = Set<String>()
        for process in processes { for connection in process.connections { result.insert("\(process.name)|\(connection.remoteHost)") } }
        return result
    }

    /// Parses nettop's CSV: a "name.pid,," line per process, then a
    /// "proto local<->remote,state," line per socket. Sockets without a
    /// remote end (listening, unbound UDP) and loopback are dropped, and so
    /// are processes left with none. IPv4 ends are "a.b.c.d:port", IPv6
    /// "addr.port".
    nonisolated static func parse(_ text: String) -> [ProcessRow] {
        var processes: [ProcessRow] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.hasPrefix(",") { continue }
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard let first = fields.first, !first.isEmpty else { continue }
            if let arrow = first.range(of: "<->") {
                guard !processes.isEmpty, let space = first.firstIndex(of: " ") else { continue }
                let proto = String(first[..<space])
                let local = String(first[first.index(after: space)..<arrow.lowerBound])
                let remote = String(first[arrow.upperBound...])
                guard let (host, port) = endpoint(remote, ipv6: proto.hasSuffix("6")), !isLoopback(host) else { continue }
                let connection = Connection(proto: proto, local: local, remoteHost: host, remotePort: port,
                                            state: fields.count > 1 ? fields[1] : "")
                if !processes[processes.count - 1].connections.contains(connection) {
                    processes[processes.count - 1].connections.append(connection)
                }
            } else if let dot = first.lastIndex(of: "."), let pid = Int(first[first.index(after: dot)...]) {
                processes.append(ProcessRow(name: String(first[..<dot]), pid: pid, connections: []))
            }
        }
        return processes.filter { !$0.connections.isEmpty }
            .sorted { $0.connections.count != $1.connections.count ? $0.connections.count > $1.connections.count : $0.name < $1.name }
    }

    /// "17.57.145.25:5223" → ("17.57.145.25", "5223"); "fe80::1%en0.54318" →
    /// ("fe80::1%en0", "54318"); a wildcard end ("*:*", "*.*") → nil.
    nonisolated static func endpoint(_ text: String, ipv6: Bool) -> (String, String)? {
        guard !text.hasPrefix("*") else { return nil }
        let separator: Character = ipv6 ? "." : ":"
        guard let index = text.lastIndex(of: separator) else { return nil }
        let host = String(text[..<index])
        let port = String(text[text.index(after: index)...])
        guard !host.isEmpty, port != "*" else { return nil }
        return (host, port)
    }

    nonisolated static func isLoopback(_ host: String) -> Bool {
        host.hasPrefix("127.") || host == "::1" || host.hasPrefix("::1%")
    }
}
