import AOMCore
import AppKit
import Combine
import IOKit.pwr_mgt
import IOKit.ps

/// Amphetamine / KeepingYouAwake parity: keeps the Mac (optionally the
/// display) awake with a power assertion while enabled. A duration turns the
/// assertion off by itself — IOPMAssertionCreateWithDescription releases it at
/// the deadline, so no timer has to survive sleep or relaunch.
///
/// Lifecycle rules (audited 2026-10-25):
/// - `start` always replaces: a live session switches duration, and a session
///   whose deadline already passed is cleaned up before the new one is created.
/// - `isActive` stops reporting true at the deadline even though the app-side
///   ID is still around; `stop`/Turn Off is always offered while an assertion
///   exists so the user can always clear the state.
@MainActor
final class KeepAwakeService: ObservableObject {
    static let shared = KeepAwakeService()

    struct Assertion: Equatable {
        let id: IOPMAssertionID
        let minutes: Int?
        let keepDisplay: Bool
        let endsAt: Date?
    }

    /// Test seam: creates a power assertion. The default talks to IOKit; tests
    /// substitute a fake and observe create/release pairs.
    var createAssertion: (@MainActor (Int?, Bool) -> Assertion?) = { minutes, keepDisplay in
        let type = (keepDisplay ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        var id: IOPMAssertionID = 0
        let result: IOReturn
        var endsAt: Date?
        if let minutes, minutes > 0 {
            endsAt = Date().addingTimeInterval(TimeInterval(minutes) * 60)
            result = IOPMAssertionCreateWithDescription(type, "All of MacOS Keep Awake" as CFString,
                                                        "AOM keeps the Mac awake" as CFString, nil, nil,
                                                        TimeInterval(minutes * 60),
                                                        kIOPMAssertionTimeoutActionRelease as CFString,
                                                        &id)
        } else {
            result = IOPMAssertionCreateWithName(type, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "All of MacOS Keep Awake" as CFString, &id)
        }
        guard result == kIOReturnSuccess, id != 0 else { return nil }
        return Assertion(id: id, minutes: minutes, keepDisplay: keepDisplay, endsAt: endsAt)
    }

    /// Test seam: releases a previously created assertion.
    var releaseAssertion: (@MainActor (IOPMAssertionID) -> Void) = { IOPMAssertionRelease($0) }

    var blockedBatteryPercent: () -> Int? = {
        let floor = KeepAwakeRules.shared.batteryFloor
        guard floor > 0, let battery = SystemStatus.battery(),
              KeepAwakeRules.shouldStopForBattery(floor: floor, percent: battery.percent, onBattery: !battery.onPower) else { return nil }
        return battery.percent
    }

    /// 7.69 (Ghidra spec #3, as KeepingYouAwake): Low Power Mode ends a
    /// session and refuses a new one while the rule is on.
    var blockedByLowPower: () -> Bool = {
        KeepAwakeRules.shared.stopsInLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    @Published private(set) var current: Assertion?

    /// Why the current assertion exists: the user, or a rule that also ends it.
    enum Origin: Equatable { case manual, externalDisplay }
    @Published private(set) var origin: Origin = .manual

    /// False again as soon as a timed assertion passes its deadline — the
    /// system releases it, so the menus must not keep advertising an active pin.
    var isActive: Bool {
        guard let current else { return false }
        if let endsAt = current.endsAt, endsAt <= Date() { return false }
        return true
    }

    var currentMinutes: Int? { current?.minutes }
    var endsAt: Date? { current?.endsAt }

    /// Use the assertion's actual deadline; the last partial minute is
    /// still one minute, and an expired or indefinite session has no count.
    nonisolated static func remainingMinutes(until end: Date?, now: Date) -> Int? {
        guard let end else { return nil }
        let seconds = end.timeIntervalSince(now)
        guard seconds.isFinite, seconds > 0 else { return nil }
        return Int(min((seconds / 60).rounded(.up), Double(Int.max / 2)))
    }

    var remainingDescription: String? {
        guard let endsAt, isActive else { return isActive ? "until turned off" : nil }
        // 7.27: the end time only; an interval formatter wrote "until 2:00 PM – 3:00 PM".
        return "until " + endsAt.formatted(date: .omitted, time: .shortened)
    }

    @discardableResult
    func toggle(minutes: Int?, keepDisplay: Bool) -> Bool {
        if isActive { stop(); return true }
        return start(minutes: minutes, keepDisplay: keepDisplay)
    }

    @discardableResult
    func start(minutes: Int?, keepDisplay: Bool, origin: Origin = .manual) -> Bool {
        // 9.3.1: said as refusals. As completions they weren't shown at all
        // with the default feedback: the key did nothing, and no word why.
        if let percent = blockedBatteryPercent() {
            clearCurrent()
            GestureHUD.shared.show(title: "Keep Awake Didn't Start", detail: "Battery at \(percent)%", kind: .failure)
            return false
        }
        if blockedByLowPower() {
            clearCurrent()
            GestureHUD.shared.show(title: "Keep Awake Didn't Start", detail: "Low Power Mode is on", kind: .failure)
            return false
        }
        // Acquire the replacement first so a refusal leaves a live session intact.
        guard let assertion = createAssertion(minutes, keepDisplay) else {
            if !isActive { clearCurrent() }
            GestureHUD.shared.show(title: "Keep Awake Didn't Start", detail: "macOS refused the power assertion.")
            return false
        }
        if let prior = current, prior.id != assertion.id { releaseAssertion(prior.id) }
        current = assertion
        self.origin = origin
        scheduleExpiry(assertion)
        let detail = minutes.map { "On for " + KeepAwakeDurationQuery.title(minutes: $0).lowercased() } ?? "On until turned off"
        GestureLog.shared.logFromAnyThread("Keep Awake enabled\(minutes.map { " for \($0) min" } ?? "")", level: .action)
        GestureHUD.shared.show(title: "Keep Awake", detail: detail, kind: .completed)
        return true
    }

    /// Turned off by a person.
    func stop() {
        guard current != nil else { return }
        clearCurrent()
        GestureLog.shared.logFromAnyThread("Keep Awake disabled", level: .action)
        let holdsRule = self === Self.shared && KeepAwakeRules.shared.turnedOffByHand()
        GestureHUD.shared.show(title: "Keep Awake", detail: holdsRule ? "Off until a display is connected again" : "Off", kind: .completed)
    }

    /// Ended by a rule. 9.3.1: the Mac may sleep now, against what a person
    /// asked for, so the end of their own session is shown like a failure; the
    /// default feedback leaves completions out.
    func end(byRule reason: String?) {
        guard current != nil else { return }
        let wasAskedFor = origin == .manual && reason != nil
        clearCurrent()
        GestureLog.shared.logFromAnyThread("Keep Awake ended by a rule\(reason.map { ": " + $0 } ?? "")", level: .action)
        GestureHUD.shared.show(title: "Keep Awake Off", detail: reason, kind: wasAskedFor ? .failure : .completed)
    }

    /// An assertion object may still exist after its deadline released it;
    /// callers offering "Turn Off" should use this, not `isActive`.
    var hasAssertion: Bool { current != nil }

    private func clearCurrent() {
        expiryTimer?.invalidate(); expiryTimer = nil
        if let current { releaseAssertion(current.id) }
        current = nil
        origin = .manual
    }

    /// 7.27: a timed assertion ends on time in the UI too. macOS releases it
    /// at its deadline, but `current` (and every @Published observer) kept
    /// showing it until something else touched the service.
    private var expiryTimer: Timer?
    private func scheduleExpiry(_ assertion: Assertion) {
        expiryTimer?.invalidate(); expiryTimer = nil
        guard let endsAt = assertion.endsAt else { return }
        let timer = Timer(fire: endsAt.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.current?.id == assertion.id else { return }
                self.clearCurrent()
                GestureLog.shared.logFromAnyThread("Keep Awake ended (time was up)", level: .action)
                // 9.3.1: a timed session takes the display rule's place; after
                // it the Mac slept with the display connected.
                if self === Self.shared { KeepAwakeRules.shared.evaluateDisplays() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }
}

/// Keep Awake's automatic rules, after KeepingYouAwake and Amphetamine (see
/// the 2026-11-18 binary review): stay awake while an external display is
/// connected, let the Mac sleep again below a battery level, and stop when
/// the session switches to another user. Notifications only, no timer.
@MainActor
final class KeepAwakeRules {
    static let shared = KeepAwakeRules()
    static let externalDisplayKey = "AOMKeepAwakeWhileExternalDisplay"
    static let batteryFloorKey = "AOMKeepAwakeBatteryFloor"
    static let batteryFloors = [10, 20, 30, 50]
    static let lowPowerKey = "AOMKeepAwakeStopsInLowPowerMode"

    private var observers: [NSObjectProtocol] = []
    private var powerSource: UUID? // 7.27: AOMPowerSourceMonitor token
    private var session: AnyCancellable?
    /// The external displays there were when Keep Awake was turned off by hand.
    /// 9.3.1: the rule turned it on again with the battery's next percent, so
    /// Turn Off lasted a minute. It waits until one is connected or taken away.
    private var declined: Set<CGDirectDisplayID>?

    var whileExternalDisplay: Bool {
        get { UserDefaults.standard.bool(forKey: Self.externalDisplayKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.externalDisplayKey); declined = nil; followPower(hasSession: KeepAwakeService.shared.hasAssertion); evaluateDisplays() }
    }

    /// On unless turned off: Low Power Mode lets the Mac sleep again.
    var stopsInLowPowerMode: Bool {
        get { UserDefaults.standard.object(forKey: Self.lowPowerKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.lowPowerKey); evaluateLowPower() }
    }

    /// 0: never stop for the battery.
    var batteryFloor: Int {
        get { UserDefaults.standard.integer(forKey: Self.batteryFloorKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.batteryFloorKey); followPower(hasSession: KeepAwakeService.shared.hasAssertion); evaluateBattery() }
    }

    /// Whether the rule wants an assertion: on, and a display that is not
    /// built in is connected.
    nonisolated static func wantsDisplayAssertion(enabled: Bool, builtInFlags: [Bool]) -> Bool {
        enabled && builtInFlags.contains(false)
    }

    /// Whether to let the Mac sleep: on battery at or below the floor.
    nonisolated static func shouldStopForBattery(floor: Int, percent: Int?, onBattery: Bool) -> Bool {
        guard floor > 0, onBattery, let percent else { return false }
        return percent <= floor
    }

    /// Whether a change of the power source can matter: the display rule may
    /// start a session again, the battery's level may end one.
    nonisolated static func followsPower(whileExternalDisplay: Bool, hasSession: Bool, batteryFloor: Int) -> Bool {
        whileExternalDisplay || hasSession && batteryFloor > 0
    }

    /// 9.2 (re-review 12-26): each change of the battery, all day long, read the
    /// displays and the battery although every rule was off.
    private func followPower(hasSession: Bool) {
        guard !observers.isEmpty else { return }
        let needed = Self.followsPower(whileExternalDisplay: whileExternalDisplay, hasSession: hasSession, batteryFloor: batteryFloor)
        if needed, powerSource == nil {
            powerSource = AOMPowerSourceMonitor.shared.add {
                MainActor.assumeIsolated { KeepAwakeRules.shared.evaluateDisplays() }
            }
        } else if !needed, let token = powerSource {
            AOMPowerSourceMonitor.shared.remove(token)
            powerSource = nil
        }
    }

    func start() {
        guard observers.isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { KeepAwakeRules.shared.evaluateDisplays() }
            })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    // KeepingYouAwake: another user at the Mac ends it.
                    KeepAwakeRules.shared.isElsewhere = true
                    KeepAwakeService.shared.end(byRule: nil)
                }
            })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    KeepAwakeRules.shared.isElsewhere = false
                    KeepAwakeRules.shared.evaluateDisplays()
                }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { KeepAwakeRules.shared.evaluateLowPower() }
            })
        // Power changes re-check the display rule too (Codex D01): after a
        // low-battery stop, plugging in brings an external display's
        // session back without waiting for a display event.
        session = KeepAwakeService.shared.$current.map { $0 != nil }.removeDuplicates().sink { [weak self] hasSession in
            MainActor.assumeIsolated { self?.followPower(hasSession: hasSession) }
        }
        evaluateDisplays()
    }

    /// The connected displays' numbers, and which are built in.
    private static func displays() -> [CGDirectDisplayID: Bool] {
        let numbers = NSScreen.screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
        return Dictionary(numbers.map { ($0, CGDisplayIsBuiltin($0) != 0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func external(_ displays: [CGDirectDisplayID: Bool]) -> Set<CGDirectDisplayID> {
        Set(displays.filter { !$0.value }.keys)
    }

    /// Whether the display rule is on and now waits for a change of displays.
    func turnedOffByHand() -> Bool {
        guard whileExternalDisplay else { return false }
        let external = Self.external(Self.displays())
        declined = external
        return !external.isEmpty
    }

    /// Another user has the Mac: a display or the power doesn't start it again
    /// for this one (9.6.2).
    private var isElsewhere = false

    func evaluateDisplays() {
        guard !isElsewhere else { return }
        let awake = KeepAwakeService.shared
        guard whileExternalDisplay || awake.hasAssertion else { return }
        let displays = Self.displays()
        if declined != Self.external(displays) { declined = nil }
        let battery = batteryFloor > 0 ? SystemStatus.battery() : nil
        let lowBattery = Self.shouldStopForBattery(floor: batteryFloor, percent: battery?.percent,
                                                   onBattery: battery.map { !$0.onPower } ?? false)
        let wanted = Self.wantsDisplayAssertion(enabled: whileExternalDisplay, builtInFlags: Array(displays.values))
            && !lowBattery && !awake.blockedByLowPower()
        if wanted, declined == nil, !awake.isActive {
            awake.start(minutes: nil, keepDisplay: false, origin: .externalDisplay)
        } else if !wanted, awake.isActive, awake.origin == .externalDisplay {
            awake.end(byRule: lowBattery ? "Battery at \(battery?.percent ?? 0)%" : nil)
        }
        // 7.27: the reading above, not a second IOKit read.
        evaluateBattery(battery: battery)
    }

    func evaluateBattery() { evaluateBattery(battery: SystemStatus.battery()) }

    func evaluateLowPower() {
        let awake = KeepAwakeService.shared
        guard awake.blockedByLowPower() else {
            // Only the display rule can start again, never a cancelled manual timer.
            if whileExternalDisplay { evaluateDisplays() }
            return
        }
        awake.end(byRule: "Low Power Mode is on")
    }

    func evaluateBattery(battery: SystemStatus.Battery?) {
        let awake = KeepAwakeService.shared
        guard awake.hasAssertion, batteryFloor > 0 else { return }
        let onBattery = battery.map { !$0.onPower } ?? false
        guard Self.shouldStopForBattery(floor: batteryFloor, percent: battery?.percent, onBattery: onBattery) else { return }
        awake.end(byRule: "Battery at \(battery?.percent ?? 0)%")
    }
}
