import AOMCore
import Combine
import CoreWLAN
import Foundation
import IOKit
import IOKit.ps
import Darwin
import SystemConfiguration

/// The figures in the System Tools status strip (Stats / iStat Menus style).
/// Readers use public APIs only: Mach host statistics, sysctl, IOKit's
/// battery registry entry, URL volume resource values and getifaddrs.
/// Parsing and formatting are pure and unit tested.
enum SystemStatus {
    // MARK: CPU

    /// Cumulative CPU ticks (user, system, idle, nice) from HOST_CPU_LOAD_INFO.
    struct CPUTicks: Equatable, Sendable {
        var user: UInt64, system: UInt64, idle: UInt64, nice: UInt64
        var busy: UInt64 { user + system + nice }
        var total: UInt64 { busy + idle }
    }

    /// Percentage busy between two samples; nil when no time passed or the
    /// counters went backwards (they wrap at 32 bits).
    static func cpuUsage(from old: CPUTicks, to new: CPUTicks) -> Double? {
        // Individual 32-bit counters can wrap before their sum does. An
        // idle wrap mixed with a busy increase would otherwise exceed 100%.
        guard new.user >= old.user, new.system >= old.system,
              new.idle >= old.idle, new.nice >= old.nice else { return nil }
        let busy = Double(new.user - old.user) + Double(new.system - old.system) + Double(new.nice - old.nice)
        let total = busy + Double(new.idle - old.idle)
        guard total > 0 else { return nil }
        return busy / total * 100
    }

    static func cpuTicks() -> CPUTicks? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return CPUTicks(user: UInt64(ticks.0), system: UInt64(ticks.1), idle: UInt64(ticks.2), nice: UInt64(ticks.3))
    }

    // MARK: Memory

    struct Memory: Equatable, Sendable {
        let used: UInt64
        let total: UInt64
        /// kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
        let pressureLevel: Int?

        var pressure: String {
            switch pressureLevel {
            case 1: return "Normal"
            case 2: return "Warning"
            case 4: return "Critical"
            default: return "Unknown"
            }
        }
    }

    /// "Memory Used" the way Activity Monitor adds it up: app memory
    /// (anonymous minus purgeable) plus wired plus compressed.
    static func memoryUsed(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64,
                           compressedPages: UInt64, pageSize: UInt64) -> UInt64 {
        let app = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        return (app + wiredPages + compressedPages) * pageSize
    }

    static func memory() -> Memory? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }
        let used = memoryUsed(internalPages: UInt64(stats.internal_page_count), purgeablePages: UInt64(stats.purgeable_count),
                              wiredPages: UInt64(stats.wire_count), compressedPages: UInt64(stats.compressor_page_count),
                              pageSize: UInt64(pageSize))
        return Memory(used: used, total: ProcessInfo.processInfo.physicalMemory, pressureLevel: sysctlInt("kern.memorystatus_vm_pressure_level"))
    }

    static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    // MARK: Disk

    struct Disk: Equatable, Sendable { let available: Int64; let total: Int64 }

    static func startupDisk() -> Disk? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let available = values.volumeAvailableCapacityForImportantUsage,
              let total = values.volumeTotalCapacity else { return nil }
        return Disk(available: available, total: Int64(total))
    }

    // MARK: Battery

    struct Battery: Equatable, Sendable {
        /// Charge, 0–100.
        let percent: Int
        let isCharging: Bool
        let onPower: Bool
        let cycleCount: Int?
        /// Full-charge capacity against design capacity, 0–100+.
        let healthPercent: Int?
        /// Minutes, when macOS has an estimate.
        let minutesRemaining: Int?
    }

    /// Reads the AppleSmartBattery registry properties (the same dictionary
    /// `ioreg -rn AppleSmartBattery` prints). Apple silicon reports
    /// CurrentCapacity/MaxCapacity as percentages and the mAh figures under
    /// AppleRaw* (inside BatteryData on macOS 27); Intel Macs report mAh in
    /// Current/MaxCapacity.
    static func parseBattery(_ top: [String: Any]) -> Battery? {
        // macOS 27 keeps the mAh figures only inside the nested BatteryData
        // dictionary; top-level keys win when both exist.
        let nested = top["BatteryData"] as? [String: Any] ?? [:]
        let properties = nested.merging(top) { _, topLevel in topLevel }
        func int(_ key: String) -> Int? { (properties[key] as? NSNumber)?.intValue }
        func flag(_ key: String) -> Bool { (properties[key] as? NSNumber)?.boolValue ?? false }
        guard let current = int("CurrentCapacity"), let max = int("MaxCapacity"), max > 0 else { return nil }
        let percent = max == 100 ? current : Int((Double(current) / Double(max) * 100).rounded())
        let fullCharge = int("AppleRawMaxCapacity") ?? int("NominalChargeCapacity") ?? (max > 100 ? max : nil)
        var health: Int?
        if let fullCharge, let design = int("DesignCapacity"), design > 0 {
            health = Int((Double(fullCharge) / Double(design) * 100).rounded())
        }
        // 65535 means "still calculating"; 0 while on power means "none".
        var minutes = int("TimeRemaining")
        if let value = minutes, value <= 0 || value >= 65535 { minutes = nil }
        return Battery(percent: Swift.min(100, Swift.max(0, percent)), isCharging: flag("IsCharging"),
                       onPower: flag("ExternalConnected"), cycleCount: int("CycleCount"),
                       healthPercent: health, minutesRemaining: minutes)
    }

    /// nil on a Mac without a battery.
    static func battery() -> Battery? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var unmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = unmanaged?.takeRetainedValue() as? [String: Any] else { return nil }
        return parseBattery(dictionary)
    }

    // MARK: Uptime, thermal state, network address

    static func uptimeText(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86_400, hours = total % 86_400 / 3_600, minutes = total % 3_600 / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }

    /// Time since boot including sleep (what `uptime` prints); ProcessInfo's
    /// systemUptime stops while the Mac sleeps.
    static func secondsSinceBoot(now: Date = Date()) -> TimeInterval? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        let bootDate = Date(timeIntervalSince1970: TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000)
        return now.timeIntervalSince(bootDate)
    }

    struct InterfaceAddress: Equatable, Sendable { let interface: String; let address: String }

    /// The IPv4 address to show: Wi-Fi/Ethernet (en*) first, then any other
    /// up, non-loopback interface; link-local 169.254.x is skipped.
    static func preferredAddress(_ addresses: [InterfaceAddress]) -> InterfaceAddress? {
        let usable = addresses.filter { !$0.address.hasPrefix("127.") && !$0.address.hasPrefix("169.254.") }
        return usable.sorted { lhs, rhs in
            let l = lhs.interface.hasPrefix("en"), r = rhs.interface.hasPrefix("en")
            if l != r { return l }
            return lhs.interface.localizedStandardCompare(rhs.interface) == .orderedAscending
        }.first
    }

    /// 9.6.2: what the Mac is reached by: its IPv4 address, or on a network
    /// that has only the new kind, that of its own port. A tunnel's says nothing
    /// of a connection.
    static func reachedAddress() -> InterfaceAddress? {
        preferredAddress(ipv4Addresses()) ?? newAddress(addresses(AF_INET6))
    }

    static func newAddress(_ addresses: [InterfaceAddress]) -> InterfaceAddress? {
        preferredAddress(addresses.filter { $0.interface.hasPrefix("en") && !$0.address.lowercased().hasPrefix("fe80") && $0.address != "::1" })
    }

    static func ipv4Addresses() -> [InterfaceAddress] { addresses(AF_INET) }

    private static func addresses(_ family: Int32) -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var result: [InterfaceAddress] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(family),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            result.append(InterfaceAddress(interface: String(cString: entry.pointee.ifa_name), address: String(cString: host)))
        }
        return result
    }

    /// 7.36: what the address's interface is, in System Settings' words. en0
    /// is Wi-Fi on a MacBook but Ethernet on a Mac mini or a virtual Mac, so
    /// the kind comes from SystemConfiguration, never from the BSD name.
    static func networkKind(type: String?, displayName: String?) -> String? {
        if type == (kSCNetworkInterfaceTypeIEEE80211 as String) { return "Wi-Fi" }
        if type == (kSCNetworkInterfaceTypeEthernet as String) { return "Ethernet" }
        guard let displayName, !displayName.isEmpty else { return nil }
        return displayName
    }

    /// The kind of the interface named `bsdName` ("en0"), or nil when
    /// SystemConfiguration doesn't list it (a VPN tunnel, say).
    static func interfaceKind(bsdName: String) -> String? {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        guard let match = all.first(where: { SCNetworkInterfaceGetBSDName($0) as String? == bsdName }) else { return nil }
        return networkKind(type: SCNetworkInterfaceGetInterfaceType(match) as String?,
                           displayName: SCNetworkInterfaceGetLocalizedDisplayName(match) as String?)
    }

    /// The status strip's network figure once VPN and Offline are ruled out:
    /// the Wi-Fi network's name, else the interface's kind, else its name.
    static func networkLabel(ssid: String?, kind: String?, interface: String) -> String {
        if let ssid, !ssid.isEmpty { return ssid }
        if let kind, !kind.isEmpty { return kind }
        return interface
    }

    // MARK: Sizes

    /// File sizes the way Finder shows them (decimal units).
    static func size(_ bytes: Int64) -> String {
        AOMFormatters.fileSize(bytes)
    }

    /// Memory sizes the way Activity Monitor shows them (binary units).
    static func memorySize(_ bytes: UInt64) -> String {
        memoryFormatter.string(fromByteCount: Int64(clamping: bytes))
    }

    /// Built once: the This Mac strip formats on every poll.
    private static let memoryFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowedUnits = [.useGB, .useMB]
        return formatter
    }()
}

/// Samples the strip every couple of seconds while the page is on screen.
@MainActor
final class SystemStatusMonitor: ObservableObject {
    /// One reading for all small views: the panel's two pages, Today's card
    /// and Free Up Space (9.2: each read the Mac by itself).
    static let shared = SystemStatusMonitor()

    struct Snapshot: Equatable, Sendable {
        var cpuPercent: Double?
        var memory: SystemStatus.Memory?
        var disk: SystemStatus.Disk?
        var battery: SystemStatus.Battery?
        var hasBattery = true
        var uptime: TimeInterval = 0
        var thermal: ProcessInfo.ThermalState = .nominal
        var address: SystemStatus.InterfaceAddress?
        /// The Wi-Fi network name; nil without Location permission or Wi-Fi.
        var wifiSSID: String?
        /// "Wi-Fi", "Ethernet", "iPhone USB": the address's interface kind.
        var networkKind: String?
        /// 7.37 (D2): the last minute of processor readings with when each
        /// was measured, oldest first (7.32 kept bare values and drew them
        /// 2 s apart, joining readings across a hidden page or sleep).
        var cpuSamples: [CPUSample] = []
        /// When the processor's ticks were last read: the chart's "now".
        var cpuSampledAt: Date?

        /// The figures as they are shown: whole percents, minutes of uptime.
        struct Figures: Equatable {
            var numbers: [Int?]
            var pressure: Int?
            var battery: SystemStatus.Battery?
            var words: [String?]
        }
        var figures: Figures {
            func percent(_ part: UInt64, of total: UInt64) -> Int? { total > 0 ? Int((Double(part) / Double(total) * 100).rounded()) : nil }
            return Figures(numbers: [cpuPercent.map { Int($0.rounded()) }, memory.flatMap { percent($0.used, of: $0.total) },
                                     disk.map { Int($0.available / 100_000_000) }, hasBattery ? 1 : 0, Int(uptime / 60), thermal.rawValue],
                           pressure: memory?.pressureLevel, battery: battery,
                           words: [address.map { "\($0.interface) \($0.address)" }, wifiSSID, networkKind])
        }
    }

    /// One processor reading: the share of time busy between two tick reads.
    struct CPUSample: Equatable, Sendable {
        let start: Date
        let end: Date
        let percent: Double
    }

    /// Readings older than this (from the newest read) leave the history.
    nonisolated static let cpuWindow: TimeInterval = 60
    /// Two tick reads further apart than this make no reading: the interval
    /// spans a hidden page, a stalled read or sleep, and its average would
    /// draw a trend nobody measured.
    nonisolated static let cpuGap: TimeInterval = 6

    /// Pure: the reading between two tick reads, or nil across a gap.
    nonisolated static func cpuSample(from old: SystemStatus.CPUTicks, at start: Date,
                                      to new: SystemStatus.CPUTicks, at end: Date) -> CPUSample? {
        let interval = end.timeIntervalSince(start)
        guard interval > 0, interval <= cpuGap, let usage = SystemStatus.cpuUsage(from: old, to: new) else { return nil }
        return CPUSample(start: start, end: end, percent: usage)
    }

    /// Pure: `history` with `sample` appended, without readings that ended
    /// more than `window` before `now` (the newest read).
    nonisolated static func appending(_ sample: CPUSample?, to history: [CPUSample], now: Date,
                                      window: TimeInterval = cpuWindow) -> [CPUSample] {
        (history + [sample].compactMap { $0 }).filter {
            let age = now.timeIntervalSince($0.end)
            return age >= 0 && age <= window
        }
    }

    private(set) var snapshot = Snapshot()
    var cpuPercent: Double? { snapshot.cpuPercent }
    var memory: SystemStatus.Memory? { snapshot.memory }
    var disk: SystemStatus.Disk? { snapshot.disk }
    var battery: SystemStatus.Battery? { snapshot.battery }
    var uptime: TimeInterval { snapshot.uptime }
    var address: SystemStatus.InterfaceAddress? { snapshot.address }
    var wifiSSID: String? { snapshot.wifiSSID }
    var networkKind: String? { snapshot.networkKind }

    /// 9.2: told when a figure on show changes, and with the chart at each
    /// reading. The uptime and the moment of the reading are never the same
    /// twice, so every two seconds each page was laid out for the same numbers.
    func publish(_ next: Snapshot) {
        if next.figures != snapshot.figures || showsChart && next.cpuSamples != snapshot.cpuSamples { objectWillChange.send() }
        snapshot = next
    }

    private var lastTicks: SystemStatus.CPUTicks?
    private var lastTicksAt: Date?
    private var sampleCount = 0
    private var timer: Timer?
    private var screenUse: AnyCancellable?
    private var generation: UInt64 = 0
    private var samplingTask: Task<Void, Never>?
    struct Metrics: OptionSet, Sendable {
        let rawValue: UInt8
        static let cpu = Metrics(rawValue: 1)
        static let memory = Metrics(rawValue: 2)
        static let disk = Metrics(rawValue: 4)
        static let other = Metrics(rawValue: 8)
        static let all: Metrics = [.cpu, .memory, .disk, .other]
    }

    private let read: @Sendable (Snapshot, Bool, Metrics) -> Reading
    /// Whether the processor's line is on show; each reading is news to it.
    var showsChart: Bool
    private var viewers: [String: Metrics] = [:]
    private var requested: Metrics {
        // The standalone System Tools monitor is started directly.
        viewers.isEmpty ? .all : viewers.values.reduce(into: Metrics()) { $0.formUnion($1) }
    }

    struct Reading: Sendable {
        var snapshot: Snapshot
        let ticks: SystemStatus.CPUTicks?
        /// When `ticks` were read (7.37, D2).
        var readAt = Date()
    }

    init(showsChart: Bool = false, scopedRead: @escaping @Sendable (Snapshot, Bool, Metrics) -> Reading = { previous, slow, metrics in
        SystemStatusMonitor.readSystem(previous, slow, metrics: metrics)
    }) {
        self.showsChart = showsChart
        self.read = scopedRead
    }

    convenience init(showsChart: Bool = false, read: @escaping @Sendable (Snapshot, Bool) -> Reading) {
        self.init(showsChart: showsChart, scopedRead: { previous, slow, _ in read(previous, slow) })
    }

    /// One more view shows the figures, or one less; the last to go ends the
    /// readings.
    func follow(_ viewer: String, _ follows: Bool, metrics: Metrics = .all) {
        let before = requested
        if follows { viewers[viewer] = metrics } else { viewers.removeValue(forKey: viewer) }
        guard !viewers.isEmpty else { stop(); return }
        guard timer != nil else { start(); return }
        let after = requested
        guard before != after else { return }
        // A narrow read already in flight cannot satisfy a newly visible
        // chart (or replace the newer reading after the chart was closed).
        generation &+= 1
        sampleCount = 0
        if before.contains(.cpu) != after.contains(.cpu) { resetCPU() }
        setTimer()
        sample()
    }

    /// Whether the readings repeat.
    var isReading: Bool { timer != nil }

    func start() { start(following: .shared) }

    func start(following screen: AOMScreenUse) {
        guard screenUse == nil else { return }
        screenUse = screen.$isInUse.sink { [weak self] active in
            guard let self else { return }
            if active {
                self.sample()
                self.setTimer()
            } else {
                self.pause()
            }
        }
    }

    private func setTimer() {
        // Disk space used to be refreshed only on every fifth two-second read.
        let interval: TimeInterval = requested == .disk ? 10 : 2
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.timer != nil else { return }
                self.sample()
            }
        }
        timer?.tolerance = 0.2
    }

    deinit { timer?.invalidate() }

    func stop() {
        screenUse = nil
        pause()
    }

    private func pause() {
        timer?.invalidate()
        timer = nil
        generation &+= 1
        sampleCount = 0
        resetCPU()
    }

    private func resetCPU() {
        lastTicks = nil
        lastTicksAt = nil
        // 7.37 (D2): no figure outlives its measuring; the readings stay
        // with their times, and the next ones start a new run of the line.
        if snapshot.cpuPercent != nil {
            var next = snapshot
            next.cpuPercent = nil
            publish(next)
        }
    }

    /// At most one blocking read is in flight. Stop/reopen invalidates its
    /// result without starting overlapping disk or network requests.
    func refreshReadings() {
        guard isReading else { return }
        // A fast pass already reading cannot satisfy "Check Again", because
        // it may skip all slow fields and advance the slow-field counter.
        // Retire its result and coalesce into a new complete sample.
        generation &+= 1
        sampleCount = 0
        sample()
    }

    @discardableResult
    func sample() -> Task<Void, Never> {
        if let samplingTask { return samplingTask }
        let requestedGeneration = generation
        let previous = snapshot
        let metrics = requested
        let includeSlow = sampleCount == 0 || metrics == .disk
        let read = self.read
        let task = Task { [weak self] in
            let reading = await Task.detached(priority: .utility) {
                read(previous, includeSlow, metrics)
            }.value
            guard let self else { return }
            self.samplingTask = nil
            guard self.generation == requestedGeneration else {
                if self.timer != nil { self.sample() }
                return
            }
            var next = reading.snapshot
            next.cpuSamples = self.snapshot.cpuSamples
            if let ticks = reading.ticks {
                let sample = self.lastTicks.flatMap { old in
                    self.lastTicksAt.flatMap { Self.cpuSample(from: old, at: $0, to: ticks, at: reading.readAt) }
                }
                // Across a gap the figure waits for the next reading.
                next.cpuPercent = sample?.percent
                next.cpuSamples = Self.appending(sample, to: next.cpuSamples, now: reading.readAt)
                next.cpuSampledAt = reading.readAt
                self.lastTicks = ticks
                self.lastTicksAt = reading.readAt
            } else if metrics.contains(.cpu) {
                // A failed host statistics read is unknown, not the last
                // displayed percentage. Do not join the next chart interval
                // across the failed observation.
                next.cpuPercent = nil
                next.cpuSampledAt = reading.readAt
                next.cpuSamples = Self.appending(nil, to: next.cpuSamples, now: reading.readAt)
                self.lastTicks = nil
                self.lastTicksAt = nil
            }
            self.sampleCount = (self.sampleCount + 1) % 5
            self.publish(next)
        }
        samplingTask = task
        return task
    }

    nonisolated static func readSystem(_ previous: Snapshot, _ includeSlow: Bool, metrics: Metrics = .all) -> Reading {
        let interval = AOMPerformance.begin("SystemStatus.sample")
        defer { AOMPerformance.end("SystemStatus.sample", interval) }
        var next = previous
        let ticks = metrics.contains(.cpu) ? SystemStatus.cpuTicks() : nil
        let readAt = Date()
        if metrics.contains(.memory) { next.memory = SystemStatus.memory() }
        if metrics.contains(.other) {
            next.uptime = SystemStatus.secondsSinceBoot() ?? ProcessInfo.processInfo.systemUptime
            next.thermal = ProcessInfo.processInfo.thermalState
        }
        if includeSlow, metrics.contains(.disk) { next.disk = SystemStatus.startupDisk() }
        if includeSlow, metrics.contains(.other) {
            next.battery = SystemStatus.battery()
            next.hasBattery = next.battery != nil
            next.address = SystemStatus.reachedAddress()
            next.wifiSSID = CWWiFiClient.shared().interface()?.ssid()
            next.networkKind = next.address.flatMap { SystemStatus.interfaceKind(bsdName: $0.interface) }
        }
        return Reading(snapshot: next, ticks: ticks, readAt: readAt)
    }
}
