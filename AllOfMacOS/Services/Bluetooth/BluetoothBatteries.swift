import AOMCore
import AppKit
import Combine
import CoreAudio
import CoreBluetooth
import IOBluetooth

/// 7.28 (DeepSeek roadmap-16 §2.8, AirBuddy): battery levels of Bluetooth
/// devices, a HUD when one connects, a warning at 20 %, and the microphone
/// kept on the one you choose when a Bluetooth headset connects.
///
/// Levels come from `system_profiler SPBluetoothDataType -json` (measured
/// 2026-11-29: 0.27 s, no permission; AirPods report left, right and case,
/// keyboards and mice one level). It runs on connect and every ten minutes
/// while a device is connected, never in a tight loop.
@MainActor
final class BluetoothBatteries: ObservableObject {
    static let shared = BluetoothBatteries()
    static let hudKey = "AOMBluetoothBatteryHUD"
    static let lowKey = "AOMBluetoothBatteryLowAlert"
    static let lowThreshold = 20

    struct Level: Equatable, Hashable {
        /// "Left", "Right", "Case" or "" (one battery).
        var part: String
        var percent: Int
    }

    struct Device: Identifiable, Equatable {
        var name: String
        var address: String
        var kind: String
        var connected: Bool
        var levels: [Level]

        var id: String { address.isEmpty ? name : address }
        var lowest: Int? { levels.map(\.percent).min() }
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var reading = false
    @Published private(set) var lastRead: Date?

    private var connectToken: IOBluetoothUserNotification?
    private var disconnects: [String: IOBluetoothUserNotification] = [:]
    private var screenUse: AnyCancellable?
    private var activation: NSObjectProtocol?
    private var inUse = false
    private var watching = false
    /// Connected before AOM listened (at launch, or while the screen was
    /// locked): macOS may tell of those as well, and they aren't news.
    private var knownConnected: Set<String> = []
    private var generation = 0
    private var timer: Timer?
    private var warned: Set<String> = []

    var showsHUD: Bool { UserDefaults.standard.object(forKey: Self.hudKey) as? Bool ?? false }
    var alertsLow: Bool { UserDefaults.standard.object(forKey: Self.lowKey) as? Bool ?? false }

    /// At launch: the connect notification and the slow timer, only when a
    /// setting needs them.
    func start() {
        guard showsHUD || alertsLow, LiveSystemSignalProvider.bluetoothAvailable else { stop(); return }
        if screenUse == nil {
            activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reconcileAccess() }
            }
            screenUse = AOMScreenUse.shared.$isInUse.sink { [weak self] inUse in
                guard let self else { return }
                self.inUse = inUse
                self.reconcileAccess()
            }
        } else if watching { refresh(reason: .periodic) } else { reconcileAccess() }
    }

    nonisolated static func mayMonitor(_ authorization: CBManagerAuthorization) -> Bool {
        // Keep the initial IOBluetooth request, but never retry a denial.
        authorization == .allowedAlways || authorization == .notDetermined
    }

    private func reconcileAccess() {
        let wanted = inUse && Self.mayMonitor(CBManager.authorization)
        guard wanted != watching else { return }
        if wanted { resume() } else { suspend() }
    }

    private func resume() {
        watching = true
        if connectToken == nil {
            knownConnected = Set((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
                .filter { $0.isConnected() }.compactMap { $0.addressString })
            connectToken = IOBluetoothDevice.register(forConnectNotifications: BluetoothConnectSink.shared,
                                                      selector: #selector(BluetoothConnectSink.connected(_:device:)))
        }
        refresh(reason: .periodic)
    }

    private func followConnections() -> Bool {
        let connected = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.isConnected() }
        let addresses: Set<String> = Set(connected.compactMap { $0.addressString })
        for id in Set(disconnects.keys).subtracting(addresses) { disconnects.removeValue(forKey: id)?.unregister() }
        for device in connected {
            guard let id = device.addressString, disconnects[id] == nil else { continue }
            disconnects[id] = device.register(forDisconnectNotification: BluetoothConnectSink.shared,
                                               selector: #selector(BluetoothConnectSink.disconnected(_:device:)))
        }
        // No periodic wakeups with no devices. Keep a fallback if the
        // connect registration failed and there is no other wakeup source.
        if connected.isEmpty, connectToken != nil {
            timer?.invalidate(); timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 600, repeats: true) { _ in
                MainActor.assumeIsolated { BluetoothBatteries.shared.refresh(reason: .periodic) }
            }
            timer.tolerance = 60
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        return !connected.isEmpty
    }

    func stop() {
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        inUse = false
        screenUse = nil
        suspend()
    }

    private func suspend() {
        generation &+= 1
        watching = false
        waiting = nil
        connectToken?.unregister(); connectToken = nil
        disconnects.values.forEach { $0.unregister() }
        disconnects.removeAll()
        timer?.invalidate(); timer = nil
    }

    fileprivate func connection(name: String, address: String, token: IOBluetoothUserNotification) {
        guard watching, token === connectToken else { return }
        refresh(reason: knownConnected.contains(address) ? .periodic : .connected(name: name, address: address))
    }

    fileprivate func disconnection(address: String, token: IOBluetoothUserNotification) {
        guard watching, token === disconnects[address] else { return }
        knownConnected.remove(address)
        disconnects.removeValue(forKey: address)?.unregister()
        generation &+= 1
        refresh(reason: .periodic)
    }

    enum Reason { case manual, connected(name: String, address: String), periodic }
    /// A device that connected while the last one was being read about.
    private var waiting: Reason?

    func refresh(reason: Reason = .manual) {
        guard !PresetManager.isRunningTests else { return }
        switch reason {
        case .manual: break
        case .periodic, .connected:
            if watching, !Self.mayMonitor(CBManager.authorization) { suspend() }
            guard watching else { return }
            let connected = followConnections()
            if case .periodic = reason, !connected {
                if devices.contains(where: \.connected) { devices = [] }
                return
            }
        }
        guard !reading else {
            switch reason {
            case .connected: waiting = reason
            case .periodic: if waiting == nil { waiting = reason }
            case .manual: break
            }
            return
        }
        reading = true
        let ticket = generation
        Task.detached(priority: .utility) {
            let result = await AOMProcessRunner.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"],
                                              timeout: 20, outputLimit: 4 << 20)
            let parsed = result.succeeded ? Self.parse(result.stdout) : nil
            await MainActor.run {
                let shared = BluetoothBatteries.shared
                shared.reading = false
                if shared.watching { shared.reconcileAccess() }
                // One that failed says nothing about the devices.
                if let parsed, shared.generation == ticket {
                    shared.lastRead = Date()
                    shared.devices = parsed
                    if shared.watching { shared.react(to: reason) }
                }
                if let next = shared.waiting {
                    shared.waiting = nil
                    shared.refresh(reason: next)
                }
            }
        }
    }

    private func react(to reason: Reason) {
        if case .connected(let name, let address) = reason, showsHUD,
           let device = Self.connected(name: name, address: address, in: devices), !device.levels.isEmpty {
            GestureHUD.shared.show(title: device.name, detail: Self.summary(device), icon: Self.symbol(device.kind))
        }
        guard alertsLow else { return }
        for device in devices where device.connected {
            guard let lowest = device.lowest else { continue }
            if lowest <= Self.lowThreshold, !warned.contains(device.id) {
                warned.insert(device.id)
                GestureHUD.shared.show(title: "\(device.name) battery low", detail: Self.summary(device), icon: "battery.25percent")
            } else if lowest > Self.lowThreshold + 10 {
                warned.remove(device.id)
            }
        }
    }

    // MARK: Pure

    /// The device that just connected. 9.3.1: one that couldn't be told by its
    /// name had the first other device's battery shown for its own. macOS
    /// writes the address with dashes there and with colons here.
    nonisolated static func connected(name: String, address: String, in devices: [Device]) -> Device? {
        func plain(_ address: String) -> String { address.lowercased().filter(\.isHexDigit) }
        let here = devices.filter(\.connected), wanted = plain(address)
        let matches = wanted.isEmpty ? here.filter { !name.isEmpty && $0.name == name }
                                     : here.filter { plain($0.address) == wanted }
        return matches.count == 1 ? matches.first : nil
    }

    /// Never read, or read over `maxAge` ago (7.29, D8).
    nonisolated static func isStale(_ lastRead: Date?, now: Date = Date(), maxAge: TimeInterval = 60) -> Bool {
        guard let lastRead else { return true }
        return now.timeIntervalSince(lastRead) > maxAge
    }

    /// "L 80 % · R 75 % · Case 40 %" or "62 %".
    static func summary(_ device: Device) -> String {
        device.levels.map { level in
            switch level.part {
            case "Left": return "L \(level.percent) %"
            case "Right": return "R \(level.percent) %"
            case "": return "\(level.percent) %"
            default: return "\(level.part) \(level.percent) %"
            }
        }
        .joined(separator: " · ")
    }

    static func symbol(_ kind: String) -> String {
        switch kind.lowercased() {
        case "headphones", "headset": return "airpods"
        case "keyboard": return "keyboard"
        case "mouse": return "computermouse"
        case "trackpad": return "rectangle.and.hand.point.up.left"
        case "speaker": return "hifispeaker"
        case "gamepad", "game controller": return "gamecontroller"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    /// Reads `system_profiler SPBluetoothDataType -json`: connected devices
    /// first, then the rest that report a level, by name.
    nonisolated static func parse(_ data: Data) -> [Device] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var devices: [Device] = []
        for section in sections {
            for (key, connected) in [("device_connected", true), ("device_not_connected", false)] {
                guard let list = section[key] as? [[String: Any]] else { continue }
                for entry in list {
                    for (name, value) in entry {
                        guard let properties = value as? [String: Any] else { continue }
                        var levels: [Level] = []
                        for (field, part) in [("device_batteryLevelMain", ""), ("device_batteryLevel", ""),
                                              ("device_batteryLevelLeft", "Left"), ("device_batteryLevelRight", "Right"),
                                              ("device_batteryLevelCase", "Case")] {
                            guard let text = properties[field] as? String, let percent = percent(text) else { continue }
                            if part.isEmpty, levels.contains(where: { $0.part.isEmpty }) { continue }
                            levels.append(Level(part: part, percent: percent))
                        }
                        guard connected || !levels.isEmpty else { continue }
                        devices.append(Device(name: name, address: properties["device_address"] as? String ?? "",
                                              kind: properties["device_minorType"] as? String ?? "",
                                              connected: connected, levels: levels))
                    }
                }
            }
        }
        return devices.sorted { lhs, rhs in
            if lhs.connected != rhs.connected { return lhs.connected }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// "85%", "85 %" → 85; anything else nil.
    nonisolated static func percent(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Int(digits), (0...100).contains(value) else { return nil }
        return value
    }
}

/// The Objective-C target IOBluetooth's connect notification needs.
final class BluetoothConnectSink: NSObject {
    static let shared = BluetoothConnectSink()

    @objc func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "", address = device.addressString ?? ""
        // The levels show up a few seconds after the link comes up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            MainActor.assumeIsolated { BluetoothBatteries.shared.connection(name: name, address: address, token: note) }
        }
    }

    @objc func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? ""
        AOMMain.async { BluetoothBatteries.shared.disconnection(address: address, token: note) }
    }
}

/// 7.28 (AirBuddy's microphone lock): when a Bluetooth headset becomes the
/// default input (and drops music to call quality), the input goes back to
/// the microphone you chose. Off until a microphone is chosen.
@MainActor
final class MicrophonePin {
    static let shared = MicrophonePin()
    static let uidKey = "AOMMicrophonePinUID"

    private var listener: AOMPropertyListener?
    private var devices: AOMPropertyListener?
    private var wake: NSObjectProtocol?

    var pinnedUID: String? {
        let value = UserDefaults.standard.string(forKey: Self.uidKey)
        return value?.isEmpty == false ? value : nil
    }

    func refresh() {
        if pinnedUID == nil || PresetManager.isRunningTests || PresetManager.isUIPreview {
            listener?.remove()
            listener = nil
            devices?.remove(); devices = nil
            if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
            wake = nil
            return
        }
        // The chosen input may reconnect without becoming the default:
        // there is then no default-input change to trigger enforcement.
        if devices == nil {
            devices = AOMPropertyListener(AudioObjectID(kAudioObjectSystemObject), AOMCoreAudio.address(kAudioHardwarePropertyDevices)) {
                MainActor.assumeIsolated { MicrophonePin.shared.devicesChanged() }
            }
        }
        if wake == nil {
            wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MicrophonePin.shared.devicesChanged() }
            }
        }
        guard listener == nil else { devicesChanged(); return }
        if !hearsRestarts {
            hearsRestarts = true
            AudioServiceRestart.onRestart { MicrophonePin.shared.listenAgain() }
        }
        listener = AOMPropertyListener(AudioObjectID(kAudioObjectSystemObject), AOMCoreAudio.address(kAudioHardwarePropertyDefaultInputDevice)) {
            MainActor.assumeIsolated { MicrophonePin.shared.devicesChanged() }
        }
        devicesChanged()
    }

    private func devicesChanged() {
        guard pinnedUID != nil else { return }
        AudioOutputService.invalidateDeviceCache()
        enforce()
    }

    private var hearsRestarts = false

    /// The audio service started again and forgot the listener.
    private func listenAgain() {
        listener?.remove()
        listener = nil
        devices?.remove(); devices = nil
        refresh()
    }

    private var throttle = MicrophonePinThrottle()

    /// Whether the pin is about to move the input away from `device` (MicMute
    /// skips its "muted too" notice for it, 7.28.1).
    func willRestore(from device: AudioDeviceID) -> Bool {
        guard let pinned = pinnedUID else { return false }
        return decision(for: device, pinned: pinned)
    }

    private func decision(for device: AudioDeviceID, pinned: String) -> Bool {
        let uid = AOMCoreAudio.string(device, kAudioDevicePropertyDeviceUID)
        let transport: UInt32 = AOMCoreAudio.get(device, kAudioDevicePropertyTransportType) ?? 0
        let available = AudioOutputService.inputDevices().contains { $0.uid == pinned }
        return Self.shouldRestore(currentUID: uid, currentTransport: transport, pinnedUID: pinned, pinnedAvailable: available)
            && throttle.allows(now: ProcessInfo.processInfo.systemUptime)
    }

    private func enforce() {
        guard let pinned = pinnedUID, let current = AudioOutputService.defaultInputDeviceID(),
              decision(for: current, pinned: pinned) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard AudioOutputService.selectInput(uid: pinned) else { return }
        let name = AudioOutputService.inputDevices().first { $0.uid == pinned }?.name ?? "your microphone"
        // 7.28.1 (check 6): macOS choosing the headset again and again would
        // turn this into a tug of war; after three in 20 s it rests a minute.
        if throttle.record(now: now) {
            GestureHUD.shared.show(title: "Microphone not kept", detail: "macOS keeps choosing the headset; trying again in a minute",
                                   icon: "mic.slash")
            // 9.3.1: the input may stay on the headset, and then nothing
            // tells of a change that would have it looked at again.
            DispatchQueue.main.asyncAfter(deadline: .now() + MicrophonePinThrottle.rest + 1) {
                MainActor.assumeIsolated { MicrophonePin.shared.enforce() }
            }
        } else {
            GestureHUD.shared.show(title: "Microphone kept", detail: "Input back on \(name)", icon: "mic")
        }
    }

    /// Pure: switch back only when a Bluetooth device took the input and the
    /// chosen microphone is still there.
    nonisolated static func shouldRestore(currentUID: String, currentTransport: UInt32, pinnedUID: String, pinnedAvailable: Bool) -> Bool {
        guard pinnedAvailable, currentUID != pinnedUID else { return false }
        return currentTransport == kAudioDeviceTransportTypeBluetooth || currentTransport == kAudioDeviceTransportTypeBluetoothLE
    }
}

/// 7.28.1 (check 6): at most three restores in 20 s, then a minute's rest.
/// Pure; main thread.
struct MicrophonePinThrottle: Equatable {
    static let window: TimeInterval = 20
    static let limit = 3
    static let rest: TimeInterval = 60
    private(set) var restores: [TimeInterval] = []
    private(set) var restingUntil: TimeInterval = -.infinity

    func allows(now: TimeInterval) -> Bool { now >= restingUntil }

    /// Records one restore; true when it was the one that starts a rest.
    mutating func record(now: TimeInterval) -> Bool {
        restores = restores.filter { now - $0 < Self.window } + [now]
        guard restores.count >= Self.limit else { return false }
        restores.removeAll()
        restingUntil = now + Self.rest
        return true
    }
}
