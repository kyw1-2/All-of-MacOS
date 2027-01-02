import Foundation
import SystemConfiguration
import IOKit.pwr_mgt
import Darwin

private func consoleUserID() -> uid_t? {
    var uid: uid_t = 0
    var gid: gid_t = 0
    guard SCDynamicStoreCopyConsoleUser(nil, &uid, &gid) != nil, uid != 0 else { return nil }
    return uid
}

/// 9.4 (D3): the only two things the helper runs, with nothing in them that
/// anybody could choose.
private enum Pmset {
    static func run(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // This is also the queue that restores the battery and fan policies.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return false }
        guard exited.wait(timeout: .now() + 3) == .success else {
            if process.isRunning { process.terminate() }
            if exited.wait(timeout: .now() + 1) == .timedOut, process.isRunning, process.processIdentifier > 0 {
                kill(process.processIdentifier, SIGKILL)
            }
            return false
        }
        return process.terminationStatus == 0
    }

    static func root(_ key: String) -> Bool? {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }
}

final class HelperState {
    let queue = DispatchQueue(label: "com.kyw.allofmacos.hardware", qos: .utility)
    var controller: HardwareController?
    var owner: UUID?
    var ownerUID: uid_t?
    var deadline = 0.0
    var timer: DispatchSourceTimer?
    var failure: String?
    var sleeping = false
    private var idle: DispatchWorkItem?
    /// Awake with the lid closed: on its own, whatever the battery and fans do.
    let lid = LidHold(marker: URL(fileURLWithPath: "/var/db/com.kyw.allofmacos.HardwareHelper.lid"),
                      read: { Pmset.root("SleepDisabled") ?? false },
                      write: { Pmset.run(["-a", "disablesleep", $0 ? "1" : "0"]) },
                      isClosed: { Pmset.root("AppleClamshellState") == true && Pmset.root("AppleClamshellCausesSleep") == true },
                      sleep: { _ = Pmset.run(["sleepnow"]) },
                      isHot: {
                          let state = ProcessInfo.processInfo.thermalState
                          return state == .serious || state == .critical
                      })
    var lidOwner: UUID?
    var lidUID: uid_t?
    private var lidTimer: DispatchSourceTimer?

    func watchLid() {
        guard lidTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if self.lid.isHeld, self.lidUID != consoleUserID() { self.lid.release() }
            self.lid.look(now: ProcessInfo.processInfo.systemUptime)
            if !self.lid.isHeld, !self.lid.isOwed { self.endLid() }
        }
        lidTimer = timer
        timer.resume()
    }

    func endLid() {
        lidOwner = nil
        lidUID = nil
        if lid.release() { lidTimer?.cancel(); lidTimer = nil } else { watchLid() }
    }

    /// Ends the helper five minutes after the last request, unless a policy
    /// is held or its end is still being tried, which the timer stands for.
    /// 9.3.1: a reason kept for the app held it too, so after one failed
    /// reading the helper stayed until the Mac was restarted.
    func endWhenIdle() {
        idle?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.owner == nil, self.timer == nil, self.lidTimer == nil, !self.sleeping else { return self.endWhenIdle() }
            exit(0)
        }
        idle = item
        queue.asyncAfter(deadline: .now() + 300, execute: item)
    }

    func prepare() throws {
        if controller == nil {
            let smc = try SMCTransport()
            let reader = HardwareReader()
            controller = try HardwareController(
                smc: smc, journal: URL(fileURLWithPath: "/var/db/com.kyw.allofmacos.HardwareHelper.plist"),
                readSample: { reader.sample() },
                thermalPressure: {
                    let state = ProcessInfo.processInfo.thermalState
                    return state == .serious || state == .critical
                })
        }
    }

    func stop() {
        owner = nil
        ownerUID = nil
        do {
            if controller == nil && FileManager.default.fileExists(atPath: "/var/db/com.kyw.allofmacos.HardwareHelper.plist") { try prepare() }
            try controller?.stop()
            timer?.cancel(); timer = nil
            failure = nil
        } catch {
            failure = error.localizedDescription
            startTimer() // Keep retrying restoration; the journal survives crashes.
        }
    }

    func startTimer() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.owner != nil, self.ownerUID == consoleUserID(), !self.sleeping, ProcessInfo.processInfo.systemUptime < self.deadline else {
                self.stop(); return
            }
            do { try self.controller?.tick() }
            catch { let reason = error.localizedDescription; self.stop(); self.failure = reason }
        }
        self.timer = timer
        timer.resume()
    }
}

final class HelperSession: NSObject, HardwareHelperProtocol {
    let id = UUID()
    let state: HelperState
    let uid: uid_t
    init(_ state: HelperState, uid: uid_t) { self.state = state; self.uid = uid }

    func configure(battery: String, fan: String, reply: @escaping (String?) -> Void) {
        state.queue.async {
            self.state.endWhenIdle()
            let curve = FanCurve(wireValue: fan)
            guard let parsed = BatteryCareMode.parse(battery),
                  let fan = curve == nil ? FanPreset(rawValue: fan) : .curve,
                  fan != .curve || curve != nil else {
                reply("Unknown hardware policy"); return
            }
            let battery = parsed.mode
            guard consoleUserID() == self.uid, !self.state.sleeping, self.state.owner == nil || self.state.owner == self.id else {
                reply("Hardware control is busy"); return
            }
            do {
                try self.state.prepare()
                try self.state.controller?.configure(battery: battery, fan: fan, dischargeTarget: parsed.target, curve: curve)
                self.state.failure = nil
                if battery == .off && fan == .auto { self.state.stop() }
                else {
                    self.state.owner = self.id
                    self.state.ownerUID = self.uid
                    self.state.deadline = ProcessInfo.processInfo.systemUptime + 30
                    self.state.startTimer()
                }
                reply(nil)
            } catch {
                let reason = error.localizedDescription
                self.state.stop()
                reply(reason + (self.state.failure.map { "; " + $0 } ?? ""))
            }
        }
    }

    func renew(reply: @escaping (String?) -> Void) {
        state.queue.async {
            self.state.endWhenIdle()
            guard consoleUserID() == self.uid, self.state.owner == self.id else {
                reply(self.state.failure ?? "Hardware control ended; select the policy again")
                return
            }
            self.state.deadline = ProcessInfo.processInfo.systemUptime + 30
            reply(nil)
        }
    }

    func releaseControl(reply: @escaping (String?) -> Void) {
        state.queue.async {
            self.state.endWhenIdle()
            if self.state.owner == self.id { self.state.stop() }
            reply(self.state.failure)
        }
    }

    func holdLid(reply: @escaping (String?) -> Void) {
        state.queue.async {
            self.state.endWhenIdle()
            guard consoleUserID() == self.uid, self.state.lidOwner == nil || self.state.lidOwner == self.id else {
                reply("Someone else on this Mac uses it now"); return
            }
            let refusal = self.state.lid.hold(now: ProcessInfo.processInfo.systemUptime)
            if refusal == nil {
                self.state.lidOwner = self.id
                self.state.lidUID = self.uid
                self.state.watchLid()
            } else { self.state.endLid() }
            reply(refusal)
        }
    }

    func releaseLid(reply: @escaping (String?) -> Void) {
        state.queue.async {
            self.state.endWhenIdle()
            if self.state.lidOwner == self.id { self.state.endLid() }
            reply(self.state.lid.isOwed ? "macOS didn’t take the setting back yet; the helper tries again" : nil)
        }
    }

    func disconnected() {
        state.queue.async {
            if self.state.owner == self.id { self.state.stop() }
            if self.state.lidOwner == self.id { self.state.endLid() }
        }
    }
}

final class HelperDelegate: NSObject, NSXPCListenerDelegate {
    let state: HelperState
    let requirement: String
    init(state: HelperState) throws {
        self.state = state
        requirement = try HardwareHelperIdentity.requirement(identifier: "com.kyw.allofmacos")
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let uid = consoleUserID(), connection.effectiveUserIdentifier == uid else { return false }
        connection.setCodeSigningRequirement(requirement)
        let session = HelperSession(state, uid: uid)
        connection.exportedInterface = NSXPCInterface(with: HardwareHelperProtocol.self)
        connection.exportedObject = session
        connection.invalidationHandler = { session.disconnected() }
        connection.interruptionHandler = { session.disconnected() }
        connection.resume()
        return true
    }
}

guard geteuid() == 0 else { fputs("The hardware helper must be launched by SMAppService.\n", stderr); exit(1) }
let state = HelperState()
let delegate: HelperDelegate
do { delegate = try HelperDelegate(state: state) }
catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
state.queue.async {
    // Left over from a crash or a restart.
    if state.lid.isOwed { state.endLid() }
    do { try state.prepare() }
    catch {
        state.failure = error.localizedDescription
        if FileManager.default.fileExists(atPath: "/var/db/com.kyw.allofmacos.HardwareHelper.plist") { state.startTimer() }
    }
}

// Before sleep restore the firmware defaults; do not leave a quiet fan pinned
// while AOM cannot renew its lease. Legacy policies must be selected after wake.
var powerPort: IONotificationPortRef?
var powerNotifier: io_object_t = 0
var powerRoot: io_connect_t = 0
// IOMessage.h iokit_common_msg constants (macros are not imported into Swift).
powerRoot = IORegisterForSystemPower(nil, &powerPort, { _, _, message, argument in
    let token = Int(bitPattern: argument)
    if message == 0xe0000270 {
        IOAllowPowerChange(powerRoot, token)
    } else if message == 0xe0000280 {
        state.queue.async {
            state.sleeping = true
            state.stop()
            IOAllowPowerChange(powerRoot, token)
        }
    } else if message == 0xe0000300 {
        state.queue.async { state.sleeping = false }
    }
}, &powerNotifier)
if let powerPort, let source = IONotificationPortGetRunLoopSource(powerPort)?.takeUnretainedValue() {
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
}

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: state.queue)
termination.setEventHandler { state.endLid(); state.stop(); exit(state.failure == nil ? 0 : 1) }
termination.resume()
let listener = NSXPCListener(machServiceName: HardwareHelperIdentity.name)
listener.delegate = delegate
listener.resume()

// Without a policy there is nothing to do: after five minutes of that the
// helper ends, and launchd starts it again with the next request, from the
// file an update of AOM may have put in its place meanwhile. 9.2 (re-review
// 13-21): it stayed for good and looked at that file every minute (6.10).
state.queue.async { state.endWhenIdle() }
RunLoop.main.run()
