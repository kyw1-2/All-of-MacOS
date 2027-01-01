import Combine
import Foundation

/// The status item owns the clock. Opening another settings pane never
/// starts sampling and ordinary icon redraws don't shorten the interval.
@MainActor
final class StatsReadout: ObservableObject {
    typealias Pin = AOMMenuBarStatus.Pinned
    typealias Counters = [String: (received: UInt32, sent: UInt32)]

    /// Individual rows come from the same sample as the compact status
    /// item, never from a second monitor or a parsed display string.
    struct Reading: Equatable, Identifiable {
        enum Metric: String, Hashable {
            case cpu, memory, download, upload

            var title: String {
                switch self {
                case .cpu: "CPU usage"
                case .memory: "Memory usage"
                case .download: "Download"
                case .upload: "Upload"
                }
            }

            var symbol: String {
                switch self {
                case .cpu: "cpu"
                case .memory: "memorychip"
                case .download: "arrow.down"
                case .upload: "arrow.up"
                }
            }
        }

        let id: Metric
        let value: String
    }

    struct Value: Equatable {
        let text: String
        let spoken: String
        let readings: [Reading]
    }

    static let shared = StatsReadout()
    @Published private(set) var value: Value?
    @Published private(set) var waiting = false
    private var pin = Pin.none
    private var ticks: SystemStatus.CPUTicks?
    private var counters: Counters = [:]
    private var last: Date?

    /// A change starts a new interval, even between two fast readings.
    @discardableResult
    func configure(_ choice: Pin) -> Bool {
        let next: Pin = choice.isStat ? choice : .none
        guard next != pin else { return false }
        pin = next
        ticks = nil
        counters = [:]
        last = nil
        value = nil
        waiting = false
        refresh()
        return true
    }

    func refresh() {
        guard pin.isStat else { return }
        let now = Date()
        let elapsed = last.map { now.timeIntervalSince($0) }
        last = now
        let continuous = elapsed.map { (0.1...Self.longest).contains($0) } ?? false
        let needsBaseline = !continuous && pin != .memory
        if waiting != needsBaseline { waiting = needsBaseline }
        if pin == .network {
            let current = Self.links(NetworkThroughput.interfaceCounters())
            defer { counters = current }
            let next = continuous ? Self.network(from: counters, to: current, elapsed: elapsed ?? 0) : nil
            if value != next { value = next }
            return
        }

        var cpu: Double?
        if pin != .memory {
            let current = SystemStatus.cpuTicks()
            if continuous, let ticks, let current {
                cpu = SystemStatus.cpuUsage(from: ticks, to: current)
            }
            ticks = current
        }
        let next = Self.usage(pin, cpu: cpu, memory: pin == .cpu ? nil : SystemStatus.memory())
        if value != next { value = next }
    }

    /// Readings further apart than this tell of no share between them: the Mac
    /// slept, or nobody asked. Three of the slowest pace.
    static let longest: TimeInterval = 30

    /// 9.10: macOS draws the whole status item again, twice, for each new
    /// title: most of what AOM used at rest went into a percentage that
    /// moved by a point. One that moved by less than three waits, ten
    /// seconds at most; the panel and Settings follow every reading.
    static func isWorthDrawing(_ next: Value?, over shown: Value?, held: Int, every: TimeInterval = 2) -> Bool {
        guard next != shown else { return false }
        guard TimeInterval(held + 1) * every < 10, let next, let shown, next.readings.map(\.id) == shown.readings.map(\.id) else { return true }
        return zip(next.readings, shown.readings).contains { new, old in
            guard new.value.hasSuffix("%"), let now = Int(new.value.dropLast()), let then = Int(old.value.dropLast()) else {
                return new.value != old.value
            }
            return abs(now - then) >= 3
        }
    }

    static func usage(_ pin: Pin, cpu: Double?, memory: SystemStatus.Memory?) -> Value? {
        var readings: [Reading] = []
        var parts: [String] = []
        if pin == .cpu || pin == .cpuAndMemory {
            guard let cpu, (0...100).contains(cpu) else { return nil }
            let value = "\(Int(cpu.rounded()))%"
            parts.append("CPU " + value)
            readings.append(.init(id: .cpu, value: value))
        }
        if pin == .memory || pin == .cpuAndMemory {
            guard let memory, memory.total > 0, memory.used > 0 else { return nil }
            let percent = min(100, Double(memory.used) / Double(memory.total) * 100)
            let value = "\(Int(percent.rounded()))%"
            parts.append("RAM " + value)
            readings.append(.init(id: .memory, value: value))
        }
        guard !parts.isEmpty else { return nil }
        return Value(text: parts.joined(separator: " "), spoken: parts.joined(separator: ", "), readings: readings)
    }

    /// The en family includes Wi-Fi, Ethernet and USB adapters. Prefer
    /// those link counters to adding VPN tunnels to their underlying links.
    /// This is an aggregate (including LAN traffic), not a default route
    /// lookup. Without an en link the fallback can include virtual traffic.
    static func links(_ raw: Counters) -> Counters {
        let adapters = raw.filter { $0.key.hasPrefix("en") && Int($0.key.dropFirst(2)) != nil }
        return adapters.isEmpty ? raw : adapters
    }

    static func network(from old: Counters, to new: Counters, elapsed: Double) -> Value? {
        guard (0.1...longest).contains(elapsed), !old.isEmpty, old.keys == new.keys else { return nil }
        // A reset needs another baseline. Keep genuine 32-bit wraps.
        func valid(_ before: UInt32, _ after: UInt32) -> Bool {
            after >= before || (before > UInt32.max / 4 * 3 && after < UInt32.max / 4)
        }
        for (name, now) in new {
            guard let then = old[name], valid(then.received, now.received), valid(then.sent, now.sent) else { return nil }
        }
        let bytes = NetworkThroughput.delta(previous: old, current: new)
        func rate(_ count: UInt64) -> String {
            let speed = Double(count) / elapsed
            if speed == 0 { return "0 B/s" }
            if speed < 1 { return "<1 B/s" }
            for (scale, unit) in [(1e9, "GB"), (1e6, "MB"), (1e3, "KB")] where speed >= scale {
                let amount = speed / scale
                return String(format: amount < 10 ? "%.1f" : "%.0f", amount) + " " + unit + "/s"
            }
            return "\(Int(speed.rounded())) B/s"
        }
        let down = rate(bytes.received), up = rate(bytes.sent)
        let scope = new.keys.sorted().joined(separator: ", ")
        return Value(text: "↓\(down) ↑\(up)", spoken: "Download \(down), upload \(up) across \(scope)",
                     readings: [.init(id: .download, value: down), .init(id: .upload, value: up)])
    }
}
