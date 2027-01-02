import AOMCore
import AppKit
import Darwin

/// 7.4 (Stats, iStat Menus): watches memory pressure and swap and posts one
/// notification when either crosses its line, naming the apps that use the
/// most (helpers counted with their app). The same kind of alert waits 30
/// minutes before it is posted again. 9.2 (re-review 12-25): macOS tells of
/// pressure at once; both were asked for every 30 s. Swap, which grows
/// slowly, and pressure that stays are looked at every two minutes.
@MainActor
final class MemoryWatch {
    static let shared = MemoryWatch()

    static let swapLimitKey = "AOMMemoryWatch.swapGB"
    static var swapLimitGB: Double {
        get { normalizedSwapLimit(UserDefaults.standard.object(forKey: swapLimitKey) as? Double) }
        set { UserDefaults.standard.set(normalizedSwapLimit(newValue), forKey: swapLimitKey) }
    }

    // Stored or pre-existing defaults need the same validation as a new
    // setting. An unchecked negative/nonfinite value traps on UInt64 conversion.
    nonisolated static func normalizedSwapLimit(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return 8 }
        return min(256, max(1, value))
    }

    nonisolated static func swapLimitBytes(_ value: Double?) -> UInt64 {
        UInt64(normalizedSwapLimit(value) * 1_073_741_824)
    }

    enum Alert: Equatable { case pressure(Int), swap(UInt64) }

    private var timer: Timer?
    private var pressure: DispatchSourceMemoryPressure?
    private var lastPosted: [String: Date] = [:]
    private var checking = false

    func start() {
        guard timer == nil else { return }
        let timer = Timer(fire: Date().addingTimeInterval(30), interval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 20
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.check() } }
        pressure.activate()
        self.pressure = pressure
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pressure?.cancel()
        pressure = nil
        generation += 1
    }

    /// 7.6 (Codex MW01): a check that finishes after Stop posts nothing.
    private var generation = 0

    /// Pure: what to alert about. Pressure 2 is Warning, 4 Critical.
    nonisolated static func alerts(pressureLevel: Int?, swapUsed: UInt64?, swapLimit: UInt64) -> [Alert] {
        var out: [Alert] = []
        if let level = pressureLevel, level == 2 || level == 4 { out.append(.pressure(level)) }
        if let swap = swapUsed, swap >= swapLimit { out.append(.swap(swap)) }
        return out
    }

    /// Pure: an alert of the same kind posts again only after `interval`.
    nonisolated static func shouldPost(_ key: String, now: Date, last: [String: Date], interval: TimeInterval = 1_800) -> Bool {
        guard let previous = last[key] else { return true }
        return now.timeIntervalSince(previous) >= interval
    }

    private func check() {
        guard timer != nil, !checking else { return }
        // Which kinds may post now is decided first. A quiet period needs no hardware reads.
        let now = Date()
        let mayPost = (pressure: Self.shouldPost("pressure", now: now, last: lastPosted), swap: Self.shouldPost("swap", now: now, last: lastPosted))
        guard mayPost.pressure || mayPost.swap else { return }
        checking = true
        let limit = Self.swapLimitBytes(Self.swapLimitGB)
        let generation = generation
        Task.detached(priority: .utility) {
            // Notifications need the pressure level, not the complete VM
            // counters, page size and physical memory that the strip needs.
            let pressureLevel = mayPost.pressure ? SystemStatus.sysctlInt("kern.memorystatus_vm_pressure_level") : nil
            let swap = mayPost.swap ? Self.swapUsed() : nil
            let alerts = Self.alerts(pressureLevel: pressureLevel, swapUsed: swap, swapLimit: limit).filter {
                switch $0 { case .pressure: return mayPost.pressure; case .swap: return mayPost.swap }
            }
            let top = alerts.isEmpty ? [] : Self.topApps(3)
            // The process-footprint pass may take time. Reobserve only the
            // alert kinds found above; don't publish a recovered pressure or
            // swap episode from before that pass.
            let hadPressure = alerts.contains { if case .pressure = $0 { return true }; return false }
            let hadSwap = alerts.contains { if case .swap = $0 { return true }; return false }
            let current = Self.alerts(pressureLevel: hadPressure ? SystemStatus.sysctlInt("kern.memorystatus_vm_pressure_level") : nil,
                                      swapUsed: hadSwap ? Self.swapUsed() : nil, swapLimit: limit)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.checking = false
                guard generation == self.generation, self.timer != nil else { return }
                self.post(current, top: top)
            }
        }
    }

    private func post(_ alerts: [Alert], top: [(name: String, bytes: UInt64)]) {
        let now = Date()
        let due = alerts.filter {
            switch $0 {
            case .pressure: return Self.shouldPost("pressure", now: now, last: lastPosted)
            case .swap(let bytes):
                return bytes >= Self.swapLimitBytes(Self.swapLimitGB) && Self.shouldPost("swap", now: now, last: lastPosted)
            }
        }
        guard !due.isEmpty else { return }
        var lines: [String] = []
        for alert in due {
            switch alert {
            case .pressure(let level):
                lastPosted["pressure"] = now
                lines.append("Memory pressure: \(level == 4 ? "Critical" : "Warning")")
            case .swap(let bytes):
                lastPosted["swap"] = now
                lines.append("Swap used: \(SystemStatus.memorySize(bytes))")
            }
        }
        if !top.isEmpty {
            lines.append("Using most: " + top.map { "\($0.name) \(SystemStatus.memorySize($0.bytes))" }.joined(separator: ", "))
        }
        ExtendedActions.notify(title: "Memory Is Running Low", body: lines.joined(separator: "\n")) { _ in }
    }

    // MARK: Readings

    /// vm.swapusage's used bytes.
    nonisolated static func swapUsed() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return usage.xsu_used
    }

    /// Pure: "/Applications/Google Chrome.app/Contents/Frameworks/…/Helper" →
    /// "/Applications/Google Chrome.app" (the outermost bundle); nil outside one.
    nonisolated static func appBundle(of path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    /// Pure: what a process counts toward — its outermost app bundle (the
    /// first ".app/", so a nested helper app joins it), else its executable
    /// name ("swift-frontend", "node", "ollama").
    nonisolated static func group(of path: String) -> String {
        appBundle(of: path) ?? (path as NSString).lastPathComponent
    }

    /// The apps and tools with the largest footprint, helper processes included.
    nonisolated static func topApps(_ count: Int) -> [(name: String, bytes: UInt64)] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let listed = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.size)))
        var totals: [String: UInt64] = [:]
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(max(0, listed)) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let path = String(cString: buffer)
            guard let bytes = FocusSystemProbes.footprint(of: pid) else { continue }
            totals[group(of: path), default: 0] += bytes
        }
        return totals.sorted { $0.value > $1.value }.prefix(count).map { entry in
            guard entry.key.hasSuffix(".app") else { return (entry.key, entry.value) }
            let name = (FileManager.default.displayName(atPath: entry.key) as NSString).deletingPathExtension
            return (name, entry.value)
        }
    }
}
