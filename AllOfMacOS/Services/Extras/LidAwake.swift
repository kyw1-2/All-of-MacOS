import AOMCore
import AppKit
import Combine

/// 9.4 (D3): for a set time a closed lid doesn't put the Mac to sleep. AOM asks
/// the hardware helper every half minute; without that the helper turns macOS's
/// own sleep on again, and so it does when AOM quits, crashes or is cut off.
/// It ends by itself with the time, a low battery, Low Power Mode or heat.
@MainActor
final class LidAwake: AOMExtraService, ObservableObject {
    static let minutesKey = "AOMLidAwake.minutes"
    static let floorKey = "AOMLidAwake.batteryFloor"
    static let usualMinutes = 60
    static let choices = [30, 60, 120, 240, 480]
    static let floors = [10, 20, 30, 50]
    static let usualFloor = 20
    private static let renewal: TimeInterval = 20
    /// The first answer may have to wait for the helper to start; a renewal
    /// still has to be answered within the lease.
    private static let replyLimit: TimeInterval = 20

    static let shared = LidAwake()

    enum State: Equatable {
        case off, asking
        case on(until: Date)
        /// It couldn't, or it ended before its time, and why.
        case ended(String)
    }
    @Published private(set) var state = State.off

    struct Facts: Equatable {
        var percent: Int?
        var onBattery = false
        var lowPower = false
        var isHot = false
    }

    /// Pure: why it can't go on, or nil. Heat isn't a setting: an Air has no fan.
    nonisolated static func refusal(_ facts: Facts, floor: Int) -> String? {
        if facts.isHot { return "The Mac got too warm" }
        if facts.lowPower { return "Low Power Mode is on" }
        if facts.onBattery, let percent = facts.percent, percent < floor { return "The battery is under \(floor)%" }
        return nil
    }

    /// Never pile up privileged lease renewals behind a slow helper. Events
    /// may arrive between timer ticks; a minimum spacing leaves ample margin
    /// within the helper's 45-second lease.
    struct RenewalGate {
        private(set) var pending: UUID?
        private var next: TimeInterval = -.infinity

        mutating func begin(now: TimeInterval) -> UUID? {
            guard pending == nil, now >= next else { return nil }
            let ticket = UUID()
            pending = ticket
            next = now + 10
            return ticket
        }

        mutating func complete(_ ticket: UUID) -> Bool {
            guard pending == ticket else { return false }
            pending = nil
            return true
        }

        mutating func reset() { pending = nil; next = -.infinity }
    }

    private var gate = RenewalGate()
    private var replyTimeout: DispatchWorkItem?
    private var session = UUID()
    private var connection: NSXPCConnection?
    private var timer: Timer?
    private var until = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var power: UUID?

    static func facts() -> Facts {
        let battery = SystemStatus.battery(), heat = ProcessInfo.processInfo.thermalState
        return Facts(percent: battery?.percent, onBattery: battery.map { !$0.onPower } ?? false,
                     lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, isHot: heat == .serious || heat == .critical)
    }

    static var floor: Int { UserDefaults.standard.object(forKey: floorKey) as? Int ?? usualFloor }
    static var minutes: Int { min(480, max(15, UserDefaults.standard.object(forKey: minutesKey) as? Int ?? usualMinutes)) }

    /// Awake anyway: macOS leaves a closed Mac on with a monitor and the charger.
    static var isNeedless: Bool {
        NSScreen.screens.contains { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) == 0 } ?? false
        } && SystemStatus.battery().map(\.onPower) ?? true
    }

    func start() {
        guard timer == nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        session = UUID()
        if let refusal = Self.refusal(Self.facts(), floor: Self.floor) { end(refusal); return }
        until = Date().addingTimeInterval(TimeInterval(Self.minutes) * 60)
        state = .asking
        let again: (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        observers = [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main, using: again)
        }
        power = AOMPowerSourceMonitor.shared.add { [weak self] in MainActor.assumeIsolated { self?.look() } }
        let timer = Timer(timeInterval: Self.renewal, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        ask()
    }

    func stop() {
        session = UUID()
        letGo()
        if case .ended = state {} else { state = .off }
    }

    func settingsChanged() { look() }

    private func letGo() {
        gate.reset()
        replyTimeout?.cancel()
        replyTimeout = nil
        timer?.invalidate()
        timer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        AOMPowerSourceMonitor.shared.remove(power)
        power = nil
        guard let connection else { return }
        self.connection = nil
        // Ending the connection alone puts it back as well.
        guard let helper = connection.remoteObjectProxyWithErrorHandler({ _ in connection.invalidate() }) as? HardwareHelperProtocol else {
            connection.invalidate()
            return
        }
        helper.releaseLid { _ in connection.invalidate() }
        // A missing reply must not keep the retired XPC session alive.
        // Invalidating this captured old connection cannot touch a new one.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.replyLimit) { connection.invalidate() }
    }

    /// Off by itself: the switch goes with it, and why is said.
    private func end(_ reason: String) {
        state = .ended(reason)
        let endedSession = session
        letGo()
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.session == endedSession, case .ended = self.state else { return }
                AOMExtras.shared.set(.lidAwake, on: false)
            }
        }
        AOMExtraNotice.warn("The Lid Lets the Mac Sleep Again", reason, key: "lidAwake")
    }

    private func look() {
        guard timer != nil else { return }
        if let refusal = Self.refusal(Self.facts(), floor: Self.floor) { return end(refusal) }
        guard Date() < until else { return end("The time is up") }
        ask()
    }

    private func ask() {
        guard let ticket = gate.begin(now: ProcessInfo.processInfo.systemUptime) else { return }
        do {
            let helper = try proxy()
            let mine = connection
            let timeout = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.connection === mine, self.timer != nil, self.gate.complete(ticket) else { return }
                    self.end("The hardware helper didn't answer.")
                }
            }
            replyTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.replyLimit, execute: timeout)
            helper.holdLid { [weak self] refusal in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.connection === mine, self.timer != nil, self.gate.complete(ticket) else { return }
                        self.replyTimeout?.cancel()
                        self.replyTimeout = nil
                        if let refusal { return self.end(refusal) }
                        guard self.state == .asking else { return }
                        self.state = .on(until: self.until)
                        AOMExtraNotice.say("Awake with the lid closed", "Not in a bag: it gets warm", symbol: "powersleep", key: "lidAwake", for: 5)
                    }
                }
            }
        } catch { end(error.localizedDescription) }
    }

    private func proxy() throws -> HardwareHelperProtocol {
        if connection == nil {
            let connection = NSXPCConnection(machServiceName: HardwareHelperIdentity.name, options: .privileged)
            connection.setCodeSigningRequirement(try HardwareHelperIdentity.requirement(identifier: HardwareHelperIdentity.name))
            connection.remoteObjectInterface = NSXPCInterface(with: HardwareHelperProtocol.self)
            connection.invalidationHandler = { [weak self, weak connection] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.lost(connection) } }
            }
            connection.resume()
            self.connection = connection
        }
        let mine = connection
        guard let proxy = connection?.remoteObjectProxyWithErrorHandler({ [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.lost(mine) } }
        }) as? HardwareHelperProtocol else { throw HardwareControlError.unavailable("The hardware helper could not be reached") }
        return proxy
    }

    private func lost(_ connection: NSXPCConnection?) {
        guard let connection, self.connection === connection else { return }
        // One from before an update doesn't know the question. It ends by
        // itself within five minutes, and the new one takes its place.
        end(HardwareCareModel.shared.helperReady ? "The hardware helper didn’t answer. After an update, try again in five minutes." : "The hardware helper isn’t allowed yet")
    }
}
