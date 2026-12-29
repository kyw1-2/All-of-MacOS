import AOMCore
import AppKit
import Network

/// 7.25 (DeepSeek 2026-11-28 §5.5, TripMode) — monitor-only form.
///
/// TripMode blocks apps per connection with a NetworkExtension content
/// filter. macOS loads such a system extension only from an app signed with
/// an Apple Developer ID that carries the Network Extension entitlement; AOM
/// is signed with its own certificate, so it can't filter traffic. What it
/// can do: notice a costly connection (an iPhone hotspot or tethering —
/// macOS marks the path "expensive"; Low Data Mode marks it "constrained"),
/// quit the apps you list while you are on it and open them again after,
/// and count what this Mac sends and receives there against a daily budget.
enum HotspotSaverLogic {
    enum Transition: Equatable { case none, joined, left }

    /// Pure: a costly connection starting or ending.
    static func transition(wasCostly: Bool, isCostly: Bool) -> Transition {
        switch (wasCostly, isCostly) {
        case (false, true): return .joined
        case (true, false): return .left
        default: return .none
        }
    }

    /// The most a reading 10 s after the last can plausibly add (well over
    /// any hotspot's speed).
    static let maxStep: UInt64 = 512 * 1_000_000

    /// Pure: bytes between two readings of a 32-bit interface counter. A
    /// smaller reading is a wrap only when the last one was near the top;
    /// otherwise the counter restarted (the hotspot reconnected) and only
    /// the new count is added — not ~4 GB of phantom use.
    static func delta(previous: UInt64, current: UInt64, width: UInt64 = 1 << 32) -> UInt64 {
        if current >= previous { return min(current - previous, maxStep) }
        let wrapped = (width - previous) + current
        return wrapped <= maxStep ? wrapped : min(current, maxStep)
    }

    /// Pure: the usage by day with `added` bytes on `day`, nil when there is
    /// nothing to keep. A new day drops what is older than `oldest`. 9.2
    /// (re-review 12-19): the same numbers were written every ten seconds.
    static func usage(_ usage: [String: UInt64], adding added: UInt64, on day: String, oldest: @autoclosure () -> String) -> [String: UInt64]? {
        guard let before = usage[day] else {
            let oldest = oldest()
            var next = usage.filter { $0.key >= oldest }
            next[day] = added
            return next
        }
        guard added > 0 else { return nil }
        var next = usage
        next[day] = before + added
        return next
    }

    /// Pure (7.28): whether a launched app is one to keep closed. AOM itself never is.
    static func keepsClosed(_ bundleID: String, listed: [String], own: String? = Bundle.main.bundleIdentifier) -> Bool {
        bundleID != own && listed.contains(bundleID)
    }

    /// Pure: the budget levels (0.8, 1.0) crossed going from `before` to `after` bytes.
    static func crossed(before: UInt64, after: UInt64, budget: UInt64) -> [Double] {
        guard budget > 0 else { return [] }
        return [0.8, 1.0].filter { level in
            let mark = UInt64(Double(budget) * level)
            return before < mark && after >= mark
        }
    }
}

@MainActor
final class HotspotSaver: ObservableObject {
    static let shared = HotspotSaver()

    enum Key {
        static let enabled = "AOMHotspotSaverEnabled"
        static let apps = "AOMHotspotSaverApps"
        static let reopen = "AOMHotspotSaverReopen"
        static let budgetMB = "AOMHotspotSaverBudgetMB"
        static let usage = "AOMHotspotSaverUsage"   // ["yyyy-MM-dd": bytes]
        /// 7.28 (TripMode's "keep blocked"): a listed app opened while on
        /// the hotspot is quit again.
        static let keepClosed = "AOMHotspotSaverKeepClosed"
    }

    @Published var isPresented = false
    @Published private(set) var isCostly = false
    @Published private(set) var isConstrained = false
    @Published private(set) var interfaceName: String?
    /// Apps quit for the current costly connection, to open again after.
    @Published private(set) var paused: [String] = []
    @Published private(set) var todayBytes: UInt64 = 0

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Key.enabled) }
    var apps: [String] {
        get { UserDefaults.standard.stringArray(forKey: Key.apps) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Key.apps); objectWillChange.send() }
    }
    var reopens: Bool { UserDefaults.standard.object(forKey: Key.reopen) as? Bool ?? true }
    var budgetBytes: UInt64 { UInt64(max(0, UserDefaults.standard.double(forKey: Key.budgetMB)) * 1_000_000) }

    private var monitor: NWPathMonitor?
    private var launchObserver: NSObjectProtocol?
    var keepsClosed: Bool { UserDefaults.standard.bool(forKey: Key.keepClosed) }
    private var counterTimer: Timer?
    private var lastCounter: (received: UInt64, sent: UInt64)?

    func present() {
        // 9.3.1: after midnight it still showed the day before.
        todayBytes = usage()[Self.dayKey()] ?? 0
        isPresented = true
    }

    func refresh() {
        guard isEnabled else {
            monitor?.cancel(); monitor = nil
            counterTimer?.invalidate(); counterTimer = nil
            lastCounter = nil
            // Turned off on a hotspot: the apps it quit come back now.
            watchLaunches(false)
            if isCostly { isCostly = false; resumeApps() }
            return
        }
        todayBytes = usage()[Self.dayKey()] ?? 0
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        let deliver = bind(monitor)
        monitor.pathUpdateHandler = { path in
            let costly = path.status == .satisfied && path.isExpensive
            let constrained = path.isConstrained
            let name = path.availableInterfaces.first?.name
            DispatchQueue.main.async {
                deliver(costly, constrained, name)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.kyw.allofmacos.hotspot-saver", qos: .utility))
    }

    /// Cancellation cannot withdraw a path already enqueued on main. Only
    /// the monitor that owns this subscription may pause or resume apps.
    func bind(_ source: NWPathMonitor) -> @MainActor @Sendable (Bool, Bool, String?) -> Void {
        monitor?.cancel()
        monitor = source
        return { [weak self, weak source] costly, constrained, name in
            guard let self, let source, self.monitor === source else { return }
            self.pathChanged(costly: costly, constrained: constrained, interface: name)
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Key.enabled)
        refresh()
        objectWillChange.send()
    }

    private func pathChanged(costly: Bool, constrained: Bool, interface: String?) {
        // 9.3.1: one that was on its way when this was turned off quit the apps.
        guard monitor != nil else { return }
        let transition = HotspotSaverLogic.transition(wasCostly: isCostly, isCostly: costly)
        // 7.27: the last stretch is counted while the hotspot's state and
        // interface are still current; count() returned at once once
        // `isCostly` had been set to false, dropping the final seconds.
        // 9.2 (re-review 12-19): another interface counts from its own number,
        // which was taken for bytes sent since the last look.
        let moves = isCostly && costly && interface != interfaceName
        if case .left = transition { stopCounting() } else if moves { count() }
        isCostly = costly
        isConstrained = constrained
        interfaceName = interface
        if moves { lastCounter = interface.flatMap(Self.counter) }
        switch transition {
        case .joined:
            pauseApps()
            startCounting()
            watchLaunches(true)
        case .left:
            watchLaunches(false)
            resumeApps()
        case .none:
            break
        }
    }

    /// 7.28: while on the hotspot, a listed app that opens is quit again.
    private func watchLaunches(_ on: Bool) {
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
        guard on else { return }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { HotspotSaver.shared.launched(app) }
        }
    }

    private func launched(_ app: NSRunningApplication?) {
        guard isCostly, keepsClosed, let app, let bundleID = app.bundleIdentifier,
              HotspotSaverLogic.keepsClosed(bundleID, listed: apps) else { return }
        guard app.askToQuit() else { return }
        if !paused.contains(bundleID) { paused.append(bundleID) }
        // 9.3.1: `.explicit`, here and below: as completions, which the default
        // feedback leaves out, neither this nor the budget's two warnings showed.
        GestureHUD.shared.show(title: "Kept closed on the hotspot", detail: Self.name(bundleID) ?? bundleID, icon: "personalhotspot", kind: .explicit)
    }

    private func pauseApps() {
        let running = NSWorkspace.shared.runningApplications
        var quit: [String] = []
        for bundleID in apps {
            for app in running where app.bundleIdentifier == bundleID && !app.isTerminated {
                // 7.27: once per app, however many processes it has.
                if app.askToQuit(), !quit.contains(bundleID) { quit.append(bundleID) }
            }
        }
        paused = quit
        let names = quit.compactMap(Self.name).joined(separator: ", ")
        GestureHUD.shared.show(title: "On a hotspot", detail: quit.isEmpty ? "Counting data against your budget" : "Quit to save data: \(names)",
                               icon: "personalhotspot", kind: quit.isEmpty ? .completed : .explicit)
    }

    private func resumeApps() {
        defer { paused = [] }
        guard reopens else { return }
        var opened: [String] = []
        for bundleID in paused {
            // One that stayed (it asked to save, say) would only be hidden.
            guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).allSatisfy(\.isTerminated),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            opened.append(bundleID)
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.hides = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
        if !opened.isEmpty {
            GestureHUD.shared.show(title: "Off the hotspot", detail: "Opened again: \(opened.compactMap(Self.name).joined(separator: ", "))",
                                   icon: "wifi", kind: .completed)
        }
    }

    // MARK: Data budget

    private func startCounting() {
        lastCounter = interfaceName.flatMap(Self.counter)
        guard counterTimer == nil else { return }
        let timer = Timer(timeInterval: 10, repeats: true) { _ in MainActor.assumeIsolated { HotspotSaver.shared.count() } }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        counterTimer = timer
    }

    private func stopCounting() {
        count()
        counterTimer?.invalidate(); counterTimer = nil
        lastCounter = nil
    }

    private func count() {
        guard isCostly, let name = interfaceName, let current = Self.counter(name) else { return }
        defer { lastCounter = current }
        guard let previous = lastCounter else { return }
        // Each 32-bit counter wraps on its own.
        let added = HotspotSaverLogic.delta(previous: previous.received, current: current.received)
            + HotspotSaverLogic.delta(previous: previous.sent, current: current.sent)
        let day = Self.dayKey(), kept = usage()
        guard let next = HotspotSaverLogic.usage(kept, adding: added, on: day, oldest: Self.dayKey(daysAgo: 30)) else { return }
        let before = kept[day] ?? 0, after = next[day] ?? 0
        UserDefaults.standard.set(next.mapValues { NSNumber(value: $0) }, forKey: Key.usage)
        todayBytes = after
        for level in HotspotSaverLogic.crossed(before: before, after: after, budget: budgetBytes) {
            let used = ByteCountFormatter.string(fromByteCount: Int64(after), countStyle: .file)
            GestureHUD.shared.show(title: level >= 1 ? "Hotspot budget used up" : "80 % of the hotspot budget",
                                   detail: "\(used) today on hotspots", icon: "exclamationmark.triangle.fill", kind: .explicit)
        }
    }

    func usage() -> [String: UInt64] {
        (UserDefaults.standard.dictionary(forKey: Key.usage) ?? [:]).compactMapValues { ($0 as? NSNumber)?.uint64Value }
    }

    /// Bytes received and sent on an interface so far (32-bit counters, they wrap).
    static func counter(_ name: String) -> (received: UInt64, sent: UInt64)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = pointer {
            defer { pointer = entry.pointee.ifa_next }
            guard String(cString: entry.pointee.ifa_name) == name, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_LINK), let data = entry.pointee.ifa_data else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            return (UInt64(stats.ifi_ibytes), UInt64(stats.ifi_obytes))
        }
        return nil
    }

    static func dayKey(daysAgo: Int = 0) -> String {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
        return TimeTracker.dayKey(date)
    }

    static func name(_ bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(name(of:))
    }

    nonisolated static func name(of app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }
}
