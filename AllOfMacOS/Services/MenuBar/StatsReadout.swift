import Combine
import Foundation

/// The status item owns the clock. Opening another settings pane never
/// starts sampling and ordinary icon redraws don't shorten the interval.
@MainActor
final class StatsReadout: ObservableObject {
    typealias Pin = AOMMenuBarStatus.Pinned
    typealias Counters = [String: (received: UInt32, sent: UInt32)]

    struct Value: Equatable {
        let text: String
        let spoken: String
    }

    static let shared = StatsReadout()
    @Published private(set) var value: Value?
    @Published private(set) var waiting = false
    private var pin = Pin.none
    private var ticks: SystemStatus.CPUTicks?
    private var counters: Counters = [:]
    private var last: Date?

    func configure(_ choice: Pin) {
        let next: Pin = choice.isStat ? choice : .none
        guard next != pin else { return }
        pin = next
        ticks = nil
        counters = [:]
        last = nil
        value = nil
        waiting = false
        refresh()
    }

    func refresh() {
        guard pin.isStat else { return }
        let now = Date()
        let elapsed = last.map { now.timeIntervalSince($0) }
        last = now
        let continuous = elapsed.map { (0.1...6).contains($0) } ?? false
        waiting = !continuous && pin != .memory
        if pin == .network {
            let current = NetworkThroughput.interfaceCounters()
            defer { counters = current }
            value = continuous ? Self.network(from: counters, to: current, elapsed: elapsed ?? 0) : nil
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
        value = Self.usage(pin, cpu: cpu, memory: pin == .cpu ? nil : SystemStatus.memory())
    }

    static func usage(_ pin: Pin, cpu: Double?, memory: SystemStatus.Memory?) -> Value? {
        var parts: [String] = []
        if pin == .cpu || pin == .cpuAndMemory {
            guard let cpu, (0...100).contains(cpu) else { return nil }
            parts.append("CPU \(Int(cpu.rounded()))%")
        }
        if pin == .memory || pin == .cpuAndMemory {
            guard let memory, memory.total > 0, memory.used > 0 else { return nil }
            let percent = min(100, Double(memory.used) / Double(memory.total) * 100)
            parts.append("RAM \(Int(percent.rounded()))%")
        }
        guard !parts.isEmpty else { return nil }
        return Value(text: parts.joined(separator: " "), spoken: parts.joined(separator: ", "))
    }

    static func network(from old: Counters, to new: Counters, elapsed: Double) -> Value? {
        guard (0.1...6).contains(elapsed), !old.isEmpty, old.keys == new.keys else { return nil }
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
        return Value(text: "↓\(down) ↑\(up)", spoken: "Download \(down), upload \(up)")
    }
}
