import AOMCore
import AppKit
import Combine
import IOKit.ps
import ServiceManagement

/// The view owns sampling demand. The helper lease runs only while a policy is
/// active. All IOKit and PowerUI work stays off the main/UI queue.
final class HardwareCareModel: ObservableObject {
    static let shared = HardwareCareModel()
    @Published private(set) var sample = HardwareSample()
    @Published private(set) var battery: BatteryCareMode = .off
    @Published private(set) var fan: FanPreset = .auto
    @Published private(set) var nativeStatus = "Checking native charge limit…"
    @Published private(set) var helperStatus = ""
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    @Published private(set) var helperReady = false
    /// False in a build without the helper: nothing can enable it.
    @Published private(set) var helperBundled = true
    /// 6.10 (AlDente-style controls on macOS 27 firmware).
    @Published private(set) var power: BatteryTelemetry?
    /// The native macOS limit, nil when off; `nativeAvailable` once probed.
    @Published private(set) var nativeLimit: Int?
    @Published private(set) var nativeAvailable = false
    @Published private(set) var pendingNativeLimit: String?
    /// The last limit macOS didn't take, until the next one is asked for (9.0-t).
    @Published private(set) var refusedNativeLimit: String?
    /// Discharging to this level through the helper (adapter cut).
    @Published private(set) var dischargeTarget: Int?
    /// Topping up to 100 %; the limit to put back afterwards.
    @Published private(set) var topUpRestore: Int? = {
        let saved = UserDefaults.standard.integer(forKey: HardwareCareModel.topUpKey)
        return (80...100).contains(saved) ? saved : nil
    }()
    /// The running helper is older than this AOM (it refused a new policy).
    @Published private(set) var helperOutdated = false
    static let fanCurveKey = "AOMFanCurve"
    static var savedFanCurve: FanCurve {
        guard let curve = UserDefaults.standard.decoded(FanCurve.self, forKey: fanCurveKey), curve.isValid else { return .standard }
        return curve
    }

    /// Told each reading with what it holds.
    var onRead: ((HardwareSample, BatteryTelemetry?, Part) -> Void)?
    static let topUpKey = "AOMBatteryTopUpRestore"

    private let worker = DispatchQueue(label: "com.kyw.allofmacos.hardware.read", qos: .utility)
    private let reader = HardwareReader()
    private var native: NativeChargeLimit?
    private var nativeChecked = false
    private var helperBattery: BatteryCareMode = .off
    private var connection: NSXPCConnection?
    private var sampling: Timer?
    private var screenUse: AnyCancellable?
    private var screenInUse = true
    private var lease: Timer?
    private var demand = 0
    private var samplingInFlight = false
    private var reading: Part = []
    private var asked: Part = []
    private var generation = 0
    private var timeout: DispatchWorkItem?
    /// Who asked for the helper's change under way. 9.3.1: one the helper never
    /// answered, or that lost its connection, told nobody.
    private var waiting: ((Bool) -> Void)?
    private var terminating = false
    /// 7.1: while a Top Up or a Discharge is running, power-source changes
    /// sample the battery even with no battery view open (the 8 s sampler
    /// runs only while one is). Before, closing the window left Top Up's
    /// limit off for good and a Discharge cycling at its target.
    private var powerSource: UUID?
    private var backgroundTimer: Timer?

    @MainActor func appear() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        demand += 1
        guard screenUse == nil else { return }
        screenUse = AOMScreenUse.shared.$isInUse.sink { [weak self] inUse in
            self?.updateSampling(inUse)
        }
    }

    private func updateSampling(_ inUse: Bool) {
        screenInUse = inUse
        guard demand > 0, inUse, !terminating else {
            sampling?.invalidate(); sampling = nil
            return
        }
        refreshHelper()
        sampleNow()
        if sampling == nil {
            let timer = Timer(timeInterval: 8, repeats: true) { [weak self] _ in self?.sampleNow() }
            timer.tolerance = 1.6
            sampling = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func disappear() {
        demand = max(0, demand - 1)
        if demand == 0 { screenUse = nil; sampling?.invalidate(); sampling = nil }
    }

    /// What a reading is for. 9.2 (re-review 12-15): the percentage in the
    /// menu bar read every sensor and asked macOS for its charge limit.
    struct Part: OptionSet {
        let rawValue: Int
        /// The SMC: temperatures, watts and fans.
        static let sensors = Part(rawValue: 1)
        /// The battery's entry in the IO registry.
        static let battery = Part(rawValue: 2)
        /// macOS's charge limit, asked of its service.
        static let limit = Part(rawValue: 4)
        static let all: Part = [.sensors, .battery, .limit]
    }

    private func sampleNow(_ wished: Part = .all) {
        guard !terminating else { return }
        // An open card shows all of it.
        // A charge restoration or thermal alert still runs while locked,
        // but doesn't need every sensor just because a card was left open.
        let parts = demand > 0 && screenInUse ? .all : wished
        // What a reading under way doesn't bring is read right after it.
        guard !samplingInFlight else { asked.formUnion(parts.subtracting(reading)); return }
        samplingInFlight = true
        reading = parts
        worker.async {
            let registry = parts.contains(.battery) ? BatteryRegistry.read() : nil
            let snapshot = self.reader.sample(sensors: parts.contains(.sensors), battery: registry)
            let telemetry = registry.map(BatteryTelemetry.from)
            let limit = parts.contains(.limit) ? self.readLimit() : nil
            DispatchQueue.main.async {
                self.samplingInFlight = false
                guard !self.terminating else { return }
                let next = snapshot.completed(from: self.sample, having: parts)
                if self.sample != next { self.sample = next }
                if parts.contains(.battery), self.power != telemetry { self.power = telemetry }
                if let limit { self.show(limit) }
                self.onRead?(snapshot, telemetry, parts)
                if parts.contains(.battery) { self.followUp(telemetry) }
                guard !self.asked.isEmpty else { return }
                let rest = self.asked
                self.asked = []
                self.sampleNow(rest)
            }
        }
    }

    private struct LimitReading {
        let text: String
        let state: NativeChargeLimit.State?
        let isAvailable: Bool
    }

    /// On the worker queue.
    private func readLimit() -> LimitReading {
        if !nativeChecked { native = NativeChargeLimit(); nativeChecked = true }
        guard let native else { return LimitReading(text: "This macOS has no charge limit of its own (macOS 26.4 or later has one)", state: nil, isAvailable: false) }
        do {
            let state = try native.state()
            return LimitReading(text: state.enabled ? "macOS charge limit: \(state.percent)%" : "macOS native charge limit available",
                                state: state, isAvailable: true)
        } catch { return LimitReading(text: error.localizedDescription, state: nil, isAvailable: true) }
    }

    private func show(_ reading: LimitReading) {
        if nativeStatus != reading.text { nativeStatus = reading.text }
        if nativeAvailable != reading.isAvailable { nativeAvailable = reading.isAvailable }
        if let state = reading.state {
            let limit = state.enabled ? state.percent : nil
            if nativeLimit != limit { nativeLimit = limit }
            // Top Up owns only the temporary Off state, not a limit chosen
            // later in System Settings (including while AOM was closed).
            if state.enabled, !busy, topUpRestore != nil { setTopUpRestore(nil) }
        }
        if !busy, helperBattery == .off {
            let next: BatteryCareMode = reading.state?.enabled == true && reading.state?.percent == 80 ? .limit80 : .off
            if battery != next { battery = next }
        }
    }

    /// Asks Service Management on the worker queue: the status is an XPC
    /// round trip that stalled the System Tools page as it opened.
    func refreshHelper() {
        worker.async {
            let status = SMAppService.daemon(plistName: HardwareHelperIdentity.plist).status
            let outdated = status == .enabled && Self.helperIsOlderThanItsBinary()
            DispatchQueue.main.async {
                self.apply(helperStatus: status)
                // 7.27: both ways. A helper launchd has since restarted from
                // the new binary is current again; the flag used to stick.
                if self.helperOutdated != outdated { self.helperOutdated = outdated }
            }
        }
    }

    /// Pure: a helper process that started before its binary on disk was last
    /// written is a previous version that launchd kept running after an update.
    static func isOutdated(processStart: Date?, binaryModified: Date?) -> Bool {
        guard let processStart, let binaryModified else { return false }
        return processStart.addingTimeInterval(1) < binaryModified
    }

    /// 6.11: the running helper's start time (sysctl, readable for root's
    /// processes) against the helper binary inside this AOM.
    static func helperIsOlderThanItsBinary() -> Bool {
        let binary = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/HelperTools/AOMHardwareHelper")
        let modified = (try? binary.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return isOutdated(processStart: processStart(named: "AOMHardwareHelper"), binaryModified: modified)
    }

    private static func processStart(named name: String) -> Date? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return nil }
        for proc in procs.prefix(size / MemoryLayout<kinfo_proc>.stride) {
            var comm = proc.kp_proc.p_comm
            let command = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard command == name || name.hasPrefix(command) && command.count >= 15 else { continue }
            let start = proc.kp_proc.p_un.__p_starttime
            return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
        }
        return nil
    }

    private func apply(helperStatus status: SMAppService.Status) {
        helperReady = status == .enabled
        helperBundled = status != .notFound
        switch status {
        case .enabled: helperStatus = "Hardware helper enabled"
        case .requiresApproval: helperStatus = "Allow AOM in System Settings → General → Login Items"
        case .notRegistered: helperStatus = "Fan control and Discharge need the hardware helper"
        default: helperStatus = "Fan control and Discharge need the hardware helper, which this build doesn’t include"
        }
    }

    func installHelper() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        let service = SMAppService.daemon(plistName: HardwareHelperIdentity.plist)
        var failure: String?
        do {
            _ = try HardwareHelperIdentity.requirement(identifier: HardwareHelperIdentity.name)
            try service.register()
        } catch { failure = error.localizedDescription }
        let status = service.status
        apply(helperStatus: status)
        // 9.3.1: macOS may answer with an error ("Operation not permitted") when
        // the helper only waits to be allowed. That was shown as a failure, and
        // the place to allow it was not opened.
        let isWaiting = status == .requiresApproval
        message = isWaiting ? "" : failure ?? ""
        if isWaiting || failure == nil && !helperReady { SMAppService.openSystemSettingsLoginItems() }
    }

    func saveFanCurve(_ curve: FanCurve) {
        guard curve.isValid, !busy else { return }
        UserDefaults.standard.setEncoded(curve, forKey: Self.fanCurveKey)
        if fan == .curve { setFan(.curve) }
    }

    func setFan(_ preset: FanPreset) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        guard !busy else { return }
        busy = true
        message = ""
        // 7.1 (Codex review): a running discharge keeps its own target; the
        // request used to go without it and the helper fell back to 80 %.
        configureHelper(battery: helperBattery, fan: preset,
                        target: helperBattery == .discharge ? dischargeTarget : nil) { [weak self, previous = fan] done in
            guard done else { return }
            Task { @MainActor in self?.askToKeepFan(preset, previous: previous) }
        }
    }

    /// Where the fans go back to while the question has no answer.
    private var fanWithoutAnswer: FanPreset?

    /// 9.3 (U5): fans that macOS no longer looks after wait to be kept. Going
    /// back asks nothing, and a new choice answers the question before it.
    @MainActor
    private func askToKeepFan(_ preset: FanPreset, previous: FanPreset) {
        guard let back = preset.goesBack(from: previous, waiting: fanWithoutAnswer) else {
            if fanWithoutAnswer != nil { AOMKeepOrRevert.shared.withdraw(owner: "fan") }
            fanWithoutAnswer = nil
            return
        }
        fanWithoutAnswer = back
        AOMKeepOrRevert.shared.ask("Keep This Fan Setting?", owner: "fan", symbol: "fanblades", line: { "The fans return to \(back.title) in \($0) s" },
                                   kept: { [weak self] in self?.fanWithoutAnswer = nil }) { [weak self] in
            self?.setFanBack(to: back)
        }
    }

    /// The helper may still be busy with something else: then a moment later.
    @MainActor
    private func setFanBack(to preset: FanPreset, tries: Int = 240) {
        guard busy, tries > 0 else { return setFan(preset) }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.setFanBack(to: preset, tries: tries - 1)
        }
    }

    private func proxy() throws -> HardwareHelperProtocol {
        if connection == nil {
            let requirement = try HardwareHelperIdentity.requirement(identifier: HardwareHelperIdentity.name)
            let connection = NSXPCConnection(machServiceName: HardwareHelperIdentity.name, options: .privileged)
            connection.setCodeSigningRequirement(requirement)
            connection.remoteObjectInterface = NSXPCInterface(with: HardwareHelperProtocol.self)
            // 7.27: an interrupted helper (it crashed or launchd restarted it)
            // is asked again at once instead of when the page next samples.
            connection.interruptionHandler = { [weak self] in
                DispatchQueue.main.async { self?.refreshHelper(); self?.sampleNow() }
            }
            connection.invalidationHandler = { [weak self, weak connection] in
                DispatchQueue.main.async {
                    // 9.3.1: one that was let go of is nil here, and so was
                    // `self.connection`: every refusal ("The adapter is already
                    // controlled…") was replaced by this line a moment later.
                    guard let self, let connection, self.connection === connection else { return }
                    self.connection = nil
                    self.controlFailed("Hardware helper disconnected; defaults are being restored")
                }
            }
            connection.resume()
            self.connection = connection
        }
        let current = connection
        guard let proxy = current?.remoteObjectProxyWithErrorHandler({ [weak self, weak current] error in
            DispatchQueue.main.async {
                // 9.3.1: closing one after a failure answers its open calls with
                // an error too, which took the place of what had gone wrong.
                guard let self, let current, self.connection === current else { return }
                self.controlFailed(error.localizedDescription)
            }
        }) as? HardwareHelperProtocol else { throw HardwareControlError.unavailable("Hardware helper could not be reached") }
        return proxy
    }

    // MARK: 6.10 battery controls

    /// The battery and its limit now (menu bar, launcher), whether or not the page shows.
    func refreshBattery() { read([.battery, .limit]) }

    func read(_ parts: Part) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        sampleNow(parts)
    }

    /// Top Up ends at 100 % or when the adapter goes; Discharge ends at its target.
    private func followUp(_ telemetry: BatteryTelemetry?) {
        guard let telemetry, let percent = telemetry.percent else { return }
        if let restore = topUpRestore, percent >= 100 || telemetry.fullyCharged || !telemetry.externalConnected,
           !busy, restoreRetry.mayTry(at: Date()) {
            // 7.27: the message once the limit is really back (it was set at
            // once and then replaced by setLimit's own message).
            let note = percent >= 100 ? "Topped up to 100%; the \(restore)% limit is back" : "Unplugged; the \(restore)% limit is back"
            changeLimit(restore, operation: .restore) { [weak self] result in
                guard let self else { return }
                guard self.topUpRestore != nil else {
                    if self.nativeLimit == restore { self.message = note }
                    return
                }
                guard !self.restoreRetry.refused(at: Date()) else { return }
                // Asked often enough: the Top Up ends without its limit, and says so.
                self.setTopUpRestore(nil)
                self.message = "macOS didn't take the \(restore)% limit back. Choose it again here or in Battery settings."
                GestureHUD.shared.show(title: "Charge Limit Is Off", detail: "\(restore)% wasn't taken back: \(result)", kind: .failure)
            }
        }
        if let target = dischargeTarget, percent <= target, !busy {
            stopDischarge(reached: target)
        }
    }

    private var restoreRetry = ChargeLimitRetry()

    /// The limits macOS takes, shared by the card, the menu bar and the launcher.
    static let limits = [80, 85, 90, 95, 100]

    /// Whether Top Up can do anything now: a limit to lift, on the adapter.
    var canTopUp: Bool { nativeLimit != nil && topUpRestore == nil && (power?.externalConnected ?? sample.onAC) }

    /// The native macOS limit (80–100 %), or off with nil. `done` gets the
    /// result as shown to the user, once macOS has confirmed (or refused) it.
    func setLimit(_ percent: Int?, done: ((String) -> Void)? = nil) {
        changeLimit(percent, operation: .manual, done: done)
    }

    private enum LimitOperation: Sendable {
        case manual, topUp(previous: Int), restore
    }

    private func changeLimit(_ percent: Int?, operation: LimitOperation, done: ((String) -> Void)?) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { done?("Not available in previews"); return }
        guard !busy, !terminating else { done?("Another battery change is still running"); return }
        let asked = percent.map { "\($0)%" } ?? "Off"
        pendingNativeLimit = asked
        refusedNativeLimit = nil
        busy = true
        if case .topUp(let previous) = operation { setTopUpRestore(previous) }
        worker.async {
            if !self.nativeChecked { self.native = NativeChargeLimit(); self.nativeChecked = true }
            let result = Result { () throws -> NativeChargeLimit.State in
                guard let native = self.native else {
                    throw HardwareControlError.unavailable("This Mac's macOS has no native charge limit (macOS 26.4 or later)")
                }
                switch operation {
                case .manual: break
                case .topUp(let previous):
                    let live = try native.state()
                    guard live.enabled, live.percent == previous else {
                        throw HardwareControlError.unavailable("The charge limit changed. Check it before topping up.")
                    }
                case .restore:
                    let live = try native.state()
                    if live.enabled { return live }
                }
                return try percent.map(native.setLimit) ?? native.disableLimit()
            }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let state):
                    // 7.1: the Top Up ends once the limit is really back; a
                    // failed restore keeps it, to be tried again (`restoreRetry`).
                    if case .topUp(let previous) = operation {
                        self.message = "Topping up to 100%; \(previous)% comes back when full or unplugged"
                    } else {
                        self.setTopUpRestore(nil)
                        self.message = state.enabled ? "Charging stops at \(state.percent)% (macOS's own limit)" : "Charge limit off"
                    }
                    self.nativeLimit = state.enabled ? state.percent : nil
                    self.battery = state.enabled && state.percent == 80 ? .limit80 : .off
                case .failure(let error):
                    self.message = error.localizedDescription
                    self.refusedNativeLimit = asked
                }
                self.pendingNativeLimit = nil
                done?(self.message)
                // What was refused changed nothing. 9.2: reading again at once
                // had a refused restore asked for again without a pause.
                if case .success = result { self.sampleNow([.battery, .limit]) }
                else if case .topUp = operation { self.sampleNow(.limit) }
            }
        }
    }

    /// AlDente's bypass on macOS 27: stop charging here and run on the
    /// adapter — the native limit at this level (5 % steps, 80 % at least).
    func holdHere(done: ((String) -> Void)? = nil) {
        guard let percent = power?.percent ?? sample.batteryPercent else { message = "No battery reading yet"; done?(message); return }
        let limit = BatteryTelemetry.holdLimit(for: percent)
        setLimit(limit) { [weak self] result in
            guard let self, self.nativeLimit == limit else { done?(result); return }
            self.message = Self.holdLine(limit: limit, percent: percent, onAdapter: self.power?.externalConnected ?? self.sample.onAC)
            done?(self.message)
        }
    }

    /// Pure: what a hold does from here. 9.3.1: on battery, or a few percent
    /// under the limit, it said that the battery already rested.
    static func holdLine(limit: Int, percent: Int, onAdapter: Bool) -> String {
        guard onAdapter else { return "Charging stops at \(limit)% once the adapter is plugged in" }
        if percent < 80 { return "Charges to 80%, then holds there (macOS 27 can't hold lower; Discharge goes lower)" }
        if percent < limit { return "Charges to \(limit)%, then holds there and runs on the adapter" }
        return "Holding at \(limit)%: the Mac runs on the adapter, the battery rests"
    }

    /// Charge to 100 % once, then put the limit back.
    func topUp(done: ((String) -> Void)? = nil) {
        guard topUpRestore == nil else { done?("Top Up is already running"); return }
        guard let limit = nativeLimit else { message = "No limit is set, so the battery already charges to 100%"; done?(message); return }
        changeLimit(nil, operation: .topUp(previous: limit), done: done)
    }

    private func setTopUpRestore(_ value: Int?) {
        topUpRestore = value
        restoreRetry = ChargeLimitRetry()
        if let value { UserDefaults.standard.set(value, forKey: Self.topUpKey) } else { UserDefaults.standard.removeObject(forKey: Self.topUpKey) }
        updateBackgroundWatch()
    }

    /// Pure: whether a running operation needs the battery watched.
    static func needsBackgroundWatch(topUpRestore: Int?, dischargeTarget: Int?, terminating: Bool) -> Bool {
        !terminating && (topUpRestore != nil || dischargeTarget != nil)
    }

    /// Starts or stops the background watch: IOKit's power-source
    /// notification (no polling) plus a 60 s fallback, each running the
    /// same sample and follow-up the open views use.
    func updateBackgroundWatch() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        let needed = Self.needsBackgroundWatch(topUpRestore: topUpRestore, dischargeTarget: dischargeTarget,
                                               terminating: terminating)
        if needed, powerSource == nil {
            powerSource = AOMPowerSourceMonitor.shared.add { [weak self] in self?.sampleNow(.battery) } // 7.27: shared
            let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.sampleNow(.battery) }
            timer.tolerance = 10
            backgroundTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            sampleNow(.battery)
        } else if !needed, powerSource != nil || backgroundTimer != nil {
            AOMPowerSourceMonitor.shared.remove(powerSource)
            powerSource = nil
            backgroundTimer?.invalidate(); backgroundTimer = nil
        }
    }

    /// Cuts the adapter through the helper until the battery reaches `target`.
    func discharge(to target: Int, done: ((String) -> Void)? = nil) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { done?("Not available in previews"); return }
        guard !busy else { done?("Another battery change is still running"); return }
        guard power?.externalConnected ?? sample.onAC else {
            message = "Plug in the adapter first; discharge runs on battery while it stays connected"; done?(message); return
        }
        if let percent = power?.percent, percent <= target { message = "The battery is already at \(percent)%"; done?(message); return }
        busy = true
        message = ""
        configureHelper(battery: .discharge, fan: fan, target: target) { success in
            self.dischargeTarget = success ? target : nil
            self.updateBackgroundWatch()
            if success { self.message = "Discharging to \(target)%: the adapter is cut; it comes back at \(target)%, on sleep, or if AOM quits" }
            done?(self.message)
            self.sampleNow([.battery, .limit])
        }
    }

    func stopDischarge(reached: Int? = nil, done: ((String) -> Void)? = nil) {
        guard dischargeTarget != nil else { done?("No discharge is running"); return }
        dischargeTarget = nil
        updateBackgroundWatch()
        busy = true
        configureHelper(battery: .off, fan: fan) { success in
            // 9.3.1: only when the helper has read it back. A refusal was replaced
            // by "the adapter is back"; now what the helper said stays.
            if success {
                self.message = reached.map { "Reached \($0)%; the adapter is back" } ?? "Discharge stopped; the adapter is back"
            } else if reached != nil || done == nil {
                self.sayUnseen("Discharge Not Ended", self.message)
            }
            done?(self.message)
            self.sampleNow([.battery, .limit])
        }
    }

    /// A failure nobody asked about just now, and no card shows.
    private func sayUnseen(_ title: String, _ reason: String) {
        guard demand == 0 else { return }
        GestureHUD.shared.show(title: title, detail: reason, kind: .failure)
    }

    /// Replaces a helper an AOM update left running (unregister, register).
    func restartHelper() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        let old = connection
        connection = nil
        old?.invalidate()
        worker.async {
            let service = SMAppService.daemon(plistName: HardwareHelperIdentity.plist)
            var failure: String?
            do {
                try? service.unregister()
                try service.register()
            } catch { failure = error.localizedDescription }
            let status = service.status
            DispatchQueue.main.async {
                self.apply(helperStatus: status)
                self.helperOutdated = false
                if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                self.message = status == .requiresApproval ? "Allow AOM in Login Items to finish"
                    : failure ?? (status == .enabled ? "Battery helper restarted with this version" : "Allow AOM in Login Items to finish")
            }
        }
    }

    private func configureHelper(battery: BatteryCareMode, fan: FanPreset, completion: @escaping (Bool) -> Void) {
        configureHelper(battery: battery, fan: fan, target: nil, completion: completion)
    }

    private func configureHelper(battery: BatteryCareMode, fan: FanPreset, target: Int?, completion: @escaping (Bool) -> Void) {
        // 7.27: the helper's status is read first (on the worker, an XPC
        // round trip) and the request continues with that answer. It used to
        // start an async refresh and then test the old `helperReady`.
        worker.async {
            let status = SMAppService.daemon(plistName: HardwareHelperIdentity.plist).status
            let outdated = status == .enabled && Self.helperIsOlderThanItsBinary()
            DispatchQueue.main.async {
                self.apply(helperStatus: status)
                if self.helperOutdated != outdated { self.helperOutdated = outdated }
                self.configureCheckedHelper(battery: battery, fan: fan, target: target, completion: completion)
            }
        }
    }

    private func configureCheckedHelper(battery: BatteryCareMode, fan: FanPreset, target: Int?, completion: @escaping (Bool) -> Void) {
        if battery == .off && fan == .auto && connection == nil {
            helperBattery = .off
            self.fan = .auto
            busy = false
            completion(true)
            return
        }
        guard helperReady else {
            busy = false
            message = "Enable the optional hardware helper to use this control"
            completion(false)
            return
        }
        generation += 1
        let request = generation
        answer(false) // The change before this one, if it still waits.
        waiting = completion
        do {
            let proxy = try proxy()
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.generation == request else { return }
                self.controlFailed("Hardware helper timed out; control stopped")
            }
            self.timeout?.cancel()
            self.timeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
            let code = battery == .discharge ? "discharge-\(target ?? 80)" : battery.rawValue
            let fanCode = fan == .curve ? Self.savedFanCurve.wireValue : fan.rawValue
            proxy.configure(battery: code, fan: fanCode) { [self] error in
                DispatchQueue.main.async { [self] in
                    guard self.generation == request, !self.terminating else { return }
                    self.timeout?.cancel(); self.timeout = nil
                    self.busy = false
                    if let error {
                        // An older helper doesn't know a newer policy.
                        if error.contains("Unknown hardware policy") { self.helperOutdated = true }
                        self.controlFailed(self.helperOutdated
                            ? "The battery helper is from an older AOM. Restart Helper, then try again." : error)
                    } else {
                        self.helperBattery = battery
                        self.fan = fan
                        self.lease?.invalidate(); self.lease = nil
                        if battery != .off || fan != .auto {
                            let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.renew() }
                            timer.tolerance = 1
                            self.lease = timer
                            RunLoop.main.add(timer, forMode: .common)
                        }
                        self.message = "Applied and read back from hardware"
                        self.answer(true)
                    }
                }
            }
        } catch { controlFailed(error.localizedDescription) }
    }

    private func answer(_ done: Bool) {
        let told = waiting
        waiting = nil
        told?(done)
    }

    private func renew() {
        guard !busy else { return }
        let request = generation
        do {
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.generation == request else { return }
                self.controlFailed("Hardware helper stopped responding; control ended")
            }
            self.timeout?.cancel()
            self.timeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
            try proxy().renew { error in
                DispatchQueue.main.async {
                    guard request == self.generation else { return }
                    self.timeout?.cancel(); self.timeout = nil
                    if let error { self.controlFailed(error) }
                }
            }
        } catch { controlFailed(error.localizedDescription) }
    }

    private func controlFailed(_ reason: String) {
        generation += 1
        timeout?.cancel(); timeout = nil
        lease?.invalidate(); lease = nil
        let old = connection
        connection = nil
        old?.invalidate()
        if helperBattery != .off { battery = .off }
        helperBattery = .off
        let wasDischarging = dischargeTarget != nil
        dischargeTarget = nil
        updateBackgroundWatch()
        fan = .auto
        busy = false
        message = reason
        // 9.3.1: a discharge that ended by itself (the helper stopped, the Mac
        // slept) was said on the card only, which is seldom open then.
        if wasDischarging, waiting == nil { sayUnseen("Discharge Ended", reason) }
        answer(false)
    }

    func stop() {
        terminating = true
        screenUse = nil
        updateBackgroundWatch()
        sampling?.invalidate(); sampling = nil
        lease?.invalidate(); lease = nil
        timeout?.cancel(); timeout = nil
        // Connection invalidation independently restores controls on the daemon.
        connection?.invalidate()
        connection = nil
    }
}

/// When the limit a Top Up puts back is asked for again after macOS refused
/// it: after 1, 5, 15 and 30 minutes, and then no more.
struct ChargeLimitRetry: Equatable {
    static let waits: [TimeInterval] = [60, 300, 900, 1_800]
    private(set) var refusals = 0
    private var waitsUntil: Date?

    func mayTry(at now: Date) -> Bool { waitsUntil.map { now >= $0 } ?? true }

    /// Notes a refusal, and says whether it is worth another try.
    mutating func refused(at now: Date) -> Bool {
        guard refusals < Self.waits.count else { return false }
        waitsUntil = now.addingTimeInterval(Self.waits[refusals])
        refusals += 1
        return true
    }
}

extension HardwareSample {
    /// This reading with what it left out taken from the one before.
    func completed(from last: HardwareSample, having parts: HardwareCareModel.Part) -> HardwareSample {
        var whole = self
        if !parts.contains(.sensors) {
            whole.sensors = last.sensors
            whole.fans = last.fans
            whole.fanCount = last.fanCount
        }
        if !parts.contains(.battery) {
            whole.batteryPercent = last.batteryPercent
            whole.batteryTemperature = last.batteryTemperature
            whole.batteryWatts = last.batteryWatts
            whole.onAC = last.onAC
            whole.charging = last.charging
        }
        return whole
    }
}
