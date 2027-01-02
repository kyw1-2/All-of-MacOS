import AOMCore
import AppKit
import Combine
import Darwin

/// 7.28 (DeepSeek roadmap-16 §2.1, Little Snitch, unsigned form): which
/// process talks to which address, from `nettop -L 1 -n -x -J state`
/// (measured 2026-11-29: 35 ms, every process, no permission). Blocking
/// needs a Network Extension content filter, which macOS loads only from a
/// Developer ID app with that entitlement (see HotspotSaver.swift), so AOM
/// lists and alerts instead, and quits the app on request.
///
/// The window refreshes every 3 s while open. "Alert on new connections"
/// reads every 30 s and shows a HUD for a process reaching an address it
/// hadn't reached since watching began; it is off by default.
@MainActor
final class ConnectionMap: ObservableObject {
    static let shared = ConnectionMap()
    static let watchKey = "AOMConnectionAlerts"
    /// 9.2 (re-review 11-14): it was 10 s, a new process 8,640 times a day.
    static let watchInterval: TimeInterval = 30

    struct Connection: Hashable, Identifiable {
        var proto: String
        var local: String
        var remoteHost: String
        var remotePort: String
        var state: String
        var id: String { "\(proto) \(local) \(remoteHost) \(remotePort) \(state)" }
    }

    struct ProcessRow: Identifiable, Equatable {
        var name: String
        var pid: Int
        var connections: [Connection]
        /// When the process started, so Quit reaches this one only.
        var started: UInt64? = nil
        var id: Int { pid }
    }

    struct Event: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let process: String
        let pid: Int
        let started: UInt64?
        let remote: String
    }

    /// Kept up to date while the window is open.
    @Published private(set) var processes: [ProcessRow] = []
    @Published private(set) var events: [Event] = []
    @Published private(set) var problem: String?
    /// The last reading for the window held no connection at all.
    @Published private(set) var foundNone = false
    /// When the shown list was read, told apart from the list: each reading has
    /// a new time, and the open window's rows are drawn only for a new list.
    final class ReadClock: ObservableObject { @Published fileprivate(set) var at: Date? }
    let clock = ReadClock()
    var lastRead: Date? { clock.at }
    private var viewGeneration: UInt64 = 0
    private var watchGeneration: UInt64 = 0

    private var viewTimer: Timer?
    private var screenUse: AnyCancellable?
    var pollingView: Bool { viewTimer != nil }
    private var watchTimer: Timer?
    private var reading = false
    private var known: Set<String>?

    var watches: Bool { UserDefaults.standard.bool(forKey: Self.watchKey) }

    // MARK: Lifecycle

    /// The window's 3 s refresh, while the window can be seen.
    func startViewing() { startViewing(following: .shared) }

    func startViewing(following screen: AOMScreenUse) {
        guard screenUse == nil else { return }
        screenUse = screen.$isInUse.removeDuplicates().sink { [weak self] inUse in
            if inUse { self?.resumeView() } else { self?.pauseView() }
        }
    }

    private func resumeView() {
        guard viewTimer == nil else { return }
        viewGeneration &+= 1
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        viewTimer = timer
        refresh()
    }

    private func pauseView() {
        if viewTimer != nil { viewGeneration &+= 1 }
        viewTimer?.invalidate(); viewTimer = nil
        if !processes.isEmpty { processes = [] }
        if foundNone { foundNone = false }
        problem = nil
        if clock.at != nil { clock.at = nil }
    }

    func stopViewing() {
        screenUse = nil
        pauseView()
    }

    /// The window is closed: it opens on a new reading, not on this one.
    func endViewing() {
        stopViewing()
        if !processes.isEmpty { processes = [] }
        if foundNone { foundNone = false }
    }

    /// At launch and when the switch moves.
    func refreshWatching() {
        if watches, !PresetManager.isRunningTests, !PresetManager.isUIPreview {
            guard watchTimer == nil else { return }
            known = nil
            watchGeneration &+= 1
            let timer = Timer(timeInterval: Self.watchInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    // The open window reads more often than this.
                    if let self, self.viewTimer == nil { self.refresh() }
                }
            }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            watchTimer = timer
            refresh()
        } else {
            if watchTimer != nil { watchGeneration &+= 1 }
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
        guard !reading, !PresetManager.isRunningTests, viewTimer != nil || watchTimer != nil else { return }
        reading = true
        let viewTicket = viewTimer != nil ? viewGeneration : nil
        let watchTicket = watchTimer != nil ? watchGeneration : nil
        let includeLoopback = viewTicket != nil
        let began = Date()
        Task.detached(priority: .utility) { [weak self] in
            let result = await AOMProcessRunner.run("/usr/bin/nettop", ["-L", "1", "-n", "-x", "-J", "state"],
                                              timeout: 5, outputLimit: 8 << 20)
            let parsed = result.succeeded && !result.stdoutIncomplete ? Self.completeRows(result.stdoutText, includeLoopback: includeLoopback)?.map { row in
                var row = row
                if let pid = Int32(exactly: row.pid), let observed = PaletteProcesses.bsd(pid)?.started,
                   Double(observed) / 1_000_000 <= began.timeIntervalSince1970 { row.started = observed }
                return row
            } : nil
            await MainActor.run { [weak self] in
                guard let map = self else { return }
                map.reading = false
                guard map.viewTimer != nil || map.watchTimer != nil else { return }
                let currentView = Self.currentTicket(viewTicket, generation: map.viewGeneration, active: map.viewTimer != nil)
                let currentWatch = Self.currentTicket(watchTicket, generation: map.watchGeneration, active: map.watchTimer != nil)
                map.take(parsed?.map { process in
                    var named = process
                    if let pid = Int32(exactly: process.pid), let started = process.started, PaletteProcesses.bsd(pid)?.started == started,
                       let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName { named.name = name }
                    return named
                }, forView: currentView, forWatch: currentWatch, at: Date())
                if (map.viewTimer != nil && !currentView) || (map.watchTimer != nil && !currentWatch) { map.refresh() }
            }
        }
    }

    /// A result may update only the consumer that requested this reading.
    nonisolated static func currentTicket(_ ticket: UInt64?, generation: UInt64, active: Bool) -> Bool {
        active && ticket == generation
    }

    /// What was read; nil when nettop didn't answer. The list is published for
    /// an open window only, and nothing when it is the same.
    func take(_ read: [ProcessRow]?, forView: Bool = true, forWatch: Bool = true, at: Date = Date()) {
        if forView, viewTimer != nil {
            let problem = read == nil ? "nettop did not return a complete connection list" : nil
            if problem != self.problem { self.problem = problem }
            if let read {
                if read != processes { processes = read }
                if read.isEmpty != foundNone { foundNone = read.isEmpty }
                clock.at = at
            }
        }
        guard forWatch, let read else { return }
        // Viewing may include loopback; the pre-existing alert contract does not.
        let external = read.compactMap { row -> ProcessRow? in
            var row = row
            row.connections.removeAll { Self.isLoopback($0.remoteHost) }
            return row.connections.isEmpty ? nil : row
        }
        noticeNew(external)
    }

    private func noticeNew(_ processes: [ProcessRow]) {
        guard watchTimer != nil else { return }
        let pairs = Self.pairs(processes)
        guard let known else { self.known = pairs; return }
        let fresh = pairs.subtracting(known)
        self.known = Self.remembered(known, adding: pairs)
        guard !fresh.isEmpty else { return }
        let batch = Self.newEvents(processes, fresh: fresh)
        events = Array((batch.events + events).prefix(Self.eventLimit))
        if let first = batch.events.first {
            let more = batch.count > 1 ? " and \(batch.count - 1) more" : ""
            // 9.3.1: an alert that was switched on is no completion, which the
            // default feedback leaves out: it never showed.
            GestureHUD.shared.show(title: "New connection", detail: "\(first.process) · Peer \(first.remote)\(more)",
                                   icon: "point.3.connected.trianglepath.dotted", kind: .explicit)
        }
    }

    private static let eventLimit = 200

    static func newEvents(_ processes: [ProcessRow], fresh: Set<String>) -> (events: [Event], count: Int) {
        struct Destination: Hashable { let process: String; let remote: String }
        var seen = Set<Destination>()
        var added: [Event] = []
        for process in processes {
            for connection in process.connections where fresh.contains(pairKey(process.name, connection)) {
                let remote = "\(connection.remoteHost):\(connection.remotePort)"
                guard seen.insert(Destination(process: process.name, remote: remote)).inserted,
                      added.count < eventLimit else { continue }
                added.append(Event(date: Date(), process: process.name, pid: process.pid,
                                   started: process.started, remote: remote))
            }
        }
        return (added, seen.count)
    }

    func clearEvents() { events.removeAll() }

    /// Quits the process's app (or asks a plain process to end) — the one
    /// that was listed. 7.61 (line audit W20): its start time is checked, so
    /// an event minutes old can't reach a program that has its number now.
    func quit(pid: Int, started: UInt64?, name: String) {
        // 7.29 (DeepSeek D1): never AOM itself (its own rows are listed too).
        guard Self.canQuit(pid: pid) else {
            GestureHUD.shared.show(title: "Not Quit", detail: pid > 1 ? "That is All of MacOS itself." : "macOS itself needs that process.",
                                   icon: "xmark.octagon")
            return
        }
        guard let started, PaletteProcesses.bsd(pid_t(pid))?.started == started else {
            GestureHUD.shared.show(title: "Not Quit", detail: started == nil ? "AOM can’t tell which process that was. The list is read again." : "\(name) has already quit; process \(pid) is another program now.",
                                   icon: "xmark.octagon")
            refresh()
            return
        }
        let ok: Bool
        if let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
            ok = app.askToQuit()
        } else {
            ok = kill(pid_t(pid), SIGTERM) == 0
        }
        // A process of another user or the system refuses (EPERM): say so.
        if !ok { GestureHUD.shared.show(title: "Not Quit", detail: "macOS didn't let AOM end that process.", icon: "xmark.octagon") }
        refresh()
    }

    /// Pure: what an empty list says. 9.3.1: it was a header with nothing
    /// under it, whether nothing was read yet or no row held what was typed.
    nonisolated static func emptyLine(filter: String, hasRows: Bool, foundNone: Bool) -> String? {
        if hasRows { return filter.isEmpty ? nil : "No app, address or port matches “\(filter)”" }
        return foundNone ? "No open connections" : "Reading…"
    }

    /// Pure (D1): any process but AOM's own, and not the kernel or launchd.
    nonisolated static func canQuit(pid: Int, own: Int = Int(ProcessInfo.processInfo.processIdentifier)) -> Bool {
        pid > 1 && pid != own
    }

    // MARK: Pure

    /// 7.29 (DeepSeek D7): "process|host:port" — a new port on a known host
    /// (443 → 8443) is a new destination too.
    nonisolated static func pairKey(_ process: String, _ connection: Connection) -> String {
        "\(process)|\(connection.remoteHost):\(connection.remotePort)"
    }

    /// Pure: the destinations remembered after a reading. 7.29 security
    /// review (M1): the set only ever grew while "new connection" alerts were
    /// on (a browser reaches thousands of host:port pairs a day, and the
    /// switch stays on for weeks). Past `limit` it starts again from the
    /// connections open now; an older destination that comes back is
    /// announced once more, which errs on the telling side.
    nonisolated static func remembered(_ known: Set<String>, adding pairs: Set<String>, limit: Int = 20_000) -> Set<String> {
        let merged = known.union(pairs)
        return merged.count > max(limit, pairs.count) ? pairs : merged
    }

    /// "process|remote host:port" for every connection with a remote end.
    static func pairs(_ processes: [ProcessRow]) -> Set<String> {
        var result = Set<String>()
        for process in processes { for connection in process.connections { result.insert(pairKey(process.name, connection)) } }
        return result
    }

    /// A complete reading fails closed on structural ambiguity. The older
    /// tolerant parser also clears scope on malformed process records.
    nonisolated static func completeRows(_ text: String, includeLoopback: Bool) -> [ProcessRow]? {
        parseRows(text, includeLoopback: includeLoopback, strict: true)
    }

    nonisolated static func parse(_ text: String, includeLoopback: Bool = false) -> [ProcessRow] {
        parseRows(text, includeLoopback: includeLoopback, strict: false) ?? []
    }

    private nonisolated static func parseRows(_ text: String, includeLoopback: Bool, strict: Bool) -> [ProcessRow]? {
        var processes: [ProcessRow] = [], seen = Set<Int>()
        var current: Int?, hasHeader = false
        for raw in text.split(whereSeparator: \.isNewline) {
            guard let fields = NettopCSV.fields(raw), let first = fields.first else {
                current = nil
                if strict { return nil }
                continue
            }
            if first.isEmpty {
                if fields.count >= 2, fields[1] == "state", fields.dropFirst(2).allSatisfy(\.isEmpty) {
                    hasHeader = true
                    current = nil; processes = []; seen = []
                } else {
                    current = nil
                    if strict { return nil }
                }
                continue
            }
            if strict && !hasHeader { return nil }
            if let arrow = first.range(of: "<->") {
                guard let index = current, let space = first.firstIndex(of: " "), space < arrow.lowerBound,
                      first.index(after: space) < arrow.lowerBound,
                      fields.count >= 2, fields.dropFirst(2).allSatisfy(\.isEmpty) else {
                    current = nil
                    if strict { return nil }
                    continue
                }
                let proto = String(first[..<space])
                guard ["tcp4", "tcp6", "udp4", "udp6", "quic4", "quic6"].contains(proto) else {
                    current = nil
                    if strict { return nil }
                    continue
                }
                let local = String(first[first.index(after: space)..<arrow.lowerBound])
                let remote = String(first[arrow.upperBound...])
                if unbound(remote, ipv6: proto.hasSuffix("6")) { continue }
                guard validLocal(local, ipv6: proto.hasSuffix("6")) else {
                    current = nil
                    if strict { return nil }
                    continue
                }
                guard let (host, port) = endpoint(remote, ipv6: proto.hasSuffix("6")) else {
                    current = nil
                    if strict { return nil }
                    continue
                }
                guard includeLoopback || !isLoopback(host) else { continue }
                let connection = Connection(proto: proto, local: local, remoteHost: host, remotePort: port, state: fields[1])
                if !processes[index].connections.contains(connection) { processes[index].connections.append(connection) }
            } else {
                guard fields.count >= 2, fields.dropFirst().allSatisfy(\.isEmpty),
                      let process = NettopCSV.process(first), seen.insert(process.pid).inserted else {
                    current = nil
                    if strict { return nil }
                    continue
                }
                current = processes.count
                processes.append(ProcessRow(name: process.name, pid: process.pid, connections: []))
            }
        }
        guard !strict || hasHeader else { return nil }
        return processes.filter { !$0.connections.isEmpty }
            .sorted { $0.connections.count != $1.connections.count ? $0.connections.count > $1.connections.count : $0.name < $1.name }
    }

    private nonisolated static func unbound(_ text: String, ipv6: Bool) -> Bool {
        let separator: Character = ipv6 ? "." : ":"
        if text == "*" || text == "*\(separator)*" { return true }
        return text.hasPrefix("*\(separator)") && UInt16(text.dropFirst(2)) != nil
    }

    private nonisolated static func validLocal(_ text: String, ipv6: Bool) -> Bool {
        if unbound(text, ipv6: ipv6) { return true }
        let separator: Character = ipv6 ? "." : ":"
        guard let index = text.lastIndex(of: separator) else { return false }
        return UInt16(text[text.index(after: index)...]) != nil &&
            numericAddress(String(text[..<index]), ipv6: ipv6) != nil
    }

    /// IPv4 peers use a colon before the port, IPv6 peers a dot. Strip an
    /// IPv6 scope suffix only for validation, not for display.
    nonisolated static func endpoint(_ text: String, ipv6: Bool) -> (String, String)? {
        let separator: Character = ipv6 ? "." : ":"
        guard let index = text.lastIndex(of: separator) else { return nil }
        let host = String(text[..<index]), port = String(text[text.index(after: index)...])
        guard let number = UInt16(port), number > 0, numericAddress(host, ipv6: ipv6) != nil else { return nil }
        return (host, String(number))
    }

    private nonisolated static func numericAddress(_ host: String, ipv6: Bool) -> [UInt8]? {
        let address = host.split(separator: "%", omittingEmptySubsequences: false)
        guard !address.isEmpty, !address[0].isEmpty, address.count <= 2,
              address.count == 1 || (ipv6 && !address[1].isEmpty &&
                address[1].utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }))
        else { return nil }
        let value = String(address[0])
        if ipv6 {
            var bytes = in6_addr()
            guard inet_pton(AF_INET6, value, &bytes) == 1 else { return nil }
            return withUnsafeBytes(of: &bytes) { Array($0) }
        }
        var bytes = in_addr()
        guard inet_pton(AF_INET, value, &bytes) == 1 else { return nil }
        return withUnsafeBytes(of: &bytes) { Array($0) }
    }

    nonisolated static func isLoopback(_ host: String) -> Bool {
        if let ipv4 = numericAddress(host, ipv6: false) { return ipv4.first == 127 }
        guard let bytes = numericAddress(host, ipv6: true), bytes.count == 16 else { return false }
        if bytes.dropLast().allSatisfy({ $0 == 0 }) { return bytes[15] == 1 }
        return bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 0xff && bytes[11] == 0xff && bytes[12] == 127
    }

}
