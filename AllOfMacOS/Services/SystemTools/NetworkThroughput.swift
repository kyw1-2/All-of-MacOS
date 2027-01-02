import AOMCore
import Combine
import Darwin
import Foundation

/// 7.22 (DeepSeek 7.21 report §4.5, iStat Menus / Proxyman's overview): how
/// fast this Mac is receiving and sending right now. The interface byte
/// counters (`getifaddrs` → `if_data`) are read once a second while the
/// gauge is on screen; the last 60 readings make the sparkline. Loopback and
/// inactive interfaces are left out.
@MainActor
final class NetworkThroughput: ObservableObject {
    struct Sample: Equatable {
        var received: Double   // bytes per second
        var sent: Double
    }

    @Published private(set) var samples: [Sample] = []
    private var timer: Timer?
    private var screenUse: AnyCancellable?
    var isReading: Bool { timer != nil }
    private var last: (time: TimeInterval, received: UInt64, sent: UInt64)?
    private var stoppedAt: TimeInterval?
    /// 7.27: `if_data`'s byte counters are 32-bit and wrap every 4 GiB, so
    /// each interface's last raw reading is kept and the totals below grow
    /// by wrap-aware differences.
    private var lastRaw: [String: (received: UInt32, sent: UInt32)] = [:]
    private var totals: (received: UInt64, sent: UInt64) = (0, 0)

    nonisolated static let window = 60

    deinit { timer?.invalidate() }

    var current: Sample { samples.last ?? Sample(received: 0, sent: 0) }

    func start() { start(following: .shared) }

    func start(following screen: AOMScreenUse) {
        guard screenUse == nil else { return }
        screenUse = screen.$isInUse.sink { [weak self] active in
            if active { self?.resume() } else { self?.pause() }
        }
    }

    private func resume() {
        guard timer == nil else { return }
        // 9.3.1: "Last 60 s" went on from readings of before the window was hidden.
        if let stoppedAt, ProcessInfo.processInfo.systemUptime - stoppedAt > 5 { samples = [] }
        stoppedAt = nil
        read()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        screenUse = nil
        pause()
    }

    private func pause() {
        guard timer != nil else { return }
        timer?.invalidate(); timer = nil
        last = nil; lastRaw = [:]
        stoppedAt = ProcessInfo.processInfo.systemUptime
    }

    private func read() {
        // 9.3.1: the adapters only, as in the menu bar's reading. What a VPN
        // carries went through its tunnel and through Wi-Fi, and counted twice.
        let raw = StatsReadout.links(Self.interfaceCounters())
        let step = Self.delta(previous: lastRaw, current: raw)
        lastRaw = raw
        totals = (totals.received &+ step.received, totals.sent &+ step.sent)
        let totals = self.totals
        let now = ProcessInfo.processInfo.systemUptime
        defer { last = (now, totals.received, totals.sent) }
        guard let last else { return }
        let sample = Self.rate(previous: (last.received, last.sent), current: (totals.received, totals.sent),
                               seconds: now - last.time)
        var updated = samples
        updated.append(sample)
        if updated.count > Self.window { updated.removeFirst(updated.count - Self.window) }
        // Keep the one-second counter and full 60-second history, but a
        // flat, full window (e.g. offline) has nothing new to publish.
        if updated != samples { samples = updated }
    }

    /// Pure: bytes per second between two counter readings. A counter that
    /// went backwards (an interface reset, a 32-bit wrap) counts as zero.
    nonisolated static func rate(previous: (UInt64, UInt64), current: (UInt64, UInt64), seconds: Double) -> Sample {
        guard seconds > 0.05 else { return Sample(received: 0, sent: 0) }
        let received = current.0 >= previous.0 ? Double(current.0 - previous.0) : 0
        let sent = current.1 >= previous.1 ? Double(current.1 - previous.1) : 0
        return Sample(received: received / seconds, sent: sent / seconds)
    }

    /// The raw 32-bit counters of each up, non-loopback link interface.
    nonisolated static func interfaceCounters() -> [String: (received: UInt32, sent: UInt32)] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [:] }
        defer { freeifaddrs(head) }
        var result: [String: (received: UInt32, sent: UInt32)] = [:]
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = pointer {
            defer { pointer = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let data = entry.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            result[String(cString: entry.pointee.ifa_name)] = (data.pointee.ifi_ibytes, data.pointee.ifi_obytes)
        }
        return result
    }

    /// Pure: bytes moved since `previous`, per interface. A counter that
    /// went from the top quarter of its range to the bottom quarter wrapped
    /// and counts the difference modulo 2³²; any other drop is a reset (0).
    /// Interfaces new since `previous` start counting from now.
    nonisolated static func delta(previous: [String: (received: UInt32, sent: UInt32)],
                                  current: [String: (received: UInt32, sent: UInt32)]) -> (received: UInt64, sent: UInt64) {
        func step(_ old: UInt32, _ new: UInt32) -> UInt64 {
            if new >= old { return UInt64(new - old) }
            return old > UInt32.max / 4 * 3 && new < UInt32.max / 4 ? UInt64(new &- old) : 0
        }
        var received: UInt64 = 0, sent: UInt64 = 0
        for (name, now) in current {
            guard let then = previous[name] else { continue }
            received += step(then.received, now.received)
            sent += step(then.sent, now.sent)
        }
        return (received, sent)
    }

    /// "1.2 MB/s", "340 KB/s", "0 KB/s" (the formatter writes "Zero KB").
    nonisolated static func format(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond.isFinite else { return "—" }
        guard bytesPerSecond >= 1 else { return "0 KB/s" }
        let bytes = bytesPerSecond >= Double(Int64.max) ? Int64.max : Int64(bytesPerSecond)
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary) + "/s"
    }
}

// MARK: - 7.23: traffic by app (the 7.22 open item, Little Snitch / iStat's list)

/// Which apps are using the network now: `nettop` reports each process's
/// bytes since it began, and what was added since the last reading is its
/// rate. Read every 3 s while the sheet can be seen; nettop needs no
/// permission.
@MainActor
final class AppTraffic: ObservableObject {
    static let shared = AppTraffic()
    struct Row: Identifiable, Equatable {
        let name: String
        let pid: Int
        var received: Double
        var sent: Double
        var started: UInt64? = nil
        var id: Int { pid }
        var total: Double { received + sent }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var problem: String?
    /// 9.3.1: before the first answer "No app is using the network" was a guess.
    @Published private(set) var hasRead = false
    @Published private(set) var lastReadAt: Date?
    @Published private(set) var sampleSeconds: TimeInterval?
    private var viewOwners = Set<UUID>()
    private var timer: Timer?
    private var screenUse: AnyCancellable?
    private var reading: Task<Void, Never>?
    private var generation: UInt64 = 0
    private let reader: @Sendable () -> Reading?
    private let synthetic: Bool
    var isReading: Bool { timer != nil }

    /// Each process's bytes so far, by PID.
    typealias Counters = [Int: (name: String, received: Double, sent: Double)]
    struct Reading {
        var counters: Counters
        var time: TimeInterval
        // nil is reserved for pure synthetic callers with no process table.
        var identities: [Int: UInt64]? = nil
        var at: Date = Date()
    }
    private var last: Reading?

    init() { reader = { Self.read() }; synthetic = false }
    init(reader: @escaping @Sendable () -> Reading?) { self.reader = reader; synthetic = true }

    func start() { start(following: .shared) }

    func start(view owner: UUID) {
        if viewOwners.insert(owner).inserted, viewOwners.count == 1 { start() }
    }

    func stop(view owner: UUID) {
        if viewOwners.remove(owner) != nil, viewOwners.isEmpty { stop() }
    }

    func start(following screen: AOMScreenUse) {
        guard screenUse == nil else { return }
        screenUse = screen.$isInUse.sink { [weak self] active in
            if active { self?.resume() } else { self?.pause() }
        }
    }

    private func resume() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func stop() {
        screenUse = nil
        pause()
    }

    private func pause() {
        timer?.invalidate(); timer = nil
        generation &+= 1
        // nettop is a blocking subprocess. Task cancellation cannot stop its
        // current read, so keep the occupied slot until that task returns.
        reading?.cancel()
        last = nil
        if hasRead { hasRead = false }
        if !rows.isEmpty { rows = [] }
        if problem != nil { problem = nil }
        lastReadAt = nil
        sampleSeconds = nil
    }
    deinit { timer?.invalidate(); reading?.cancel() }

    func refresh() {
        guard timer != nil, reading == nil, synthetic || !PresetManager.isRunningTests else { return }
        // One from before the window was hidden says nothing about now.
        let now = ProcessInfo.processInfo.systemUptime
        let recent = last.flatMap { now - $0.time < 15 ? $0 : nil }
        let revision = generation
        let read = reader
        // Even a cancelled pass guarantees that the occupied slot is released
        // on the main actor, then a reopened view can request one fresh pass.
        reading = Task.detached(priority: .utility) { [weak self] in
            let pair = await Self.readPair(recent: recent, read: read)
            await MainActor.run {
                guard let self else { return }
                self.reading = nil
                guard self.generation == revision, self.timer != nil, !Task.isCancelled else {
                    if self.timer != nil { self.refresh() }
                    return
                }
                self.last = pair?.after
                if let rows = pair?.rows {
                    self.rows = Array(rows.filter { $0.total >= 1 }.prefix(12))
                    self.problem = nil
                    self.lastReadAt = pair?.after?.at
                    self.sampleSeconds = pair?.seconds
                    if !self.hasRead { self.hasRead = true }
                } else {
                    self.problem = "nettop didn't answer"
                }
            }
        }
    }

    private nonisolated static func readPair(recent: Reading?, read: @Sendable () -> Reading?) async -> (after: Reading?, rows: [Row]?, seconds: TimeInterval?)? {
        guard !Task.isCancelled else { return nil }
        var before = recent
        if before == nil {
            before = read()
            guard before != nil else { return (nil, nil, nil) }
            do { try await Task.sleep(for: .seconds(1)) } catch { return nil }
        }
        guard !Task.isCancelled else { return nil }
        let after = before == nil ? nil : read()
        guard !Task.isCancelled else { return nil }
        let rows = before.flatMap { before in after.map { Self.rows(from: before, to: $0) } }
        return (after, rows, before.flatMap { b in after.map { max(0.2, $0.time - b.time) } })
    }

    /// 9.2: one sample, compared with the last one. nettop was asked for two a
    /// second apart, and spins for that second. `-n`: without it nettop waits
    /// five seconds for the names of addresses, which these columns don't
    /// show, and that was as long as AOM waited for nettop.
    nonisolated static func read() -> Reading? {
        // 7.27.1: the shared runner (SIGKILL after SIGTERM, bounded output);
        // the hand-rolled call sent SIGTERM only and read without a limit.
        let began = Date()
        let result = AOMProcessRunner.run("/usr/bin/nettop", ["-P", "-L", "1", "-n", "-J", "bytes_in,bytes_out", "-x"],
                                          timeout: 5, outputLimit: 4 << 20)
        guard result.succeeded, !result.stdoutIncomplete, let counters = Self.counters(result.stdoutText) else { return nil }
        let at = Date(), uptime = ProcessInfo.processInfo.systemUptime
        let identities = counters.keys.reduce(into: [Int: UInt64]()) { found, pid in
            guard let value = Int32(exactly: pid), let start = PaletteProcesses.bsd(value)?.started,
                  Double(start) / 1_000_000 <= began.timeIntervalSince1970 else { return }
            found[pid] = start
        }
        return Reading(counters: counters, time: uptime, identities: identities, at: at)
    }

    /// Pure: a CSV sample ("name.pid,bytes_in,bytes_out,") after its
    /// ",bytes_in,bytes_out," header; the last one when there are several.
    nonisolated static func counters(_ text: String) -> Counters? {
        var counters: Counters?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let fields = NettopCSV.fields(line), let first = fields.first else { counters = nil; continue }
            if first.isEmpty {
                counters = fields.count >= 3 && fields[1] == "bytes_in" && fields[2] == "bytes_out"
                    && fields.dropFirst(3).allSatisfy(\.isEmpty) ? [:] : nil
                continue
            }
            guard counters != nil, fields.count >= 3, fields.dropFirst(3).allSatisfy(\.isEmpty),
                  let process = NettopCSV.process(first), counters?[process.pid] == nil,
                  let received = UInt64(fields[1]), let sent = UInt64(fields[2]) else {
                counters = nil; continue
            }
            counters?[process.pid] = (process.name, Double(received), Double(sent))
        }
        return counters
    }

    /// Pure: bytes per second between two readings, busiest first. A process
    /// that is new, or whose PID went to another one, counts from now.
    nonisolated static func rows(from before: Reading, to after: Reading) -> [Row] {
        let seconds = max(0.2, after.time - before.time)
        return after.counters.map { pid, now in
            let start = after.identities?[pid]
            let sameIdentity = before.identities == nil && after.identities == nil
                || (start != nil && before.identities?[pid] == start)
            let then = sameIdentity ? (before.counters[pid].flatMap { $0.name == now.name ? $0 : nil } ?? now) : now
            return Row(name: now.name, pid: pid, received: max(0, now.received - then.received) / seconds,
                       sent: max(0, now.sent - then.sent) / seconds, started: start)
        }
        .sorted { $0.total > $1.total }
    }
}
