import AOMCore
import AppKit
import CoreAudio

@objc private protocol AOMDisplayOSD {
    @objc(showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:)
    func show(_ image: Int64, display: UInt32, priority: UInt32, fade: UInt32,
              filled: UInt32, total: UInt32, locked: Bool)
}

@MainActor
final class DisplayMediaKeys: NSObject {
    static let shared = DisplayMediaKeys()
    /// A probe has populated the existing DDC cache. Views can recheck
    /// their brightness path without starting another scan or polling.
    static let controlsDiscovered = Notification.Name("AOM.DisplayControlsDiscovered")
    private let preference = "aom.externalDisplayMediaKeys"
    var enabled: Bool { UserDefaults.standard.bool(forKey: preference) }
    private var displays: [DisplayTarget] = []
    private var output: CGDirectDisplayID?
    private var outputRoute: AudioOutputTarget?
    private var beforeMute: [String: Float] = [:]
    private var listener: AudioObjectPropertyListenerBlock?
    private var followsAudioService = false
    private let routeListenerQueue = DispatchQueue(label: "aom.audio.default-route")
    private var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    /// 7.27: a ManagedEventTap (disable, invalidate and source removal in one place).
    private var managedTap: ManagedEventTap?
    private var tap: CFMachPort? { managedTap?.port }
    private var pressed = Set<Int>()
    private var osd: NSXPCConnection?

    func start() {
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke),
            name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(invalidateRoute),
            name: NSWorkspace.willSleepNotification, object: nil)
        for name in [PermissionWatchdog.accessibilityLost, PermissionWatchdog.accessibilityRecovered] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateTap), name: name, object: nil)
        }
        listenToRoute()
        if !followsAudioService {
            followsAudioService = true
            // 9.3.1: with a restart of macOS's audio this listener is gone, and
            // a volume key acted on the output of before it.
            AudioServiceRestart.onRestart { [weak self] in
                guard let self, self.listener != nil else { return }
                self.listenToRoute()
                self.invalidateRoute()
                self.updateOutput()
            }
        }
        displays = Self.monitors()
        reconfigure()
    }

    private func listenToRoute() {
        stopListeningToRoute()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            // Advance the route epoch even if main is blocked in a driver
            // write; only the existing DDC binding update needs main.
            AudioOutputService.invalidateOutputRoute()
            DispatchQueue.main.async { self?.updateOutput() }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, routeListenerQueue, block) == noErr {
            listener = block
        }
    }

    private func stopListeningToRoute() {
        guard let listener else { return }
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, routeListenerQueue, listener)
        self.listener = nil
    }

    func stop() {
        probe?.cancel()
        probe = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        stopListeningToRoute()
        removeTap()
        MonitorControls.shared.reset(displays: []) {}
        osd?.invalidate()
        osd = nil
    }

    @objc func setEnabled(_ sender: NSMenuItem) {
        guard let requested = sender.representedObject as? Bool else { return }
        UserDefaults.standard.set(requested, forKey: preference)
        updateTap()
    }

    @objc private func invalidateRoute() { AudioOutputService.invalidateOutputRoute() }

    @objc private func screensChanged() { follow(woke: false) }
    @objc private func woke() { follow(woke: true) }

    private static func monitors() -> [DisplayTarget] { DisplayControlService.displays().filter { !$0.isBuiltIn } }

    /// Whether these are the same monitors, whatever else about the screens
    /// is new: macOS says they changed for a moved Dock too.
    nonisolated static func same(_ a: [DisplayTarget], _ b: [DisplayTarget]) -> Bool {
        let keys = { (list: [DisplayTarget]) in Set(list.map { "\($0.displayID) \($0.id)" }) }
        return a.count == b.count && keys(a) == keys(b)
    }

    /// 9.2: the monitors are asked what they can do when they are others than
    /// before, or after a wake, and once for all the notices of one change.
    /// Each notice asked them again: a fifth of a second and more on the
    /// monitor's slow bus, which threw away a level on its way there.
    private func follow(woke: Bool) {
        // A same-UID output can retain its handle across display reset/wake.
        invalidateRoute()
        let next = Self.monitors(), last = displays
        for old in last where !next.contains(where: { $0.displayID == old.displayID && $0.id == old.id }) {
            DisplayControlService.discardSoftwareDim(old.displayID)
        }
        displays = next
        guard woke || !Self.same(last, next) else { return }
        mayAskAgain = true
        reconfigure(after: 0.5)
    }

    private var probe: DispatchWorkItem?
    /// A monitor that is still waking up doesn't answer; one more try is made
    /// when none did.
    private var mayAskAgain = false

    private func reconfigure(after delay: TimeInterval) {
        probe?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.reconfigure() } }
        probe = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func reconfigure() {
        output = nil
        MonitorControls.shared.reset(displays: displays.map(\.displayID)) { [weak self] in
            self?.updateOutput()
            self?.updateTap()
            NotificationCenter.default.post(name: DisplayMediaKeys.controlsDiscovered, object: nil)
            self?.askAgainIfSilent()
        }
        updateTap()
    }

    private func askAgainIfSilent() {
        let controls = MonitorControls.shared
        guard mayAskAgain, !displays.isEmpty, displays.allSatisfy({ display in
            !controls.discoveryPending(display.displayID)
                && !MonitorVCP.allCases.contains { controls.supports(display.displayID, $0) }
        }) else { return }
        mayAskAgain = false
        reconfigure(after: 4)
    }

    private func updateOutput() {
        let route = AudioOutputTarget.current
        defer { MonitorControls.shared.bindOutput(device: route?.id ?? 0, uid: route?.uid ?? "", display: output) }
        output = nil
        outputRoute = nil
        guard let route else { return }
        let device = route.id
        let uid = route.uid
        let transport = AudioOutputRestore.transportType(of: device)
        guard transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort,
              AudioOutputService.volumeProperty(device) == nil else { return }
        let name = AudioOutputRestore.name(of: device)
        guard let target = Self.monitor(for: uid, name: name, displays: displays),
              MonitorControls.shared.level(target.displayID, .volume) != nil,
              route.isCurrent else { return }
        // Discovery is read-only. Reconnecting is not a request to replay
        // the last (possibly much louder) level from before disconnection.
        output = target.displayID
        outputRoute = route
    }

    /// A lone display can be unrelated to an HDMI audio receiver. Prefer a
    /// matching display UUID; otherwise require one unambiguous name.
    nonisolated static func monitor(for uid: String, name: String, displays: [DisplayTarget]) -> DisplayTarget? {
        guard !uid.isEmpty else { return nil }
        let exact = displays.filter { !$0.id.isEmpty && uid.localizedCaseInsensitiveContains($0.id) }
        if !exact.isEmpty { return exact.count == 1 ? exact.first : nil }
        guard !name.isEmpty else { return nil }
        let named = displays.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return named.count == 1 ? named.first : nil
    }

    private func removeTap() {
        managedTap?.invalidate()
        managedTap = nil
        pressed.removeAll()
    }

    @objc private func updateTap() {
        guard enabled, !displays.isEmpty, AXIsProcessTrusted() else { removeTap(); return }
        guard tap == nil else { return }
        let mask = CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue
        managedTap = ManagedEventTap(location: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                     mask: mask, callback: { _, type, event, _ in
            MainActor.assumeIsolated {
                let keys = DisplayMediaKeys.shared
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    keys.pressed.removeAll()
                    if let tap = keys.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                } else if let key = NSEvent(cgEvent: event), key.type == .systemDefined,
                          key.subtype.rawValue == 8, keys.handle(key) { return nil }
                return Unmanaged.passUnretained(event)
            }
        })
    }

    private func handle(_ event: NSEvent) -> Bool {
        let key = (event.data1 >> 16) & 0xffff
        let state = (event.data1 >> 8) & 0xff
        if state == 0x0b { return pressed.remove(key) != nil }
        guard state == 0x0a, [0, 1, 2, 3, 7].contains(key),
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              AutomationGate.allows(.keyboard) else { return false }
        if key == 2 || key == 3 {
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
                  let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  displays.contains(where: { $0.displayID == number.uint32Value }),
                  !DisplayControlService.hasNativeBrightness(number.uint32Value),
                  adjustBrightness(number.uint32Value, up: key == 2) else { return false }
        } else {
            guard let display = displays.first(where: { $0.displayID == output }),
                  let route = outputRoute,
                  let level = AudioOutputService.monitorVolume(route) else { return false }
            if key == 7 && event.data1 & 1 != 0 { return pressed.contains(key) }
            let target: Float
            if key == 7 {
                if level > 0 { beforeMute[route.uid] = level; target = 0 }
                else if let saved = beforeMute[route.uid] { target = saved }
                else { return false }
            } else {
                target = min(1, max(0, level + (key == 0 ? 1 : -1) / Float(16)))
            }
            guard setVolume(display, target, feedback: true, manualFor: route) else { return false }
        }
        pressed.insert(key)
        return true
    }

    func setOutputVolume(target: AudioOutputTarget, level: Float, isCurrent: @escaping () -> Bool,
                         completion: @escaping (Bool) -> Void) {
        guard outputRoute == target, isCurrent(),
              let display = displays.first(where: { $0.displayID == output }),
              MonitorControls.shared.outputLevel(device: target.id, uid: target.uid) != nil,
              setVolume(display, level, feedback: false, manualFor: target,
                        verifyOutput: isCurrent, completion: completion) else {
            completion(false)
            return
        }
    }

    @discardableResult
    func setVolume(_ display: DisplayTarget, _ level: Float, feedback: Bool,
                   manualFor route: AudioOutputTarget? = nil, verifyOutput: (() -> Bool)? = nil,
                   completion: ((Bool) -> Void)? = nil) -> Bool {
        let epoch = AudioOutputService.outputRouteGeneration
        let verify: (() -> Bool)? = verifyOutput ?? route.map { target in
            { AudioOutputService.outputRouteGeneration == epoch && target.isCurrent &&
              AudioOutputService.outputRouteGeneration == epoch }
        }
        return MonitorControls.shared.request(display.displayID, .volume, level, verifyOutput: verify) { [weak self] result in
            let ok = result == .applied && verify?() != false
            defer { completion?(ok) }
            guard let self, result != .cancelled else { return }
            AudioEventLog.shared.record(.displayVolume, source: display.id, value: Int64((level * 100).rounded()),
                                        detail: ok ? "DDC" : "DDC write failed")
            guard ok else { return }
            if let route { AudioOutputService.monitorVolumeApplied(route) }
            if feedback { self.show(level > 0 ? 3 : 4, display.displayID, level) }
        }
    }

    private func adjustBrightness(_ id: CGDirectDisplayID, up: Bool) -> Bool {
        let gain = DisplayControlService.softwareDim(id) ?? 1
        let operation = MonitorBrightnessStep.next(hardware: MonitorControls.shared.level(id, .brightness),
                                                  gain: gain, up: up)
        switch operation {
        case .gamma(let next):
            guard DisplayControlService.setSoftwareDim(id, next) else { return false }
            show(1, id, next)
            return true
        case .brightness(let level):
            return DisplayControlService.setBrightness(id, level) { [weak self] ok in
                if ok { self?.show(1, id, level) }
            }
        }
    }

    private func show(_ image: Int64, _ id: CGDirectDisplayID, _ level: Float) {
        guard level.isFinite, (0...1).contains(level) else { return }
        if osd == nil {
            let connection = NSXPCConnection(machServiceName: "com.apple.OSDUIHelper", options: [])
            connection.remoteObjectInterface = NSXPCInterface(with: AOMDisplayOSD.self)
            connection.invalidationHandler = { [weak self, weak connection] in
                DispatchQueue.main.async { if self?.osd === connection { self?.osd = nil } }
            }
            osd = connection
            connection.resume()
        }
        // Do not show AOM feedback in addition to the system OSD. Only
        // reuse the existing error/unavailable fallback, for this display.
        let percent = Int((level * 100).rounded())
        let isBrightness = image == 1
        let fallback = { [weak self] in
            DispatchQueue.main.async {
                guard self?.displays.contains(where: { $0.displayID == id }) == true else { return }
                GestureHUD.shared.show(title: isBrightness ? "Brightness" : "Volume", detail: "\(percent)%",
                                       kind: isBrightness ? .brightness : .volume,
                                       value: Double(level), target: .display(id))
            }
        }
        guard let proxy = osd?.remoteObjectProxyWithErrorHandler({ [weak connection = osd] _ in
            connection?.invalidate()
            fallback()
        }) as? AOMDisplayOSD else { fallback(); return }
        proxy.show(image, display: id, priority: 500, fade: 1000, filled: UInt32(percent), total: 100, locked: false)
    }
}
