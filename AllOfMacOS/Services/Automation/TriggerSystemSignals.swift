import AOMCore
import Foundation
import AppKit
import CoreAudio
import CoreWLAN
import IOKit
import IOKit.usb
import IOBluetooth
import Combine

// MARK: - Signals

/// A normalized system event. Live providers translate OS callbacks into these;
/// tests construct them directly, so no real sleep / USB / Bluetooth / Wi-Fi is
/// ever involved in verification.
enum SystemSignal: Equatable {
    case hid(vendorID: Int, productID: Int, usagePage: Int, usage: Int, value: Int)
    case midi(device: String, status: Int, channel: Int, number: Int, value: Int)
    /// Force Touch pressure as AppKit reports it: stage 0 (none), 1 (click)
    /// or 2 (deep press), and the pressure within that stage (0…1).
    case forceTouch(stage: Int, pressure: Double)
    case gamepad(device: String, control: String, pressed: Bool)
    case willSleep, didWake
    case appActivated(bundleID: String)
    case appDeactivated(bundleID: String)
    case screensaver(started: Bool)
    case spaceChanged
    /// One power snapshot. Either field may be unavailable during a transition.
    case battery(percent: Int?, onAC: Bool? = nil)
    /// Current SSID; "" = connected but the name is unreadable (no Location
    /// permission); nil = not connected. A reading, not a transition.
    case wifi(ssid: String?)
    case usb(name: String, connected: Bool)
    case bluetooth(name: String, connected: Bool)
    case inputSourceChanged
    case audioOutputChanged
    case clipboardChanged
    case fileChanged(path: String)
    case variable(name: String, value: String)
    /// Pointer position in AppKit screen coordinates (origin bottom-left).
    case pointer(CGPoint)
    /// 7.22: the default input device started or stopped running (a change,
    /// never the first reading).
    case microphone(active: Bool)
    /// 9.4: a camera turned on, or the last one off (a change, never the first reading).
    case camera(active: Bool)
    /// 9.5: "" for the first app of all, or the last.
    case appSound(bundleID: String, playing: Bool)
    /// 7.22: a watched text was not on screen at the last check and now is.
    case screenTextAppeared(text: String, area: ScreenTextArea = .display)
}

/// The independent OS observers a set of triggers needs. A preset only pays for
/// the sources its triggers actually use.
enum SignalSource: Hashable {
    case midi, gamepad, forceTouch
    case hid(Set<GenericHIDFilter>)
    case sleepWake, appFocus, screensaver, space, battery, wifi, usb, bluetooth
    case inputSource, audioOutput, clipboard, variables, pointer
    case files(Set<String>)
    case microphone, camera, appSound
    /// The texts to watch for, checked every `interval` seconds.
    case screenText(Set<String>, interval: Int, area: ScreenTextArea = .display)

    /// The sources required by a collection of trigger kinds.
    static func needs(for kinds: [SystemTriggerKind]) -> Set<SignalSource> {
        var out = Set<SignalSource>()
        var paths = Set<String>()
        var hidFilters = Set<GenericHIDFilter>()
        var screenTexts: [ScreenTextArea: Set<String>] = [:]
        var screenIntervals: [ScreenTextArea: Int] = [:]
        for kind in kinds {
            switch kind {
            case .hidInput(let vendor, let product, _, _, _, _):
                if (1...65535).contains(vendor), (1...65535).contains(product) { hidFilters.insert(GenericHIDFilter(vendorID: vendor, productID: product)) }
            case .midiMessage: out.insert(.midi)
            case .forceTouchStage: out.insert(.forceTouch)
            case .gamepadButton: out.insert(.gamepad)
            case .systemWillSleep, .systemDidWake: out.insert(.sleepWake)
            case .appActivated, .appDeactivated: out.insert(.appFocus)
            case .screensaverStarted, .screensaverStopped: out.insert(.screensaver)
            case .activeSpaceChanged: out.insert(.space)
            case .batteryBelow, .batteryAbove, .powerSourceChanged: out.insert(.battery)
            case .wifiConnected, .wifiDisconnected: out.insert(.wifi)
            case .usbConnected, .usbDisconnected: out.insert(.usb)
            case .bluetoothConnected, .bluetoothDisconnected: out.insert(.bluetooth)
            case .inputSourceChanged: out.insert(.inputSource)
            case .audioOutputChanged: out.insert(.audioOutput)
            case .clipboardChanged: out.insert(.clipboard)
            case .variableChanged: out.insert(.variables)
            case .screenCornerHover, .screenEdgeHover: out.insert(.pointer)
            case .fileDidChange(let path):
                if let normalized = TriggerSystemPaths.normalized(path) { paths.insert(normalized) }
            case .microphoneInUse: out.insert(.microphone)
            case .cameraInUse: out.insert(.camera)
            case .appSound: out.insert(.appSound)
            case .screenTextAppears(let text, let interval), .screenTextAppearsIn(let text, let interval, _):
                let wanted = ScreenTextWatchSet.normalized(text)
                guard !wanted.isEmpty else { break }
                var area = ScreenTextArea.display
                if case .screenTextAppearsIn(_, _, let chosen) = kind { area = chosen }
                screenTexts[area, default: []].insert(wanted)
                screenIntervals[area] = min(screenIntervals[area] ?? SystemTriggerKind.screenTextIntervalRange.upperBound,
                                            max(SystemTriggerKind.screenTextIntervalRange.lowerBound, interval))
            default: break
            }
        }
        if !paths.isEmpty { out.insert(.files(paths)) }
        for (area, texts) in screenTexts {
            out.insert(.screenText(texts, interval: screenIntervals[area] ?? SystemTriggerKind.screenTextIntervalRange.upperBound, area: area))
        }
        if !hidFilters.isEmpty { out.insert(.hid(hidFilters)) }
        return out
    }
}

enum TriggerSystemPaths {
    /// Absolute, symlink-free path, or nil when the input is not an absolute path.
    static func normalized(_ path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") || trimmed.hasPrefix("~"), !trimmed.contains("\0") else { return nil }
        return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

/// Starts and stops OS observers. The monitor owns exactly one.
protocol SystemSignalProvider: AnyObject {
    func start(_ needs: Set<SignalSource>, emit: @escaping (SystemSignal) -> Void)
    func stop()
}

// MARK: - Pure matching

enum SystemSignalMatcher {
    /// Case-insensitive substring filter; an empty filter matches everything.
    static func nameMatches(_ filter: String, _ name: String) -> Bool {
        let wanted = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        if wanted.hasPrefix("regex:") { return regexMatches(String(wanted.dropFirst(6)), name) }
        return wanted.isEmpty || name.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func networkMatches(_ filter: String, _ name: String) -> Bool {
        if filter.hasPrefix("regex:") { return regexMatches(String(filter.dropFirst(6)), name) }
        return filter.isEmpty || filter.caseInsensitiveCompare(name) == .orderedSame
    }
    private static func regexMatches(_ pattern: String, _ name: String) -> Bool {
        guard pattern.count <= 256, name.count <= 1024,
              let regex = AOMRegexCache.userRegex(pattern, options: [.caseInsensitive]) else { return false }
        return regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// MIDI matching for discrete triggers and value bindings alike. A
    /// negative number matches any note, controller or program; Channel
    /// Pressure and Pitch Bend have no number; Program Change has no value
    /// range. Value bindings pass `checkValue: false`, because their input
    /// range, not the trigger's value filter, decides what the value does.
    static func midiMatches(_ kind: SystemTriggerKind, device: String, status: Int, channel: Int,
                            number: Int, value: Int, checkValue: Bool = true) -> Bool {
        guard case .midiMessage(let filter, let wantedStatus, let wantedChannel, let wantedNumber, let low, let high) = kind,
              wantedStatus == status, wantedChannel == 0 || wantedChannel == channel,
              nameMatches(filter, device) else { return false }
        let type = MIDIMessageType(rawValue: status)
        if type?.hasNumber ?? true, wantedNumber >= 0, wantedNumber != number { return false }
        guard checkValue, type != .programChange else { return true }
        return (low...max(low, high)).contains(value)
    }

    /// Stateless match of a signal against a kind. Stateful kinds (battery
    /// thresholds, Wi-Fi transitions, variable changes, hover) are resolved by
    /// the monitor before it builds the signal it passes here.
    static func matches(_ kind: SystemTriggerKind, _ signal: SystemSignal) -> Bool {
        switch (kind, signal) {
        case (.hidInput(let vendor, let product, let page, let usage, let low, let high),
              .hid(let actualVendor, let actualProduct, let actualPage, let actualUsage, let value)):
            return vendor == actualVendor && product == actualProduct && page == actualPage && usage == actualUsage && (low...max(low, high)).contains(value)
        case (.midiMessage, .midi(let device, let status, let channel, let number, let value)):
            return midiMatches(kind, device: device, status: status, channel: channel, number: number, value: value)
        case (.gamepadButton(let filter, let control, let pressed), .gamepad(let device, let actualControl, let actualPressed)):
            return nameMatches(filter, device) && control == actualControl && pressed == actualPressed
        case (.systemWillSleep, .willSleep), (.systemDidWake, .didWake): return true
        case (.appActivated(let id), .appActivated(let actual)): return id.isEmpty || id == actual
        case (.appDeactivated(let id), .appDeactivated(let actual)): return id.isEmpty || id == actual
        case (.screensaverStarted, .screensaver(let started)): return started
        case (.screensaverStopped, .screensaver(let started)): return !started
        case (.activeSpaceChanged, .spaceChanged), (.inputSourceChanged, .inputSourceChanged),
             (.audioOutputChanged, .audioOutputChanged), (.clipboardChanged, .clipboardChanged): return true
        case (.usbConnected(let f), .usb(let n, true)), (.usbDisconnected(let f), .usb(let n, false)): return nameMatches(f, n)
        case (.bluetoothConnected(let f), .bluetooth(let n, true)),
             (.bluetoothDisconnected(let f), .bluetooth(let n, false)): return nameMatches(f, n)
        case (.fileDidChange(let path), .fileChanged(let changed)):
            return TriggerSystemPaths.normalized(path) == changed
        case (.microphoneInUse(let wanted), .microphone(let active)), (.cameraInUse(let wanted), .camera(let active)): return wanted == active
        case (.appSound(let id, let wanted), .appSound(let actual, let playing)): return id == actual && wanted == playing
        case (.screenTextAppears(let text, _), .screenTextAppeared(let seen, .display)):
            return ScreenTextWatchSet.normalized(text) == seen
        case (.screenTextAppearsIn(let text, _, let area), .screenTextAppeared(let seen, let where_)):
            return area == where_ && ScreenTextWatchSet.normalized(text) == seen
        default: return false
        }
    }
}

/// Tracks stateful readings and reports only transitions, so a trigger fires
/// when something *changes* rather than on every reading.
struct SystemTransitionTracker {
    private var belowState: [UUID: Bool] = [:]
    private var aboveState: [UUID: Bool] = [:]
    private var lastSSID: String??
    private var variableValues: [String: String] = [:]

    mutating func reset() { self = SystemTransitionTracker() }

    /// Ids whose battery rule just became true. The first reading only records
    /// the baseline, so launching AOM at 15% does not fire "below 20%".
    mutating func batteryTransitions(percent: Int, entries: [(id: UUID, kind: SystemTriggerKind)]) -> [UUID] {
        var fired: [UUID] = []
        for entry in entries {
            switch entry.kind {
            case .batteryBelow(let limit):
                let now = percent < limit
                if let was = belowState[entry.id], !was, now { fired.append(entry.id) }
                belowState[entry.id] = now
            case .batteryAbove(let limit):
                let now = percent > limit
                if let was = aboveState[entry.id], !was, now { fired.append(entry.id) }
                aboveState[entry.id] = now
            default: break
            }
        }
        return fired
    }

    enum WiFiTransition: Equatable { case connected(ssid: String), disconnected(ssid: String) }

    /// Converts a Wi-Fi reading into connect/disconnect events. `ssid` "" means
    /// connected to an unreadable network; nil means not connected. The first
    /// reading is only a baseline. Switching networks reports a disconnect from
    /// the old one followed by a connect to the new one.
    mutating func wifiTransitions(_ ssid: String?) -> [WiFiTransition] {
        defer { lastSSID = .some(ssid) }
        guard let previous = lastSSID, previous != ssid else { return [] }
        var events: [WiFiTransition] = []
        if let old = previous { events.append(.disconnected(ssid: old)) }
        if let new = ssid { events.append(.connected(ssid: new)) }
        return events
    }

    /// Records a variable assignment; true only when the value actually changed.
    mutating func variableChanged(name: String, value: String, seed: String?) -> Bool {
        let previous = variableValues[name] ?? seed
        variableValues[name] = value
        return previous != value
    }
    mutating func seedVariable(_ name: String, value: String?) { if let value { variableValues[name] = value } }
}

// MARK: - Screen hover

/// Corner / edge hover with dwell time. Pure: it is given pointer positions,
/// screen frames and timestamps.
struct ScreenHoverRecognizer {
    enum Zone: Hashable {
        case corner(ScreenCorner, dwellMs: Int)
        case edge(ScreenEdge, dwellMs: Int, minDistance: Int)
    }
    /// Corner hot square, in px. Corners are generous because overshoot is the norm.
    static let cornerSize: CGFloat = 6

    private let zones: Set<Zone>
    private var since: [Zone: TimeInterval] = [:]
    private var fired = Set<Zone>()

    init(zones: Set<Zone>) { self.zones = zones }

    var nextDeadline: TimeInterval? {
        since.filter { !fired.contains($0.key) }.map { $0.value + Self.dwell($0.key) }.min()
    }
    static func dwell(_ zone: Zone) -> TimeInterval {
        switch zone {
        case .corner(_, let ms), .edge(_, let ms, _): return Double(max(0, ms)) / 1000
        }
    }

    /// Whether `point` is inside `zone` on any of `screens`.
    static func contains(_ zone: Zone, point: CGPoint, screens: [CGRect]) -> Bool {
        for frame in screens where frame.insetBy(dx: -1, dy: -1).contains(point) {
            let left = point.x - frame.minX, right = frame.maxX - point.x
            let bottom = point.y - frame.minY, top = frame.maxY - point.y
            switch zone {
            case .corner(let corner, _):
                let isInside: Bool
                switch corner {
                case .topLeft: isInside = max(left, top) <= cornerSize
                case .topRight: isInside = max(right, top) <= cornerSize
                case .bottomLeft: isInside = max(left, bottom) <= cornerSize
                case .bottomRight: isInside = max(right, bottom) <= cornerSize
                }
                if isInside { return true }
            case .edge(let edge, _, let distance):
                let d = CGFloat(min(max(distance, 0), 500))
                // Corners belong to corner triggers.
                if min(left, right) <= cornerSize, min(bottom, top) <= cornerSize { continue }
                let near: Bool, probe: CGPoint
                switch edge {
                case .left: near = left <= d; probe = CGPoint(x: point.x - d - 2, y: point.y)
                case .right: near = right <= d; probe = CGPoint(x: point.x + d + 2, y: point.y)
                case .bottom: near = bottom <= d; probe = CGPoint(x: point.x, y: point.y - d - 2)
                case .top: near = top <= d; probe = CGPoint(x: point.x, y: point.y + d + 2)
                }
                // A border shared with another display is not the edge of the desktop.
                if near, !screens.contains(where: { $0 != frame && $0.contains(probe) }) { return true }
            }
        }
        return false
    }

    mutating func move(to point: CGPoint, screens: [CGRect], now: TimeInterval) {
        for zone in zones {
            if Self.contains(zone, point: point, screens: screens) {
                if since[zone] == nil { since[zone] = now }
            } else if !since.isEmpty, since.removeValue(forKey: zone) != nil {
                fired.remove(zone)
            }
        }
    }

    /// Zones whose dwell has elapsed; each fires once until the pointer leaves it.
    mutating func poll(now: TimeInterval) -> [Zone] {
        var out: [Zone] = []
        for (zone, start) in since where !fired.contains(zone) && now - start >= Self.dwell(zone) - 1e-6 {
            fired.insert(zone); out.append(zone)
        }
        return out
    }

    mutating func reset() { since.removeAll(); fired.removeAll() }
}

// MARK: - Live provider

/// A restarted HAL can reuse a handle or give the same output a new one.
/// Only the default-device callback can confirm a transition to no output;
/// a wake snapshot may simply be too early for the devices to be back.
struct AudioOutputTurns {
    private var last: AudioOutputOrigin?

    mutating func changed(to next: AudioOutputOrigin?, recovering: Bool = false) -> Bool {
        guard let next, !recovering || next.device != nil else { return false }
        defer { self.last = next }
        guard let last else { return false }
        return last.device?.uid != next.device?.uid
    }
}

/// Real OS observers. Each source is installed only when requested and removed
/// on `stop()`. Nothing here is exercised by tests (they inject a fake provider).
final class LiveSystemSignalProvider: SystemSignalProvider {
    private var emit: ((SystemSignal) -> Void)?
    private var hidMonitor: GenericHIDInputMonitor?
    private var midiMonitor: MIDIInputMonitor?
    private var forceTouchMonitor: ForceTouchPressureMonitor?
    private var gamepadMonitor: GamepadInputMonitor?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []
    private var inputSourceToken: UUID?
    private var defaultsToken: NSObjectProtocol?
    private var batterySource: UUID? // 7.27: AOMPowerSourceMonitor token (weak, no unretained pointer)
    private var wifiDelegate: WiFiDelegate?
    private var usbWatch: AOMDeviceWatch?
    private var bluetoothTokens: [IOBluetoothUserNotification] = []
    private var bluetoothDisconnectTokens: [String: IOBluetoothUserNotification] = [:]
    private var audioListener: AOMPropertyListener?
    /// The listener that counts; see `observeAudioOutput`.
    private var audioListening = 0
    private var audioRecovery: AnyCancellable?
    private var audioTurns = AudioOutputTurns()
    private var fileWatchers: [String: ResilientFileWatcher] = [:]
    private var clipboardSink: AnyCancellable?
    private var pointerMonitors: [Any] = []
    private var lastVariableSnapshot: [String: String] = [:]
    private var microphoneWatcher: MicrophoneActivityWatcher?
    private var cameraWatch: AOMCameraWatch?
    private var soundTrigger: AppSoundTrigger?
    private var screenTextWatchers: [ScreenTextWatcher] = []

    func start(_ needs: Set<SignalSource>, emit: @escaping (SystemSignal) -> Void) {
        stop()
        self.emit = emit
        for need in needs {
            switch need {
            case .hid(let filters):
                let monitor = GenericHIDInputMonitor(filters: filters) { [weak self] in self?.send($0) }; hidMonitor = monitor; monitor.start()
            case .midi:
                let monitor = MIDIInputMonitor { [weak self] in self?.send($0) }; midiMonitor = monitor; monitor.start()
            case .forceTouch:
                let monitor = ForceTouchPressureMonitor { [weak self] in self?.send($0) }; forceTouchMonitor = monitor; monitor.start()
            case .gamepad:
                let monitor = GamepadInputMonitor { [weak self] in self?.send($0) }; gamepadMonitor = monitor; monitor.start()
            case .sleepWake: observeSleepWake()
            case .appFocus: observeAppFocus()
            case .screensaver: observeScreensaver()
            case .space: observeSpace()
            case .battery: observeBattery()
            case .wifi: observeWiFi()
            case .usb: observeUSB()
            case .bluetooth: observeBluetooth()
            case .inputSource: observeInputSource()
            case .audioOutput: observeAudioOutput()
            case .clipboard: observeClipboard()
            case .variables: observeVariables()
            case .pointer: observePointer()
            case .files(let paths): paths.forEach(watch)
            case .microphone:
                let watcher = MicrophoneActivityWatcher { [weak self] in self?.send(.microphone(active: $0)) }
                microphoneWatcher = watcher; watcher.start()
            case .camera:
                AOMMain.now { [weak self] in self?.cameraWatch = AOMCameraWatch { self?.send(.camera(active: $0)) } }
            case .appSound:
                AOMMain.now { [weak self] in self?.soundTrigger = AppSoundTrigger { self?.send(.appSound(bundleID: $0.bundleID, playing: $0.isPlaying)) } }
            case .screenText(let texts, let interval, let area):
                let watcher = ScreenTextWatcher(texts: texts, interval: TimeInterval(interval), area: area) { [weak self] in
                    self?.send(.screenTextAppeared(text: $0, area: area))
                }
                screenTextWatchers.append(watcher); watcher.start()
            }
        }
    }

    func stop() {
        hidMonitor?.stop(); hidMonitor = nil
        midiMonitor?.stop(); midiMonitor = nil
        forceTouchMonitor?.stop(); forceTouchMonitor = nil
        gamepadMonitor?.stop(); gamepadMonitor = nil
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceTokens.forEach(workspace.removeObserver); workspaceTokens.removeAll()
        distributedTokens.forEach(DistributedNotificationCenter.default().removeObserver); distributedTokens.removeAll()
        if let token = inputSourceToken {
            MainActor.assumeIsolated { InputSourceChangeHub.shared.unsubscribe(token) }
            inputSourceToken = nil
        }
        if let defaultsToken { NotificationCenter.default.removeObserver(defaultsToken); self.defaultsToken = nil }
        // 7.27: invalidated as well, so the C callback (which holds an
        // unretained pointer to this provider) can never fire again.
        AOMPowerSourceMonitor.shared.remove(batterySource)
        batterySource = nil
        if let wifiDelegate { CWWiFiClient.shared().delegate = nil; try? CWWiFiClient.shared().stopMonitoringAllEvents(); _ = wifiDelegate; self.wifiDelegate = nil }
        usbWatch = nil
        bluetoothTokens.forEach { $0.unregister() }; bluetoothTokens.removeAll()
        bluetoothDisconnectTokens.values.forEach { $0.unregister() }; bluetoothDisconnectTokens.removeAll()
        audioListener?.remove()
        audioListener = nil
        audioRecovery = nil
        audioTurns = AudioOutputTurns()
        audioListening += 1
        fileWatchers.values.forEach { $0.stop() }; fileWatchers.removeAll()
        clipboardSink = nil
        pointerMonitors.forEach(NSEvent.removeMonitor); pointerMonitors.removeAll()
        microphoneWatcher?.stop(); microphoneWatcher = nil
        cameraWatch = nil
        soundTrigger = nil
        screenTextWatchers.forEach { $0.stop() }; screenTextWatchers.removeAll()
        emit = nil
    }

    /// 7.27: the battery's callback holds an unretained pointer; a provider
    /// released without stop() left it pointing at freed memory.
    deinit {
        if Thread.isMainThread { stop(); return }
        // Off main, only what can be torn down from any thread now.
        AOMPowerSourceMonitor.shared.remove(batterySource)
    }

    private func send(_ signal: SystemSignal) { emit?(signal) }

    // MARK: Workspace notifications

    private func observeSleepWake() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.send(.willSleep) })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.send(.didWake) })
    }

    private func observeAppFocus() {
        let center = NSWorkspace.shared.notificationCenter
        func bundle(_ note: Notification) -> String? {
            (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
        }
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let id = bundle(note) { self?.send(.appActivated(bundleID: id)) }
        })
        workspaceTokens.append(center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let id = bundle(note) { self?.send(.appDeactivated(bundleID: id)) }
        })
    }

    private func observeSpace() {
        workspaceTokens.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.send(.spaceChanged) })
    }

    private func observeScreensaver() {
        let center = DistributedNotificationCenter.default()
        distributedTokens.append(center.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in self?.send(.screensaver(started: true)) })
        distributedTokens.append(center.addObserver(forName: NSNotification.Name("com.apple.screensaver.didstop"), object: nil, queue: .main) { [weak self] _ in self?.send(.screensaver(started: false)) })
    }

    /// 7.3: through the hub the input source badge shares, so one observer
    /// serves both (Codex 7.2.3 report).
    private func observeInputSource() {
        let token = MainActor.assumeIsolated {
            InputSourceChangeHub.shared.subscribe { [weak self] in self?.send(.inputSourceChanged) }
        }
        inputSourceToken = token
    }

    // MARK: Battery

    private func observeBattery() {
        let report = { [weak self] in
            guard let self else { return }
            let power = SystemConditions.currentPower()
            self.send(.battery(percent: power.batteryPercent, onAC: power.onAC))
        }
        batterySource = AOMPowerSourceMonitor.shared.add(report)
        report() // baseline
    }

    // MARK: Wi-Fi

    private final class WiFiDelegate: NSObject, CWEventDelegate {
        let onChange: () -> Void
        init(_ onChange: @escaping () -> Void) { self.onChange = onChange }
        func ssidDidChangeForWiFiInterface(withName interfaceName: String) { DispatchQueue.main.async(execute: onChange) }
        func linkDidChangeForWiFiInterface(withName interfaceName: String) { DispatchQueue.main.async(execute: onChange) }
    }

    private func observeWiFi() {
        let client = CWWiFiClient.shared()
        let report: () -> Void = { [weak self] in
            guard let interface = CWWiFiClient.shared().interface() else { self?.send(.wifi(ssid: nil)); return }
            // The SSID needs Location permission; without it a live link is
            // reported as connected-to-unknown ("") so "any network" works.
            if let ssid = interface.ssid() { self?.send(.wifi(ssid: ssid)) }
            else { self?.send(.wifi(ssid: interface.serviceActive() && interface.powerOn() ? "" : nil)) }
        }
        let delegate = WiFiDelegate(report)
        wifiDelegate = delegate
        client.delegate = delegate
        try? client.startMonitoringEvent(with: .ssidDidChange)
        try? client.startMonitoringEvent(with: .linkDidChange)
        report() // baseline
    }

    // MARK: USB (IOKit)

    private func observeUSB() {
        usbWatch = AOMDeviceWatch("IOUSBHostDevice") { [weak self] device, connected in
            self?.send(.usb(name: Self.usbName(device), connected: connected))
        }
    }

    private static func usbName(_ device: io_service_t) -> String {
        if let product = IORegistryEntryCreateCFProperty(device, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String { return product }
        var buffer = [CChar](repeating: 0, count: 128)
        IORegistryEntryGetName(device, &buffer)
        return String(cString: buffer)
    }

    // MARK: Bluetooth (IOBluetooth)

    /// IOBluetooth aborts the process when the app has no Bluetooth usage
    /// description, so it is only touched when that key is present.
    static var bluetoothAvailable: Bool {
        !PresetManager.isRunningTests && !PresetManager.isUIPreview &&
            Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil
    }

    private func observeBluetooth() {
        guard Self.bluetoothAvailable else {
            GestureLog.shared.logFromAnyThread("Bluetooth triggers need NSBluetoothAlwaysUsageDescription in Info.plist", level: .error)
            return
        }
        if let token = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(bluetoothDeviceConnected(_:device:))) {
            bluetoothTokens.append(token)
        }
        // Devices connected before AOM started must also emit their disconnect.
        for device in IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [] where device.isConnected() {
            watchBluetoothDisconnect(device)
        }
    }

    private func watchBluetoothDisconnect(_ device: IOBluetoothDevice) {
        guard let address = device.addressString, bluetoothDisconnectTokens[address] == nil else { return }
        bluetoothDisconnectTokens[address] = device.register(forDisconnectNotification: self, selector: #selector(bluetoothDeviceDisconnected(_:device:)))
    }

    @objc private func bluetoothDeviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? device.addressString ?? ""
        send(.bluetooth(name: name, connected: true))
        watchBluetoothDisconnect(device)
    }

    @objc private func bluetoothDeviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        if let address = device.addressString { bluetoothDisconnectTokens.removeValue(forKey: address)?.unregister() }
        send(.bluetooth(name: device.name ?? device.addressString ?? "", connected: false))
    }

    // MARK: Audio output (CoreAudio)

    private func observeAudioOutput() {
        MainActor.assumeIsolated { AudioServiceRestart.watch() }
        // A route-only trigger doesn't need every volume and mute callback.
        let mine = audioListening
        audioRecovery = NotificationCenter.default.publisher(for: AudioServiceRestart.didRestart)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.audioListening == mine else { return }
                self.bindAudioOutput()
                if self.audioTurns.changed(to: AudioOutputOrigin.current, recovering: true) { self.send(.audioOutputChanged) }
            }
        bindAudioOutput()
        _ = audioTurns.changed(to: AudioOutputOrigin.current) // new registration: baseline only
    }

    private func bindAudioOutput() {
        audioListener?.remove()
        let address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        // 9.3.1: only the listener of this start speaks. All automations register
        // again with every edit, and each one left would run the automation once more.
        let mine = audioListening
        audioListener = AOMPropertyListener(AudioObjectID(kAudioObjectSystemObject), address) { [weak self] in
            guard let self, self.audioListening == mine, self.audioTurns.changed(to: AudioOutputOrigin.current) else { return }
            self.send(.audioOutputChanged)
        }
    }

    // MARK: Clipboard (via ClipboardStore, not a second pasteboard poll)

    private func observeClipboard() {
        var newest = Date.distantPast
        clipboardSink = MainActor.assumeIsolated {
            let store = ClipboardStore.shared
            newest = store.entries.first?.lastCopiedAt ?? .distantPast
            return store.$entries.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] entries in
                // Deleting or pinning never advances the newest copy time; a capture does.
                guard let latest = entries.first?.lastCopiedAt, latest > newest else { return }
                newest = latest
                self?.send(.clipboardChanged)
            }
        }
    }

    // MARK: Variables (UserDefaults diff, so every WorkflowVariables writer is seen)

    private func observeVariables() {
        lastVariableSnapshot = Self.variableSnapshot()
        defaultsToken = NotificationCenter.default.addObserver(forName: WorkflowVariables.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let now = Self.variableSnapshot()
            for (name, value) in now where self.lastVariableSnapshot[name] != value { self.send(.variable(name: name, value: value)) }
            // 7.27: a deleted variable is a change too (to empty).
            for name in self.lastVariableSnapshot.keys where now[name] == nil { self.send(.variable(name: name, value: "")) }
            self.lastVariableSnapshot = now
        }
    }
    static func variableSnapshot() -> [String: String] {
        WorkflowVariables.snapshot()
    }

    // MARK: Files

    private func watch(_ path: String) {
        guard fileWatchers[path] == nil else { return }
        let watcher = ResilientFileWatcher(path: path) { [weak self] in self?.send(.fileChanged(path: path)) }
        fileWatchers[path] = watcher; watcher.start()
    }

    // MARK: Pointer

    private func observePointer() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            self?.send(.pointer(NSEvent.mouseLocation))
        }) { pointerMonitors.append(monitor) }
        // 9.3.1: the moves over AOM's own windows as well, which a global monitor never
        // hears: with AOM in front a corner did nothing, and one the pointer had
        // left over such a window still ran.
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            self?.send(.pointer(NSEvent.mouseLocation))
            return event
        }) { pointerMonitors.append(monitor) }
    }
}
