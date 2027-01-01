import CoreGraphics
import Foundation
import CoreFoundation

public protocol MonitorBus {
    func ports(for ids: [CGDirectDisplayID]) -> [CGDirectDisplayID: CFTypeRef]
    func probe(_ feature: MonitorVCP, on port: CFTypeRef) -> MonitorVCP.Reading?
    func send(_ packet: [UInt8], to port: CFTypeRef) -> Bool
}

/// Capabilities are learned once per topology. UI reads only the snapshot.
public final class MonitorControls {
    public static let shared = MonitorControls()
    private let bus: MonitorBus?
    private let discovery = DispatchQueue(label: "aom.monitor.discovery", qos: .utility)
    private var queues: [CGDirectDisplayID: DispatchQueue] = [:]
    private let lock = NSLock()
    private var generation = 0
    /// A missing cached level is inconclusive until this display's probe
    /// completes. Other displays can finish and publish readiness first.
    private var discovering = Set<CGDirectDisplayID>()

    public func discoveryPending(_ id: CGDirectDisplayID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return discovering.contains(id)
    }

    public init(bus: MonitorBus? = MonitorI2C()) {
        self.bus = bus
    }

    private struct Key: Hashable {
        let id: CGDirectDisplayID
        let feature: MonitorVCP
    }
    public enum WriteResult { case applied, failed, cancelled }

    /// Only the automatic follower owns a session. Stopping it must not
    /// withdraw an unrelated slider or preset request for the same screen.
    public final class BrightnessSession: Sendable {
        private let ended = AOMLocked(false)
        public init() {}
        public func end() { ended.value = true }
        var isEnded: Bool { ended.value }
    }

    private final class Pending {
        let target: UInt16
        let completion: ((WriteResult) -> Void)?

        let verifyOutput: (() -> Bool)?
        let outputRevision: UInt64
        let session: BrightnessSession?

        init(target: UInt16, verifyOutput: (() -> Bool)?, outputRevision: UInt64, session: BrightnessSession?, completion: ((WriteResult) -> Void)?) {
            self.session = session
            self.verifyOutput = verifyOutput
            self.outputRevision = outputRevision
            self.target = target
            self.completion = completion
        }

        func cancel() {
            if let completion { DispatchQueue.main.async { completion(.cancelled) } }
        }
    }
    private struct Control {
        let port: CFTypeRef
        let queue: DispatchQueue
        var reading: MonitorVCP.Reading
        let readable: Bool
        var pending: Pending?
        var inFlight: Pending?
        /// 7.27: consecutive failed writes; the control is dropped at the third.
        var failures = 0
    }
    public static let failuresBeforeDropping = 3
    private var controls: [Key: Control] = [:]
    /// Write-only monitors cannot confirm a switch. Keep the last requested
    /// input for a clearly *unverified* menu hint, not as a readback.
    private var requestedInputs: [CGDirectDisplayID: UInt16] = [:]
    private var output: (device: UInt32, uid: String, display: CGDirectDisplayID)?

    private var outputRevision: UInt64 = 0

    public func bindOutput(device: UInt32, uid: String, display: CGDirectDisplayID?) {
        lock.lock(); defer { lock.unlock() }
        if output?.device != device || output?.uid != uid || output?.display != display { outputRevision &+= 1 }
        output = display.map { (device, uid, $0) }
    }

    public func outputLevel(device: UInt32, uid: String, softwareGain: Float = 1) -> Float? {
        lock.lock(); defer { lock.unlock() }
        guard let output, !uid.isEmpty, output.device == device, output.uid == uid,
              let level = cachedLevel(output.display, .volume) else { return nil }
        // A queued system-fader value is already the target after removing
        // attenuation. A second keypress must step from it, not scale it twice.
        if controls[Key(id: output.display, feature: .volume)]?.pending?.verifyOutput != nil { return level }
        return level * softwareGain
    }

    public func reset(displays: [CGDirectDisplayID], ready: @escaping () -> Void) {
        lock.lock()
        generation += 1
        let revision = generation
        discovering = bus == nil ? [] : Set(displays)
        for control in controls.values { control.pending?.cancel() }
        controls.removeAll()
        requestedInputs.removeAll()
        output = nil
        queues = queues.filter { displays.contains($0.key) }
        for id in displays where queues[id] == nil {
            queues[id] = DispatchQueue(label: "aom.monitor.ddc.\(id)", qos: .userInitiated)
        }
        let activeQueues = queues
        lock.unlock()
        guard let bus, !displays.isEmpty else { ready(); return }
        discovery.async {
            guard self.isCurrent(revision) else { return }
            let ports = bus.ports(for: displays)
            self.lock.lock()
            guard self.generation == revision else { self.lock.unlock(); return }
            // An unmatched display has no work queued and must not wait forever.
            self.discovering.formIntersection(ports.keys)
            self.lock.unlock()
            let notify = {
                DispatchQueue.main.async { if self.isCurrent(revision) { ready() } }
            }
            if ports.isEmpty { notify() }
            for (id, port) in ports {
                guard let queue = activeQueues[id] else { continue }
                queue.async {
                    // Probe every VCP first. A read failure on 0x60 does not
                    // prove that Set VCP is unsupported, but an I2C port alone
                    // is not proof of any DDC/CI support either.
                    var probed: [MonitorVCP: MonitorVCP.Reading] = [:]
                    for feature in MonitorVCP.allCases {
                        guard self.isCurrent(revision) else { return }
                        if let reading = bus.probe(feature, on: port) { probed[feature] = reading }
                    }
                    let confirmedDDC = !probed.isEmpty
                    for feature in MonitorVCP.allCases {
                        guard self.isCurrent(revision) else { return }
                        guard let reading = probed[feature] ?? (feature == .inputSource && confirmedDDC
                            ? MonitorVCP.Reading(current: 0, maximum: 0) : nil) else { continue }
                        let value = MonitorVCP.Reading(
                            current: MonitorVCP.normalizedRawValue(reading.current, for: feature),
                            maximum: reading.maximum)
                        // An unrecognized input code should not be shown as a
                        // confirmed active input, even when Get VCP responds.
                        let readable = probed[feature] != nil &&
                            (feature != .inputSource || MonitorVCP.validInputSource(value.current))
                        self.lock.lock()
                        if self.generation == revision {
                            self.controls[Key(id: id, feature: feature)] = Control(
                                port: port, queue: queue, reading: value, readable: readable)
                        }
                        self.lock.unlock()
                    }
                    self.lock.lock()
                    if self.generation == revision { self.discovering.remove(id) }
                    self.lock.unlock()
                    notify()
                }
            }
        }
    }

    private func isCurrent(_ revision: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == revision
    }

    public func level(_ id: CGDirectDisplayID, _ feature: MonitorVCP) -> Float? {
        lock.lock(); defer { lock.unlock() }
        return cachedLevel(id, feature)
    }

    private func cachedLevel(_ id: CGDirectDisplayID, _ feature: MonitorVCP) -> Float? {
        guard let control = controls[Key(id: id, feature: feature)] else { return nil }
        guard control.reading.maximum > 0 else { return nil }
        let pending = control.pending?.session?.isEnded == true ? nil : control.pending
        return Float(pending?.target ?? control.reading.current) / Float(control.reading.maximum)
    }

    public func rawValue(_ id: CGDirectDisplayID, _ feature: MonitorVCP) -> UInt16? {
        lock.lock(); defer { lock.unlock() }
        guard let control = controls[Key(id: id, feature: feature)], control.readable else { return nil }
        return control.reading.current
    }

    public func unverifiedRequestedInput(_ id: CGDirectDisplayID) -> UInt16? {
        lock.lock(); defer { lock.unlock() }
        guard controls[Key(id: id, feature: .inputSource)]?.readable == false else { return nil }
        return requestedInputs[id]
    }

    public func supports(_ id: CGDirectDisplayID, _ feature: MonitorVCP) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return controls[Key(id: id, feature: feature)] != nil
    }

    /// Enum VCP values must be passed as raw hardware codes, not percentages.
    @discardableResult
    public func requestRaw(_ id: CGDirectDisplayID, _ feature: MonitorVCP, _ raw: UInt16,
                    completion: ((WriteResult) -> Void)? = nil) -> Bool {
        // Validate exact write codes. Flagged readbacks may be normalized,
        // but sending arbitrary vendor status bits to hardware is unsafe.
        guard (feature == .inputSource && MonitorVCP.validInputSource(raw))
            || (feature == .mute && MonitorVCP.validMuteCode(raw)) else { return false }
        return requestTarget(id, feature, raw, completion: completion)
    }

    /// Every accepted request completes on main, including superseded writes.
    @discardableResult
    public func request(_ id: CGDirectDisplayID, _ feature: MonitorVCP, _ level: Float,
                 completion: ((WriteResult) -> Void)? = nil) -> Bool {
        request(id, feature, level, verifyOutput: nil, completion: completion)
    }

    /// Only an audio-route request supplies a validity check. Plain display
    /// controls (including a monitor's own slider) do not follow the default.
    @discardableResult
    public func request(_ id: CGDirectDisplayID, _ feature: MonitorVCP, _ level: Float,
                        verifyOutput: (() -> Bool)?, session: BrightnessSession? = nil, completion: ((WriteResult) -> Void)?) -> Bool {
        guard level.isFinite, feature != .inputSource, feature != .mute,
              session == nil || feature == .brightness,
              verifyOutput == nil || feature == .volume else { return false }
        lock.lock()
        let target = controls[Key(id: id, feature: feature)]?.reading.scaled(level)
        lock.unlock()
        guard let target else { return false }
        return requestTarget(id, feature, target, verifyOutput: verifyOutput, session: session, completion: completion)
    }

    @discardableResult
    private func requestTarget(_ id: CGDirectDisplayID, _ feature: MonitorVCP, _ target: UInt16,
                               verifyOutput: (() -> Bool)? = nil, session: BrightnessSession? = nil, completion: ((WriteResult) -> Void)?) -> Bool {
        let key = Key(id: id, feature: feature)
        lock.lock(); defer { lock.unlock() }
        guard session?.isEnded != true, var control = controls[key] else { return false }
        let schedule = control.pending == nil
        control.pending?.cancel()
        control.pending = Pending(target: target, verifyOutput: verifyOutput, outputRevision: outputRevision,
                                  session: session, completion: completion)
        controls[key] = control
        if schedule { enqueue(key, generation, control.queue) }
        return true
    }

    private func enqueue(_ key: Key, _ revision: Int, _ queue: DispatchQueue) {
        queue.asyncAfter(deadline: .now() + .milliseconds(45)) { self.flush(key, revision) }
    }

    private func flush(_ key: Key, _ revision: Int) {
        lock.lock()
        guard generation == revision, let control = controls[key], let pending = control.pending else {
            lock.unlock(); return
        }
        if pending.session?.isEnded == true {
            controls[key]?.pending = nil
            lock.unlock()
            pending.cancel()
            return
        }
        controls[key]?.inFlight = pending
        lock.unlock()
        // IOAVService exposes no cancellation API. A stuck driver must not
        // strand the audio action queue, even if the kernel call returns late.
        let timeout = DispatchWorkItem {
            self.lock.lock()
            guard self.generation == revision, let control = self.controls[key],
                  control.inFlight === pending else { self.lock.unlock(); return }
            self.controls[key] = nil
            self.lock.unlock()
            DispatchQueue.main.async {
                control.pending?.completion?(self.isCurrent(revision) ? .failed : .cancelled)
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(250), execute: timeout)
        if let verify = pending.verifyOutput {
            // HAL may block. Never hold the monitor lock or run it in a key tap.
            let valid = verify()
            lock.lock()
            guard generation == revision, let latest = controls[key]?.pending else {
                lock.unlock(); timeout.cancel(); return
            }
            if latest !== pending || !valid || outputRevision != pending.outputRevision || output?.display != key.id {
                controls[key]?.inFlight = nil
                if latest === pending { controls[key]?.pending = nil; pending.cancel() }
                else { enqueue(key, revision, control.queue) }
                lock.unlock(); timeout.cancel(); return
            }
            lock.unlock()
        }
        let acknowledged = bus?.send(key.feature.request(value: pending.target), to: control.port) == true
        // For a readable system output, an I2C acknowledgement is not a
        // confirmed fader level. One Get VCP shares the existing watchdog.
        // Generic and write-only controls keep their existing semantics.
        let requiresReadback = key.feature == .volume && control.readable && pending.verifyOutput != nil
        var readback: MonitorVCP.Reading?
        if acknowledged, requiresReadback {
            // DDC/CI 1.1 §4.4: wait at least 50 ms after Set VCP before
            // issuing another message. This worker is dedicated per display.
            Thread.sleep(forTimeInterval: 0.05)
            let stillPending = lock.withLock {
                generation == revision && controls[key]?.pending === pending &&
                    outputRevision == pending.outputRevision && output?.display == key.id
            }
            if stillPending, pending.verifyOutput?() == true,
               let reported = bus?.probe(.volume, on: control.port), reported.maximum > 0,
               reported.current <= reported.maximum {
                readback = reported
            }
        }
        let verified = readback?.current == pending.target && readback?.maximum == control.reading.maximum
        let ok = acknowledged && (!requiresReadback || verified)
        let routeStillValid = pending.verifyOutput?() != false
        timeout.cancel()
        lock.lock()
        guard generation == revision, let latest = controls[key]?.pending else { lock.unlock(); return }
        controls[key]?.inFlight = nil
        if pending.verifyOutput != nil,
           !routeStillValid || outputRevision != pending.outputRevision || output?.display != key.id {
            if latest === pending { controls[key]?.pending = nil; pending.cancel() }
            else { enqueue(key, revision, control.queue) }
            lock.unlock()
            return
        }
        if let readback { controls[key]?.reading = readback }
        if ok {
            if !requiresReadback {
                controls[key]?.reading = .init(current: pending.target, maximum: control.reading.maximum)
            }
            if key.feature == .inputSource && !control.readable {
                requestedInputs[key.id] = pending.target
            }
            if latest !== pending {
                enqueue(key, revision, control.queue)
                lock.unlock()
                return
            }
            controls[key]?.pending = nil
            controls[key]?.failures = 0
        } else if acknowledged && requiresReadback {
            // The observed value (if readable) is already in the cache.
            // An unconfirmed level is not proof the monitor lost the control.
            if latest !== pending {
                enqueue(key, revision, control.queue)
                lock.unlock()
                return
            }
            controls[key]?.pending = nil
        } else {
            if key.feature == .inputSource { requestedInputs.removeValue(forKey: key.id) }
            // 7.27: one transient I2C failure no longer disables the control
            // for good; three in a row do. A newer request that arrived
            // meanwhile is still sent instead of being dropped with this one.
            let failures = (controls[key]?.failures ?? 0) + 1
            if failures >= Self.failuresBeforeDropping {
                controls[key] = nil
            } else {
                controls[key]?.failures = failures
                if latest !== pending {
                    // requestTarget already cancelled this in-flight request.
                    // Only its replacement still owns a completion.
                    enqueue(key, revision, control.queue)
                    lock.unlock()
                    return
                }
                controls[key]?.pending = nil
            }
        }
        lock.unlock()
        DispatchQueue.main.async {
            let result: WriteResult = self.isCurrent(revision) ? (ok ? .applied : .failed) : .cancelled
            latest.completion?(result)
        }
    }
}
