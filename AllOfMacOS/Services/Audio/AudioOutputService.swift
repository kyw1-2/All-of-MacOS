import AOMCore
import AppKit
import CoreAudio
import AudioToolbox

struct AudioOutputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

enum AudioOutputSelection {
    static func resolve(name: String, uid: String?, devices: [AudioOutputDevice]) -> AudioOutputDevice? {
        if let uid, !uid.isEmpty { return devices.first { $0.uid == uid } }
        let matches = devices.filter { $0.name == name }
        return matches.count == 1 ? matches[0] : nil
    }
}

final class AudioOutputService {
    static let shared = AudioOutputService()
    private(set) var isSelectingOutput = false
    private(set) var selectedOutputUID: String?
    // 7.27: through AOMCoreAudio.
    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AOMCoreAudio.address(selector, scope: scope)
    }
    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
        AOMCoreAudio.string(object, selector)
    }
    private enum Direction: Hashable { case input, output }
    private static let deviceCacheLock = NSLock()
    private nonisolated(unsafe) static var snapshots: [Direction: (at: TimeInterval, devices: [AudioOutputDevice])] = [:]
    private nonisolated(unsafe) static var generation: UInt64 = 0

    static var deviceCacheGeneration: UInt64 { deviceCacheLock.withLock { generation } }

    // Device discovery is also invalidated by manual refreshes. It cannot
    // be used as the epoch of the user's physical/default audio route.
    private static let outputRouteLock = NSLock()
    private nonisolated(unsafe) static var routeGeneration: UInt64 = 0
    static var outputRouteGeneration: UInt64 { outputRouteLock.withLock { routeGeneration } }
    static func invalidateOutputRoute() { outputRouteLock.withLock { routeGeneration &+= 1 } }


    static func invalidateDeviceCache() {
        deviceCacheLock.withLock {
            generation &+= 1
            snapshots.removeAll()
        }
    }

    private static func cached(_ direction: Direction, read: () -> [AudioOutputDevice]) -> [AudioOutputDevice] {
        let now = ProcessInfo.processInfo.systemUptime
        let (hit, version) = deviceCacheLock.withLock { (snapshots[direction], generation) }
        if let hit, now - hit.at < 0.5 { return hit.devices }
        let result = read()
        deviceCacheLock.withLock {
            guard generation == version, (snapshots[direction]?.at ?? -.infinity) <= now else { return }
            snapshots[direction] = (now, result)
        }
        return result
    }

    static func devices() -> [AudioOutputDevice] { cached(.output, read: readDevices) }

    private static func readDevices() -> [AudioOutputDevice] {
        let devices: [AudioDeviceID] = AOMCoreAudio.list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        return devices.compactMap { id in
            var output = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &output, 0, nil, &bytes) == noErr, bytes > 0 else { return nil }
            guard let uid = deviceUID(id) else { return nil }
            return AudioOutputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName))
        }
    }
    /// Fresh identity, not the discovery cache. Private tap aggregates are
    /// never valid destinations for a system route or a saved volume.
    static func deviceUID(_ id: AudioDeviceID) -> String? {
        guard id != 0 else { return nil }
        return AudioOutputTarget(id: id, uid: string(id, kAudioDevicePropertyDeviceUID))?.uid
    }

    static func currentDeviceID() -> AudioDeviceID? {
        guard let id = rawDefaultOutputID(), id != 0 else { return nil }
        return id
    }

    /// The default output by name, without going through every device.
    static func currentDevice() -> AudioOutputDevice? {
        guard let id = currentDeviceID(), let uid = deviceUID(id) else { return nil }
        return AudioOutputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName))
    }

    /// Posted when AOM set a level Core Audio tells no listener of: a
    /// monitor's own volume over DDC, or AOM's software volume.
    static let didSetQuietLevel = Notification.Name("AOMOutputQuietLevelDidSet")

    static func rawDefaultOutputID() -> AudioDeviceID? {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id: AudioDeviceID = 0; var size = UInt32(MemoryLayout.size(ofValue: id))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr,
              size == MemoryLayout<AudioDeviceID>.size else { return nil }
        return id
    }
    static func steppedVolume(_ current: Float32, percentagePoints: Double) -> Float32 {
        min(1, max(0, current + Float32(percentagePoints / 100)))
    }
    static func volumeProperty(_ device: AudioDeviceID) -> AudioObjectPropertyAddress? {
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            var property = address(selector, scope: kAudioDevicePropertyScopeOutput)
            var writable: DarwinBoolean = false
            if AudioObjectHasProperty(device, &property),
               AudioObjectIsPropertySettable(device, &property, &writable) == noErr, writable.boolValue { return property }
        }
        return nil
    }
    private static func muteValues(_ device: AudioDeviceID, _ properties: [AudioObjectPropertyAddress]) -> [Bool]? {
        guard !properties.isEmpty else { return nil }
        var values: [Bool] = []
        for var p in properties {
            var value: UInt32 = 0, size: UInt32 = 4
            guard AudioObjectGetPropertyData(device, &p, 0, nil, &size, &value) == noErr, size == 4 else { return nil }
            values.append(value != 0)
        }
        return values
    }

    private static func outputMuteProperties(_ device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        var result: [AudioObjectPropertyAddress] = []
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1, 2] {
            var p = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
            p.mElement = element
            var writable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(device, &p, &writable) == noErr, writable.boolValue else { continue }
            if element == kAudioObjectPropertyElementMain { return [p] }
            result.append(p)
        }
        return result
    }

    static func currentMuteState(_ device: AudioDeviceID) -> Bool? {
        muteValues(device, outputMuteProperties(device))?.allSatisfy { $0 }
    }
    static func canAdjustBalance(expected: AudioOutputDevice? = nil) -> Bool {
        guard let target = AudioOutputTarget.current, target.matches(expected) else { return false }
        let device = target.id
        return [1, 2].allSatisfy { channel in
            var p = address(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput)
            p.mElement = AudioObjectPropertyElement(channel)
            var writable: DarwinBoolean = false
            return AudioObjectIsPropertySettable(device, &p, &writable) == noErr && writable.boolValue
        }
    }

    /// A single capability lookup and read of the device on screen. Discard
    /// the whole result if an unplug or default change raced those reads.
    static func readback(for device: AudioOutputDevice) -> (level: Float?, mute: Bool?, writable: Bool)? {
        guard let target = AudioOutputTarget(id: device.id, uid: device.uid) else { return nil }
        let level: Float?
        let writable: Bool
        if let property = volumeProperty(target.id) {
            level = hardwareVolume(target.id, property)
            writable = true
        } else if let monitor = monitorVolume(target) {
            level = monitor
            writable = true
        } else {
            writable = supportsSoftwareVolume(target.id)
            level = writable ? configuredGain(target.uid) : nil
        }
        let mute = currentMuteState(target.id)
        guard target.isCurrent else { return nil }
        return (level, mute, writable)
    }

    static func currentVolume() -> Float32? {
        guard let target = AudioOutputTarget.current else { return nil }
        return volume(of: target)
    }

    static func hardwareVolume(_ device: AudioDeviceID, _ property: AudioObjectPropertyAddress) -> Float32? {
        var address = property
        var value: Float32 = 0, size: UInt32 = 4
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr,
              size == 4, value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }

    /// Both the regular action queue and the continuous-input sink use
    /// the same ordering and readback rules. The chosen property and every
    /// mute channel remain bound to the caller's pinned output generation.
    static func applyNativeVolume(initial: Float, desired: Float, target: AudioOutputTarget,
                                  property: AudioObjectPropertyAddress, isCurrent: @escaping () -> Bool,
                                  attempts: Int, wait: @escaping (@escaping () -> Void) -> Void,
                                  completion: @escaping (AudioNativeVolumeChange.Outcome) -> Void) {
        let device = target.id
        let muteProperties = desired > initial && isCurrent() ? outputMuteProperties(device) : []
        let io = AudioNativeVolumeChange.IO(
            isCurrent: isCurrent,
            level: { hardwareVolume(device, property) },
            mute: {
                guard !muteProperties.isEmpty else { return .unavailable }
                guard let channels = muteValues(device, muteProperties) else { return nil }
                if channels.allSatisfy({ $0 }) { return .muted }
                if channels.contains(true) { return .partial }
                return .unmuted
            },
            writeLevel: { desired in
                guard isCurrent() else { return false }
                var address = property
                var scalar = desired
                return AudioObjectSetPropertyData(device, &address, 0, nil, 4, &scalar) == noErr
            },
            writeMute: { muted in
                for var address in muteProperties {
                    guard isCurrent() else { return false }
                    var value: UInt32 = muted ? 1 : 0
                    guard AudioObjectSetPropertyData(device, &address, 0, nil, 4, &value) == noErr else { return false }
                }
                return true
            }
        )
        AudioNativeVolumeChange.apply(initial: initial, requested: desired, io: io, attempts: attempts,
                                      wait: wait, completion: completion)
    }

    private static func volume(of target: AudioOutputTarget) -> Float32? {
        if let property = volumeProperty(target.id) { return hardwareVolume(target.id, property) }
        if let level = monitorVolume(target) { return level }
        guard supportsSoftwareVolume(target.id) else { return nil }
        return configuredGain(target.uid)
    }

    private static func supportsSoftwareVolume(_ device: AudioDeviceID) -> Bool {
        guard #available(macOS 14.2, *), AppAudioEngine.shared.isEnabled else { return false }
        let type = AudioOutputRestore.transportType(of: device)
        return type != 0 && type != kAudioDeviceTransportTypeAirPlay
    }

    private static func configuredGain(_ uid: String) -> Float {
        let saved = UserDefaults.standard.object(forKey: "AOMAudioDeviceGain_\(uid)") as? Double ?? 1
        return resolvedSoftwareGain(saved) { true }
    }

    /// DDC discovery can finish after a software fader has already been used.
    /// Discovery alone must never remove attenuation or unmute the monitor.
    static func monitorVolume(_ target: AudioOutputTarget) -> Float? {
        // The DDC binding is only produced for HDMI/DisplayPort. No HAL
        // call on the synchronous media-key callback.
        var gain: Float = 1
        if #available(macOS 14.2, *), AppAudioEngine.shared.isEnabled { gain = configuredGain(target.uid) }
        return MonitorControls.shared.outputLevel(device: target.id, uid: target.uid, softwareGain: gain)
    }

    /// Only a successful manual hardware write replaces the old software
    /// factor. Otherwise the displayed level and the mixer's gain diverge.
    static func monitorVolumeApplied(_ target: AudioOutputTarget) {
        defer { NotificationCenter.default.post(name: didSetQuietLevel, object: nil) }
        guard #available(macOS 14.2, *), configuredGain(target.uid) != 1,
              supportsSoftwareVolume(target.id), target.isCurrent else { return }
        UserDefaults.standard.removeObject(forKey: "AOMAudioDeviceGain_\(target.uid)")
        AppAudioEngine.shared.setDeviceGain(1, uid: target.uid)
    }

    /// For the audio control gather queue: the device
    /// list and the App Audio switch come from the caller, not from main state.
    static func softwareGain(uid: String, in devices: [AudioOutputDevice], appAudioEnabled: Bool) -> Float {
        let value = UserDefaults.standard.object(forKey: "AOMAudioDeviceGain_\(uid)") as? Double ?? 1
        return resolvedSoftwareGain(value) {
            guard appAudioEnabled, let device = devices.first(where: { $0.uid == uid }) else { return false }
            let type = AudioOutputRestore.transportType(of: device.id)
            // An unavailable transport read must not turn a saved 0% into
            // unity. The gather separately validates topology before apply.
            if type == 0 { return true }
            return type != kAudioDeviceTransportTypeAirPlay && volumeProperty(device.id) == nil
        }
    }

    /// Unity is the result for every device when no software attenuation is
    /// configured. Avoid synchronous HAL capability IPC on that common path.
    static func resolvedSoftwareGain(_ configured: Double, supports: () -> Bool) -> Float {
        let gain = configured.isFinite ? Float(min(1, max(0, configured))) : 1
        guard gain != 1 else { return 1 }
        return supports() ? gain : 1
    }

    private var changingVolume = false
    private var volumeRequests = AudioVolumeQueue()
    private let volumeAdmission = AudioVolumeAdmission()
    private static let continuousHALQueue = DispatchQueue(label: "com.kyw.allofmacos.continuous-volume-hal", qos: .userInitiated)

    func adjustVolume(percentagePoints: Double, completion: @escaping (Bool) -> Void) {
        guard percentagePoints.isFinite, abs(percentagePoints) <= 100 else { completion(false); return }
        requestVolume(.step(percentagePoints), completion: completion)
    }

    func setVolume(percent: Double, expected: AudioOutputDevice? = nil, completion: @escaping (Bool) -> Void) {
        guard percent.isFinite, (0...100).contains(percent) else { completion(false); return }
        requestVolume(.set(percent), expected: expected, completion: completion)
    }

    static func limitChange(_ percent: Double) -> AudioVolumeRequest.Change { .limit(percent) }

    func limitVolume(percent: Double, expected: AudioOutputDevice, completion: @escaping (Bool) -> Void) {
        guard percent.isFinite, (0...100).contains(percent) else { completion(false); return }
        requestVolume(Self.limitChange(percent), expected: expected, completion: completion)
    }

    func toggleOutputMute(expected: AudioOutputDevice? = nil, completion: @escaping (Bool) -> Void) {
        requestVolume(.toggleMute, expected: expected, completion: completion)
    }

    /// Continuous controls affect the same hardware and use this same
    /// serial transaction, but must not switch to DDC/software implicitly.
    func setContinuousHardwareVolume(_ level: Double, target: AudioOutputTarget, generation: UInt64,
                                     completion: @escaping (Bool) -> Void) {
        guard level.isFinite, (0...1).contains(level) else { completion(false); return }
        requestVolume(.set(level * 100), pinnedTarget: target, pinnedGeneration: generation,
                      nativeOnly: true, completion: completion)
    }

    private func requestVolume(_ change: AudioVolumeRequest.Change, expected: AudioOutputDevice? = nil,
                               pinnedTarget: AudioOutputTarget? = nil, pinnedGeneration: UInt64? = nil,
                               nativeOnly: Bool = false, completion: @escaping (Bool) -> Void) {
        // Capture the identity and epoch *before* a hop to main or a wait
        // behind an earlier write. Even switching away and back cancels it.
        let epoch = pinnedGeneration ?? Self.outputRouteGeneration
        guard volumeAdmission.reserve() else { completion(false); return }
        let admitted: (Bool) -> Void = { [volumeAdmission] success in
            volumeAdmission.release()
            completion(success)
        }
        guard let target = AudioOutputTarget.current, target.matches(expected),
              pinnedTarget == nil || target == pinnedTarget, Self.outputRouteGeneration == epoch else {
            admitted(false)
            return
        }
        let request = AudioVolumeRequest(target: target, change: change, routeGeneration: epoch, nativeOnly: nativeOnly,
                                         completion: admitted)
        if Thread.isMainThread { enqueue(request) }
        else { DispatchQueue.main.async { self.enqueue(request) } }
    }

    private func enqueue(_ request: AudioVolumeRequest) {
        guard !isSelectingOutput, request.routeGeneration == Self.outputRouteGeneration else {
            request.completion(false)
            return
        }
        let discarded = volumeRequests.enqueue(request)
        discarded?(false)
        if !changingVolume { changingVolume = true; applyNextVolumeChange() }
    }

    private func applyNextVolumeChange() {
        guard let (request, expired) = volumeRequests.beginNext() else { changingVolume = false; return }
        expired.forEach { $0(false) }
        let target = request.target
        let device = target.id
        let current = { !self.isSelectingOutput && request.isCurrent }
        let changed = "Output changed during volume adjustment"
        func done(_ success: Bool, _ message: String) {
            guard self.volumeRequests.complete(request.id) else { return }
            // The continuous sink owns failure transitions and receives an
            // honest result; don't emit one action-log line per sample.
            if request.nativeOnly { request.completion(success) }
            else { self.finish(success, message, request.completion) }
            if self.volumeRequests.hasWaiting { DispatchQueue.main.async { self.applyNextVolumeChange() } }
            else { self.changingVolume = false }
        }
        guard request.hasMembers else {
            done(false, "Volume adjustment expired while waiting for the output"); return
        }
        if request.nativeOnly, case .set(let percent) = request.change {
            // Keep this request active in the same queue while its HAL work
            // runs off main. Discrete volume, mute and balance cannot write in
            // the gap between this scalar and its unmute/readback.
            let queue = Self.continuousHALQueue
            queue.async {
                guard request.isCurrent, let property = Self.volumeProperty(device),
                      let initial = Self.hardwareVolume(device, property) else {
                    DispatchQueue.main.async { done(false, changed) }
                    return
                }
                Self.applyNativeVolume(initial: initial, desired: Float(percent / 100), target: target,
                                       property: property, isCurrent: { request.isCurrent }, attempts: 20,
                                       wait: { work in queue.asyncAfter(deadline: .now() + 0.05, execute: work) }) { result in
                    DispatchQueue.main.async {
                        if case .applied = result { done(request.isCurrent, changed) }
                        else { done(false, result.issue) }
                    }
                }
            }
            return
        }
        guard current() else { done(false, changed); return }

        // 9.2: what the device itself is asked goes off the main thread, on
        // the queue of the continuous controls: some 30 questions for a step
        // of the volume keys, and a HomePod takes its time with each.
        Self.continuousHALQueue.async {
            let answered = Self.applyToDevice(request, changed: changed) { success, message in
                DispatchQueue.main.async { done(success, message) }
            }
            if !answered { DispatchQueue.main.async { self.applyWithoutDevice(request, changed: changed, isCurrent: current, done: done) } }
        }
    }

    /// A mute, a level or a step on a device with a control of its own. False:
    /// it has none, and nothing was touched. On `continuousHALQueue`.
    private static func applyToDevice(_ request: AudioVolumeRequest, changed: String, done: @escaping (Bool, String) -> Void) -> Bool {
        let target = request.target, device = target.id, queue = continuousHALQueue
        // Hardware mute does not move the fader. A read failure is not
        // evidence that the device lacks a mute switch.
        if request.change == .toggleMute {
            let properties = outputMuteProperties(device)
            if !properties.isEmpty {
                guard let muted = currentMuteState(device) else { done(false, "Can't read mute state"); return true }
                var value: UInt32 = muted ? 0 : 1
                for var property in properties {
                    guard request.isCurrent else { done(false, changed); return true }
                    guard AudioObjectSetPropertyData(device, &property, 0, nil, 4, &value) == noErr else {
                        done(false, "Output refused mute change"); return true
                    }
                }
                func verifyMute(_ left: Int) {
                    guard request.isCurrent else { done(false, changed); return }
                    if muteValues(device, properties)?.allSatisfy({ $0 == !muted }) == true, request.isCurrent {
                        done(true, muted ? "Output unmuted" : "Output muted")
                    }
                    else if left > 0 { queue.asyncAfter(deadline: .now() + 0.05) { verifyMute(left - 1) } }
                    else { done(false, "Can't confirm mute state") }
                }
                verifyMute(20)
                return true
            }
        }
        guard let property = volumeProperty(device) else { return false }
        guard let initial = hardwareVolume(device, property), request.isCurrent else { done(false, "Can't read the selected output"); return true }
        guard let requested = level(for: request, from: initial) else { done(false, Self.skippedLevel(request)); return true }
        if case .step(let step) = request.change, step > 0, requested == initial {
            // 9.3.1: a step up at 100% has what it asked for, as one down at 0%
            // has. Each notch of a wheel turned on was a failure in the log,
            // and a Volume Up shortcut said it hadn't worked. Muted, it stays
            // so: a full level is not brought out by a step.
            let muted = currentMuteState(device) == true
            done(!muted, muted ? "The output is muted at 100%. Unmute it to hear it." : "Volume is at 100%")
            return true
        }
        applyNativeVolume(initial: initial, desired: requested, target: target,
                          property: property, isCurrent: { request.isCurrent }, attempts: 20,
                          wait: { work in queue.asyncAfter(deadline: .now() + 0.05, execute: work) }) { result in
            if case .applied(let actual) = result {
                done(true, String(format: "Volume: %.2f%% → %.2f%%", initial * 100, actual * 100))
            } else {
                done(false, result.issue)
            }
        }
        return true
    }

    private static let savedVolumeIsInvalid = "Saved volume is invalid. Set a level to unmute."

    private static func skippedLevel(_ request: AudioVolumeRequest) -> String {
        if case .limit = request.change { return "Volume already within limit" }
        return savedVolumeIsInvalid
    }

    /// Nil means leave the level alone, including a stale ceiling.
    static func level(for request: AudioVolumeRequest, from initial: Float) -> Float? {
        switch request.change {
        case .limit(let value):
            // The original read was before admission to the volume queue.
            // Resolve against the scalar after earlier writes completed.
            let cap = Float(value / 100)
            return initial.isFinite && initial > cap ? cap : nil
        case .set(let value): return Float(value / 100)
        case .step(let value): return steppedVolume(initial, percentagePoints: value)
        case .toggleMute:
            let key = "AOMAudioOutputUnmute_" + request.target.uid
            if initial > 0 {
                UserDefaults.standard.set(Double(initial), forKey: key)
                return 0
            }
            return AudioNativeVolumeChange.unmutePercent(UserDefaults.standard.object(forKey: key), fallback: .output).map { Float($0 / 100) }
        }
    }

    /// A monitor's own volume over DDC, or AOM's software volume.
    @MainActor
    private func applyWithoutDevice(_ request: AudioVolumeRequest, changed: String, isCurrent current: @escaping () -> Bool,
                                    done: @escaping (Bool, String) -> Void) {
        let target = request.target, device = target.id
        guard let initial = Self.volume(of: target), current() else { done(false, "Can't read the selected output"); return }
        guard let level = Self.level(for: request, from: initial) else { done(false, Self.skippedLevel(request)); return }
        if MonitorControls.shared.outputLevel(device: device, uid: target.uid) != nil {
            DisplayMediaKeys.shared.setOutputVolume(target: target, level: level, isCurrent: { request.isCurrent }) { ok in
                guard current() else { done(false, changed); return }
                done(ok, ok ? "Monitor volume: \(Int((level * 100).rounded()))%" : "Monitor volume change did not complete")
            }
            return
        }
        guard #available(macOS 14.2, *), Self.supportsSoftwareVolume(device), current() else {
            done(false, "This output has no writable volume control. Use its native volume control.")
            return
        }
        UserDefaults.standard.set(Double(level), forKey: "AOMAudioDeviceGain_\(target.uid)")
        AppAudioEngine.shared.setDeviceGain(level, uid: target.uid)
        NotificationCenter.default.post(name: Self.didSetQuietLevel, object: nil)
        done(true, "Software output volume: \(Int((level * 100).rounded()))%")
    }

    func select(name: String, uid: String?, completion: @escaping (Bool) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.select(name: name, uid: uid, completion: completion) }
            return
        }
        guard !isSelectingOutput else { finish(false, "Another sound output change is still running", completion); return }
        guard !name.isEmpty || !(uid ?? "").isEmpty else { finish(false, "Choose an output device or enter an AirPlay room name", completion); return }
        guard let previous = AudioOutputOrigin.current else {
            finish(false, "Current output is changing. Try again.", completion); return
        }
        isSelectingOutput = true
        Self.invalidateOutputRoute()
        let done: (AudioOutputTarget?, String) -> Void = { target, message in
            Self.invalidateOutputRoute()
            self.isSelectingOutput = false
            guard let target else { self.finish(false, message, completion); return }
            guard target.isCurrent else { self.finish(false, "Output changed before confirmation", completion); return }
            // Never attribute a different, concurrently selected output to AOM.
            self.selectedOutputUID = target.uid
            AudioOutputRestore.record(previousUID: previous.device?.uid, appliedUID: target.uid)
            AudioOutputRestore.rememberLocalDefault()
            Self.invalidateDeviceCache()
            self.finish(true, message, completion)
        }
        // Discovery is cached for lists, not for writes. In particular, a
        // newly attached device can have the old device's ID and even name.
        let devices = Self.readDevices()
        if let device = AudioOutputSelection.resolve(name: name, uid: uid, devices: devices),
           let target = AudioOutputTarget(id: device.id, uid: device.uid) {
            guard target.apply(from: previous, current: { AudioOutputOrigin.current }, lookup: Self.deviceUID,
                               write: AudioOutputRestore.setDefaultOutput) else {
                done(nil, "Output changed or refused selection: \(device.name)"); return
            }
            func verify(_ left: Int) {
                if target.isCurrent { done(target, "Sound output: \(device.name)") }
                else if left > 0, target.isConnected {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { verify(left - 1) }
                } else { done(nil, "Output change was not confirmed: \(device.name)") }
            }
            verify(20)
        } else if let uid, !uid.isEmpty {
            done(nil, "Saved output device is disconnected: \(name)")
        } else if devices.contains(where: { $0.name == name }) {
            done(nil, "Multiple output devices have the same name: \(name)")
        } else {
            // AirPlay rooms are not separate HAL devices: HAL exposes a generic
            // 'AirPlay' device after connection. Select the named route via AX.
            selectSettingsRoute(name: name, origin: previous, completion: done)
        }
    }
    private func finish(_ success: Bool, _ message: String, _ completion: (Bool) -> Void) {
        GestureLog.shared.logFromAnyThread(message, level: success ? .action : .error)
        completion(success)
    }

    /// A soft deadline around a possibly slow AX operation. A single IPC can
    /// finish after it, but no next read or write may begin after it.
    struct SettingsRouteDeadline {
        let end: TimeInterval
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var isOpen: Bool { now() < end }

        func read<Value>(_ body: () -> Value) -> Value? {
            guard isOpen else { return nil }
            let value = body()
            return isOpen ? value : nil
        }
    }

    private func attribute(_ node: AXUIElement, _ key: String, deadline: SettingsRouteDeadline? = nil) -> CFTypeRef? {
        guard let deadline else { return AOMAX.attribute(node, key) }
        return deadline.read { AOMAX.attribute(node, key) } ?? nil
    }
    private func text(_ node: AXUIElement, _ key: String, deadline: SettingsRouteDeadline) -> String {
        attribute(node, key, deadline: deadline) as? String ?? ""
    }
    private func children(_ node: AXUIElement, deadline: SettingsRouteDeadline) -> [AXUIElement] {
        attribute(node, kAXChildrenAttribute, deadline: deadline) as? [AXUIElement] ?? []
    }
    private func descendants(_ root: AXUIElement, deadline: SettingsRouteDeadline, limit: Int = 1500) -> [AXUIElement] {
        var result = [root]; var cursor = 0
        while cursor < result.count && result.count < limit && deadline.isOpen {
            let next = children(result[cursor], deadline: deadline); cursor += 1
            result.append(contentsOf: next.prefix(limit - result.count))
        }
        return result
    }
    private func hasLabel(_ node: AXUIElement, _ label: String, deadline: SettingsRouteDeadline) -> Bool {
        guard deadline.isOpen else { return false }
        return [kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains {
            text(node, $0, deadline: deadline).split(separator: "\n").contains { String($0) == label }
        }
    }
    private func selectedRow(_ row: AXUIElement, deadline: SettingsRouteDeadline) -> Bool {
        (attribute(row, kAXSelectedAttribute, deadline: deadline) as? Bool) == true
    }
    private func selectSettingsRoute(name: String, origin: AudioOutputOrigin, completion: @escaping (AudioOutputTarget?, String) -> Void) {
        guard AXIsProcessTrusted() else { completion(nil, "Accessibility permission is required for AirPlay selection"); return }
        let previous = NSWorkspace.shared.frontmostApplication
        let settingsBefore = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
        let wasRunning = settingsBefore != nil
        // 9.6.2: a window that was open already stays open.
        let windowsBefore = settingsBefore.flatMap { settings -> [AXUIElement]? in
            let root = AOMAX.app(settings.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            return self.attribute(root, kAXWindowsAttribute) as? [AXUIElement]
        } ?? []
        var soundWindow: AXUIElement?
        var selected = false
        var stableChecks = 0
        var stableTarget: AudioOutputTarget?
        let deadline = SettingsRouteDeadline(end: ProcessInfo.processInfo.systemUptime + 12)
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension"), NSWorkspace.shared.open(url) else {
            completion(nil, "Couldn't open Sound settings"); return
        }
        // 7.27: the Settings tree (up to 1,500 nodes) is walked on a utility
        // queue, four times a second, not on the main thread; the result
        // and the window handling go back to main.
        let walk = Self.settingsRouteQueue
        var finished = false
        func finish(_ target: AudioOutputTarget?, _ message: String) {
            guard !finished else { return }
            finished = true
            DispatchQueue.main.async { finishOnMain(target, message) }
        }
        func finishOnMain(_ target: AudioOutputTarget?, _ message: String) {
            if target?.isCurrent == true {
                // Only close the Sound window opened by this operation. Never
                // quit a Settings app that was already running for the user.
                if let window = soundWindow, !windowsBefore.contains(where: { CFEqual($0, window) }), let close = self.attribute(window, kAXCloseButtonAttribute), CFGetTypeID(close) == AXUIElementGetTypeID() {
                    _ = AXUIElementPerformAction(close as! AXUIElement, kAXPressAction as CFString)
                }
                if !wasRunning { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.terminate() }
                // Someone who went on in another app stays there.
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                if previous?.bundleIdentifier != "com.apple.systempreferences", front == nil || front == "com.apple.systempreferences" { previous?.activate(options: []) }
            }
            completion(target, message)
        }
        func poll() {
            guard deadline.isOpen else {
                finish(nil, "Sound output not found or connection timed out: \(name)"); return
            }
            var matched = false
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first {
                let root = AOMAX.app(app.processIdentifier)
                AXUIElementSetMessagingTimeout(root, 0.5)
                let windows = self.attribute(root, kAXWindowsAttribute, deadline: deadline) as? [AXUIElement] ?? []
                for window in windows where deadline.isOpen {
                    let nodes = self.descendants(window, deadline: deadline)
                    // Stable accessibility identifiers, not numbered groups or
                    // a fixed window title, avoid the old KM hierarchy dependency.
                    if let table = nodes.first(where: { self.hasLabel($0, "OutputSourceTable", deadline: deadline) }) {
                        soundWindow = window
                        let rows = self.children(table, deadline: deadline).filter { self.text($0, kAXRoleAttribute, deadline: deadline) == kAXRowRole }
                        let matches = rows.filter { row in self.descendants(row, deadline: deadline, limit: 100).contains { self.hasLabel($0, name, deadline: deadline) } }
                        if matches.count > 1 { finish(nil, "Multiple output rows have the same name: \(name)"); return }
                        if let row = matches.first {
                            let airPlay = self.descendants(row, deadline: deadline, limit: 100).contains { self.hasLabel($0, "AirPlay", deadline: deadline) }
                            if self.selectedRow(row, deadline: deadline), let current = AudioOutputTarget.current,
                               airPlay ? AudioOutputRestore.transportType(of: current.id) == kAudioDeviceTransportTypeAirPlay
                                       : AudioOutputRestore.name(of: current.id) == name {
                                guard deadline.isOpen else { break }
                                guard selected || origin.device == current else {
                                    finish(nil, "Output changed outside AOM"); return
                                }
                                matched = true
                                stableChecks = current == stableTarget ? stableChecks + 1 : 1
                                stableTarget = current
                                if stableChecks >= 3 { finish(current, "Sound output: \(name) (confirmed in Sound settings)"); return }
                            } else {
                                stableChecks = 0
                                if !selected {
                                    guard deadline.isOpen else { break }
                                    guard AudioOutputOrigin.current == origin else {
                                        finish(nil, "Output changed while opening Sound settings"); return
                                    }
                                    guard deadline.isOpen else { break }
                                    let status = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
                                    if status == .success { selected = true }
                                    else if deadline.isOpen, AudioOutputOrigin.current == origin, deadline.isOpen,
                                            AXUIElementSetAttributeValue(table, kAXSelectedRowsAttribute as CFString, [row] as CFArray) == .success {
                                        selected = true
                                    } else { finish(nil, "Sound settings refused selection: \(name)"); return }
                                }
                            }
                        }
                    } else if let tabGroup = nodes.first(where: { self.hasLabel($0, "InputOutputTab", deadline: deadline) }) {
                        let output = self.descendants(tabGroup, deadline: deadline, limit: 30).first { self.hasLabel($0, "Output", deadline: deadline) || self.hasLabel($0, "출력", deadline: deadline) }
                        if let output, deadline.isOpen { _ = AXUIElementPerformAction(output, kAXPressAction as CFString) }
                    }
                }
            }
            if !matched { stableChecks = 0; stableTarget = nil }
            guard deadline.isOpen else {
                finish(nil, "Sound output not found or connection timed out: \(name)"); return
            }
            walk.asyncAfter(deadline: .now() + 0.25, execute: poll)
        }
        walk.asyncAfter(deadline: .now() + 0.25, execute: poll)
    }
    private static let settingsRouteQueue = DispatchQueue(label: "com.kyw.allofmacos.audio.settings-route", qos: .userInitiated)
}

// MARK: - Absolute volume and microphone mute (1.1.4)

extension AudioOutputService {
    static func isOutputMuted() -> Bool {
        guard let target = AudioOutputTarget.current else { return false }
        return currentMuteState(target.id) ?? (volume(of: target) == 0)
    }

    private static func rawDefaultInputID() -> AudioDeviceID? {
        var property = address(kAudioHardwarePropertyDefaultInputDevice)
        var id: AudioDeviceID = 0; var size = UInt32(MemoryLayout.size(ofValue: id))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr,
              size == MemoryLayout<AudioDeviceID>.size else { return nil }
        return id
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        guard let id = rawDefaultInputID(), id != 0 else { return nil }
        return id
    }

    static func currentInputDeviceID() -> AudioDeviceID? {
        defaultInputDeviceID()
    }

    /// Mute switches on the default input device, one per channel that has one.
    private static func inputMuteProperties(_ device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        [kAudioObjectPropertyElementMain, 1, 2].compactMap { element -> AudioObjectPropertyAddress? in
            var property = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeInput)
            property.mElement = element
            var writable: DarwinBoolean = false
            guard AudioObjectHasProperty(device, &property),
                  AudioObjectIsPropertySettable(device, &property, &writable) == noErr, writable.boolValue else { return nil }
            return property
        }
    }

    private static var currentInputTarget: AudioOutputTarget? {
        AudioOutputOrigin.read(defaultID: rawDefaultInputID, uid: deviceUID)?.device
    }

    /// Toggle only the input the user saw. If even one channel is live, the
    /// safe direction is mute; a read failure is not a known unmuted value.
    @discardableResult
    static func toggleInputMute(expected: AudioOutputDevice? = nil) -> Bool? {
        guard let target = currentInputTarget, target.matches(expected),
              let current = inputMuteState(target.id) else { return nil }
        return setInputMuted(!current, target: target) ? !current : nil
    }

    static func setInputMuted(_ muted: Bool, device: AudioDeviceID) -> Bool {
        guard let target = currentInputTarget, target.id == device else { return false }
        return setInputMuted(muted, target: target)
    }

    private static func setInputMuted(_ muted: Bool, target: AudioOutputTarget) -> Bool {
        let device = target.id
        let properties = inputMuteProperties(device)
        if properties.isEmpty {
            guard let current = inputVolume(device), currentInputTarget == target else { return false }
            let key = "AOMAudioInputUnmute_" + target.uid
            if muted, current > 0 {
                UserDefaults.standard.set(Double(current), forKey: key)
                guard setInputVolume(percent: 0, target: target) else { return false }
            } else if !muted, current == 0 {
                let saved = UserDefaults.standard.object(forKey: key)
                guard let level = AudioNativeVolumeChange.unmutePercent(saved, fallback: .input),
                      setInputVolume(percent: level, target: target) else { return false }
            }
            return inputMuteState(device) == muted && currentInputTarget == target
        }
        var value: UInt32 = muted ? 1 : 0
        for var property in properties {
            guard currentInputTarget == target,
                  AudioObjectSetPropertyData(device, &property, 0, nil, 4, &value) == noErr else { return false }
        }
        return muteValues(device, properties)?.allSatisfy({ $0 == muted }) == true && currentInputTarget == target
    }

    // MARK: - Input Device Discovery & Control

    /// 7.27: cached like `devices()` (and cleared with it on a HAL device
    /// change); each call enumerated every device's streams.
    static func inputDevices() -> [AudioOutputDevice] { cached(.input, read: readInputDevices) }

    private static func readInputDevices() -> [AudioOutputDevice] {
        let devs: [AudioDeviceID] = AOMCoreAudio.list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        return devs.compactMap { id in
            var input = address(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeInput)
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &input, 0, nil, &bytes) == noErr, bytes > 0 else { return nil }
            guard let uid = deviceUID(id) else { return nil }
            return AudioOutputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName))
        }
    }

    @discardableResult
    static func selectInput(uid: String) -> Bool {
        applyInputSelection(uid: uid, current: {
            AudioOutputOrigin.read(defaultID: rawDefaultInputID, uid: deviceUID)
        }, discover: readInputDevices, lookup: deviceUID) { chosen in
            var property = address(kAudioHardwarePropertyDefaultInputDevice)
            var id = chosen
            // Acceptance of a HAL request, not confirmation of an asynchronous
            // route change; the default-input listener reads the actual route.
            return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil,
                                              UInt32(MemoryLayout.size(ofValue: id)), &id) == noErr
        }
    }

    /// The input route can change while discovery is making HAL calls. As for
    /// outputs, a successful read of zero is different from an unknown origin.
    static func applyInputSelection(uid: String, current: () -> AudioOutputOrigin?,
                                    discover: () -> [AudioOutputDevice], lookup: (AudioDeviceID) -> String?,
                                    write: (AudioDeviceID) -> Bool) -> Bool {
        guard !uid.isEmpty, let origin = current(),
              let device = discover().first(where: { $0.uid == uid }),
              let target = AudioOutputTarget(id: device.id, uid: device.uid) else { return false }
        return target.apply(from: origin, current: current, lookup: lookup, write: write)
    }

    private static func inputVolumeProperties(_ device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        var result: [AudioObjectPropertyAddress] = []
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1, 2] {
            var p = address(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeInput)
            p.mElement = element
            var writable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(device, &p, &writable) == noErr, writable.boolValue else { continue }
            if element == kAudioObjectPropertyElementMain { return [p] }
            result.append(p)
        }
        return result
    }
    static func canAdjustInputVolume() -> Bool {
        guard let device = defaultInputDeviceID() else { return false }
        return !inputVolumeProperties(device).isEmpty
    }
    static func canMuteInput() -> Bool {
        guard let device = defaultInputDeviceID() else { return false }
        return !inputMuteProperties(device).isEmpty || !inputVolumeProperties(device).isEmpty
    }
    /// One input device's volume, 0–1 (the mean of its channels).
    static func inputVolume(_ device: AudioDeviceID) -> Float32? {
        var total: Float = 0
        let properties = inputVolumeProperties(device)
        guard !properties.isEmpty else { return nil }
        for var p in properties {
            var value: Float32 = 0, size: UInt32 = 4
            guard AudioObjectGetPropertyData(device, &p, 0, nil, &size, &value) == noErr,
                  size == 4, value.isFinite, (0...1).contains(value) else { return nil }
            total += value
        }
        return total / Float(properties.count)
    }
    @discardableResult
    static func setInputVolume(percent: Double, expected: AudioOutputDevice? = nil) -> Bool {
        guard let target = currentInputTarget, target.matches(expected) else { return false }
        return setInputVolume(percent: percent, target: target)
    }

    private static func setInputVolume(percent: Double, target: AudioOutputTarget) -> Bool {
        guard percent.isFinite, (0...100).contains(percent) else { return false }
        let properties = inputVolumeProperties(target.id)
        guard !properties.isEmpty else { return false }
        var value = Float32(percent / 100)
        for var p in properties {
            guard currentInputTarget == target,
                  AudioObjectSetPropertyData(target.id, &p, 0, nil, 4, &value) == noErr else { return false }
        }
        return currentInputTarget == target
    }

    static func isInputMuted() -> Bool { defaultInputDeviceID().flatMap(inputMuteState) ?? false }

    static func inputMuteState(_ device: AudioDeviceID) -> Bool? {
        let properties = inputMuteProperties(device)
        if properties.isEmpty { return inputVolume(device).map { $0 == 0 } }
        return muteValues(device, properties)?.allSatisfy { $0 }
    }

    // MARK: - System Alert Sounds Volume

    private static let alertVolumeQueue = DispatchQueue(label: "com.kyw.allofmacos.alert-volume", qos: .userInitiated)

    /// The row and its tests share this serial, off-main path. A failed read
    /// is unknown, not zero. All levels are in AppleScript's 0–100 units.
    static func loadSystemAlertVolumePercent(read: (@Sendable () -> Double?)? = nil) async -> Double? {
        await withCheckedContinuation { continuation in
            alertVolumeQueue.async {
                let value: Double?
                if let read { value = read() }
                else { value = runAlertVolumeScript() }
                continuation.resume(returning: value.flatMap { $0.isFinite ? min(100, max(0, $0)) : nil })
            }
        }
    }

    /// Set and read back in a single script. A refused write, a missing
    /// descriptor or a non-numeric result never confirms a mute.
    static func setSystemAlertVolume(percent: Int) async -> Double? {
        guard (0...100).contains(percent) else { return nil }
        return await loadSystemAlertVolumePercent { runAlertVolumeScript(setting: percent) }
    }

    private static func runAlertVolumeScript(setting percent: Int? = nil) -> Double? {
        dispatchPrecondition(condition: .onQueue(alertVolumeQueue))
        let set = percent.map { "set volume alert volume \($0)\n" } ?? ""
        let source = set + "return (alert volume of (get volume settings)) as text"
        let reply = AOMProcessRunner.run("/usr/bin/osascript", ["-e", source], timeout: 5, outputLimit: 1024)
        return alertVolumeReply(succeeded: reply.succeeded, output: reply.stdoutText)
    }

    static func alertVolumeReply(succeeded: Bool, output: String) -> Double? {
        guard succeeded, let value = Int(output.trimmingCharacters(in: .whitespacesAndNewlines)),
              (0...100).contains(value) else { return nil }
        return Double(value)
    }

    // MARK: - Stereo Balance

    static func currentBalance(expected: AudioOutputDevice? = nil) -> Float32 {
        guard let target = AudioOutputTarget.current, target.matches(expected) else { return 0 }
        let device = target.id
        var propLeft = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                  mScope: kAudioDevicePropertyScopeOutput,
                                                  mElement: 1)
        var propRight = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                   mScope: kAudioDevicePropertyScopeOutput,
                                                   mElement: 2)
        // 7.12: a device without per-channel volume (a HomePod, AirPlay)
        // fails both reads. 7.11 ignored the status and reused `size`, which
        // the failed first read had changed, so the HomePod showed "100% R".
        var left: Float32 = 0, right: Float32 = 0
        var leftSize = UInt32(MemoryLayout<Float32>.size), rightSize = leftSize
        guard AudioObjectGetPropertyData(device, &propLeft, 0, nil, &leftSize, &left) == noErr,
              AudioObjectGetPropertyData(device, &propRight, 0, nil, &rightSize, &right) == noErr,
              left.isFinite, right.isFinite else { return 0 }
        let peak = max(left, right)
        guard peak > 0.001, target.isCurrent else { return 0 }
        return (right - left) / peak
    }

    @discardableResult
    static func setBalance(_ balance: Float32, expected: AudioOutputDevice? = nil) -> Bool {
        // Per-channel hardware levels affect the native scalar. Never
        // change them between a queued scalar readback and its unmute.
        guard Thread.isMainThread, !shared.changingVolume, !shared.isSelectingOutput else { return false }
        let generation = outputRouteGeneration
        guard balance.isFinite, let target = AudioOutputTarget.current, target.matches(expected) else { return false }
        let current = { generation == outputRouteGeneration && target.isCurrent && generation == outputRouteGeneration }
        let device = target.id
        var lp = address(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput)
        lp.mElement = 1
        var rp = lp; rp.mElement = 2
        guard let oldLeft = hardwareVolume(device, lp),
              let oldRight = hardwareVolume(device, rp) else { return false }
        let master = max(oldLeft, oldRight)
        let clamped = max(-1, min(1, balance))
        var left = master * (clamped < 0 ? 1 : max(0, 1 - clamped))
        var right = master * (clamped > 0 ? 1 : max(0, 1 + clamped))
        guard current(),
              AudioObjectSetPropertyData(device, &lp, 0, nil, 4, &left) == noErr,
              current() else { return false }
        return AudioObjectSetPropertyData(device, &rp, 0, nil, 4, &right) == noErr && current()
    }
}
