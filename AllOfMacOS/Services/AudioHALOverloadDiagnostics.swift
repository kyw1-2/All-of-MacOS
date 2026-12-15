import AOMCore
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import os

/// A snapshot at notice delivery, not at the earlier missed IO cycle. Only
/// bounded integers cross the realtime boundary; zero encodes unknown.
struct AudioHALOverloadContext: Equatable {
    static let recentLimitMS: UInt32 = 5_000
    let ioBufferFrames: UInt32?
    let trackedAOMTaps: UInt32?
    let recentDefaultChangeMS: UInt32?
    let recentWakeMS: UInt32?

    init(ioBufferFrames: UInt32?, trackedAOMTaps: UInt32?, recentDefaultChangeMS: UInt32?, recentWakeMS: UInt32?) {
        self.ioBufferFrames = ioBufferFrames.flatMap { $0 == 0 ? nil : $0 }
        self.trackedAOMTaps = trackedAOMTaps
        self.recentDefaultChangeMS = recentDefaultChangeMS.flatMap { $0 <= Self.recentLimitMS ? $0 : nil }
        self.recentWakeMS = recentWakeMS.flatMap { $0 <= Self.recentLimitMS ? $0 : nil }
    }

    private static func word(_ value: UInt32?) -> UInt64 {
        guard let value, value < UInt32.max else { return 0 }
        return UInt64(value) + 1
    }

    private static func number(_ word: UInt64) -> UInt32? {
        let value = UInt32(truncatingIfNeeded: word)
        return value > 0 ? value - 1 : nil
    }

    var words: (UInt64, UInt64) {
        (UInt64(ioBufferFrames ?? 0) | (Self.word(trackedAOMTaps) << 32),
         Self.word(recentDefaultChangeMS) | (Self.word(recentWakeMS) << 32))
    }

    init(value: UInt64, extra: UInt64) {
        self.init(ioBufferFrames: UInt32(truncatingIfNeeded: value),
                  trackedAOMTaps: Self.number(value >> 32),
                  recentDefaultChangeMS: Self.number(extra), recentWakeMS: Self.number(extra >> 32))
    }

    static func recentAge(now: UInt64, previous: UInt64, msPerTick: Double) -> UInt32? {
        guard previous > 0, now >= previous else { return nil }
        let age = Double(now - previous) * msPerTick
        guard age.isFinite, age >= 0, age <= Double(recentLimitMS) else { return nil }
        return UInt32(age)
    }
}

struct AudioHALOverloadDefaultRoute {
    private var lastVerified: AudioOutputOrigin?

    /// A failure is not a switch or a reset of the baseline. Time a later
    /// verified change at the new observation, not at an unknown transition.
    @discardableResult mutating func observe(_ current: AudioOutputOrigin?) -> Bool {
        guard let current else { return false }
        defer { lastVerified = current }
        guard let lastVerified else { return false }
        return lastVerified != current
    }
}

/// All writes occur on control paths. A listener captures atomics once, so a
/// device change before draining cannot substitute the current tap count.
final class AudioHALOverloadState {
    static let shared = AudioHALOverloadState()
    private let taps = AudioAtomicCounter()
    private let route = AudioAtomicCounter()
    private let wake = AudioAtomicCounter()
    let msPerTick: Double

    init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        msPerTick = Double(timebase.numer) / Double(max(1, timebase.denom)) / 1e6
    }

    func setTrackedTapCount(_ count: Int) {
        let word = UInt64(max(0, count)) + 1
        if taps.load() != word { taps.store(word) }
    }
    func noteDefaultChange(at host: UInt64 = mach_continuous_time()) { route.store(host) }
    func noteWake(at host: UInt64 = mach_continuous_time()) { wake.store(host) }
    func snapshot(frames: UInt64, at host: UInt64) -> AudioHALOverloadContext {
        let count = taps.load()
        return AudioHALOverloadContext(
            ioBufferFrames: UInt32(exactly: frames),
            trackedAOMTaps: count == 0 ? nil : UInt32(exactly: count - 1),
            recentDefaultChangeMS: AudioHALOverloadContext.recentAge(now: host, previous: route.load(), msPerTick: msPerTick),
            recentWakeMS: AudioHALOverloadContext.recentAge(now: host, previous: wake.load(), msPerTick: msPerTick))
    }
}

/// One listener's fixed storage. Apple's overload exception can be invoked
/// synchronously from IO; even when listeners overlap there is no waiting.
/// The atomic gate protects the SPSC ring's single-producer contract.
final class AudioHALOverloadCapture {
    let count = AudioAtomicCounter()
    private let active = AudioAtomicCounter(1)
    private let inFlight = AudioAtomicCounter()
    private let writing = AudioAtomicCounter()
    private let missed = AudioAtomicCounter()
    private let ring: AudioEventRing
    private let state: AudioHALOverloadState
    let ioFrames: AudioAtomicCounter
    private var cursor: UInt64 = 0 // diagnostics queue only

    init(ioFrames: AudioAtomicCounter = AudioAtomicCounter(), state: AudioHALOverloadState = .shared, capacity: Int = 64) {
        self.ioFrames = ioFrames
        self.state = state
        ring = AudioEventRing(capacity: capacity)
    }

    func disarm() { active.store(0) }
    var isQuiescent: Bool { inFlight.load() == 0 }

    func notice(at host: UInt64 = mach_continuous_time()) {
        guard active.load() == 1 else { return }
        inFlight.add()
        defer { inFlight.add(UInt64.max) }
        guard active.load() == 1 else { return }
        guard writing.compareExchange(expected: 0, desired: 1) else {
            count.add(); missed.add()
            return
        }
        defer { writing.store(0) }
        guard active.load() == 1 else { return }
        count.add()
        let words = state.snapshot(frames: ioFrames.load(), at: host).words
        ring.push(.overload, value: words.0, extra: words.1, host: host)
    }

    /// Called only off IO, after HAL listener removal for the final drain.
    func read() -> (records: [AudioEventRing.Record], missing: UInt64) {
        let batch = ring.read(from: &cursor)
        return (batch.records, batch.lost + missed.take())
    }

    static func containsNotice(_ count: UInt32, _ addresses: UnsafePointer<AudioObjectPropertyAddress>?) -> Bool {
        guard let addresses else { return false }
        for index in 0..<Int(count) {
            let address = addresses[index]
            if address.mSelector == kAudioDeviceProcessorOverload &&
                address.mScope == kAudioObjectPropertyScopeGlobal &&
                address.mElement == kAudioObjectPropertyElementMain { return true }
        }
        return false
    }
}

/// Validate the registered object and exact physical device, not the current
/// default or a display name. HAL can recycle AudioObjectIDs. A direct stream
/// monitors its private aggregate, not each client on the AirPlay receiver.
struct AudioHALOverloadSource {
    enum Scope: String { case physicalDevice, privateAggregate }

    let objectID: AudioObjectID
    let objectUID: String
    let output: AudioOutputTarget?
    let scope: Scope
    let streamSession: UInt64?
    let legacyReceiver: String
    private let privateOutput: String?
    private static let salt = SymmetricKey(size: .bits256)

    init(objectID: AudioObjectID, outputID: AudioDeviceID, outputUID: String, scope: Scope,
         objectUID: String, streamSession: UInt64? = nil, legacyReceiver: String = "") {
        self.objectID = objectID
        self.objectUID = objectUID
        output = AudioOutputTarget(id: outputID, uid: outputUID)
        self.scope = scope
        self.streamSession = streamSession
        self.legacyReceiver = legacyReceiver
        if let output {
            let digest = HMAC<SHA256>.authenticationCode(for: Data(output.uid.utf8), using: Self.salt)
            privateOutput = "out-" + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        } else {
            privateOutput = nil
        }
    }

    func confirmedOutput(uid: (AudioObjectID) -> String, transport: (AudioDeviceID) -> UInt32?) -> String? {
        guard objectID != kAudioObjectUnknown, !objectUID.isEmpty, let output else { return nil }
        let physical = scope == .physicalDevice
        guard physical ? objectID == output.id && objectUID == output.uid : objectID != output.id else { return nil }
        func matchesExpectedUIDs() -> Bool {
            // Physical scope already proved the listener and output are the same
            // pair, so one UID read on each side of the transport check suffices.
            (physical || uid(objectID) == objectUID) && uid(output.id) == output.uid
        }
        guard matchesExpectedUIDs(), transport(output.id) == kAudioDeviceTransportTypeAirPlay,
              matchesExpectedUIDs() else { return nil }
        return privateOutput
    }

    func holdsOriginalObject(uid: (AudioObjectID) -> String) -> Bool {
        objectID != kAudioObjectUnknown && !objectUID.isEmpty && uid(objectID) == objectUID
    }
}

/// Removal status is not a playback verdict. A failed/no-longer-verifiable
/// removal leaves the HAL's own block reference harmless and disarmed.
enum AudioHALOverloadRemoval: Equatable {
    case removed, badObject, unverifiedObject, failed(OSStatus)

    static func attempt(holdsOriginalObject: () -> Bool, remove: () -> OSStatus) -> Self {
        guard holdsOriginalObject() else { return .unverifiedObject }
        switch remove() {
        case noErr: return .removed
        case kAudioHardwareBadObjectError: return .badObject
        case let status: return .failed(status)
        }
    }

    var label: String {
        switch self {
        case .removed: "removed"
        case .badObject: "bad-object"
        case .unverifiedObject: "unverified-object"
        case .failed: "failed"
        }
    }

    var code: OSStatus? {
        switch self {
        case .removed: noErr
        case .badObject: kAudioHardwareBadObjectError
        case .unverifiedObject: nil
        case .failed(let code): code
        }
    }
}

/// Ownership of precisely one (ID, property address, nil queue, block)
/// registration. The owner installs/removes on its existing control paths;
/// neither the callback nor diagnostics queue changes the HAL.
final class AudioHALOverloadSubscription {
    private let capture: AudioHALOverloadCapture
    private let source: AudioHALOverloadSource
    private let listener: AudioObjectPropertyListenerBlock
    private var stopped = false

    private static func address() -> AudioObjectPropertyAddress {
        AOMCoreAudio.address(kAudioDeviceProcessorOverload)
    }

    init?(capture: AudioHALOverloadCapture, source: AudioHALOverloadSource) {
        guard source.holdsOriginalObject(uid: AudioHALOverloadDiagnostics.uid) else { return nil }
        let listener: AudioObjectPropertyListenerBlock = { count, addresses in
            if AudioHALOverloadCapture.containsNotice(count, addresses) { capture.notice() }
        }
        var address = Self.address()
        // Delivered synchronously from IO by Core Audio. A nil queue avoids
        // waiting for the same control queue that is stopping the IO.
        guard AudioObjectAddPropertyListenerBlock(source.objectID, &address, nil, listener) == noErr else { return nil }
        self.listener = listener
        self.capture = capture
        self.source = source
        AudioHALOverloadDiagnostics.shared.register(capture, source: source)
    }

    func remove() {
        guard !stopped else { return }
        stopped = true
        capture.disarm()
        // Normal stop removes synchronously on the owner's control queue,
        // while the private aggregate still exists.
        let status = Self.removeListener(source, listener: listener)
        AudioHALOverloadDiagnostics.shared.unregister(capture) { status }
    }

    deinit {
        guard !stopped else { return }
        capture.disarm()
        // If an owner drops its token without stop(), no HAL call is made on
        // the final-release thread. Keep only the exact block and identity.
        AudioHALOverloadDiagnostics.shared.unregister(capture) { [source, listener] in
            AudioHALOverloadSubscription.removeListener(source, listener: listener)
        }
    }

    private static func removeListener(_ source: AudioHALOverloadSource,
                                       listener: @escaping AudioObjectPropertyListenerBlock) -> AudioHALOverloadRemoval {
        AudioHALOverloadRemoval.attempt(holdsOriginalObject: {
            source.holdsOriginalObject(uid: AudioHALOverloadDiagnostics.uid)
        }, remove: {
            var address = Self.address()
            // Even if an ID changes after validation, the original block
            // and exact address cannot remove another listener. No retry.
            return AudioObjectRemovePropertyListenerBlock(source.objectID, &address, nil, listener)
        })
    }
}

/// One shared utility queue, active only while an AOM AirPlay listener is
/// installed. Read/order/format on this queue, never on a render/property
/// callback. Missing ring records get one count, not fabricated timestamps.
final class AudioHALOverloadDiagnostics {
    static let shared = AudioHALOverloadDiagnostics()
    private static let logger = Logger(subsystem: AOMApp.bundleID, category: "audio-overload")
    private static let launch = UUID().uuidString.lowercased()
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.audio.overloads", qos: .utility)
    private var captures: [ObjectIdentifier: (AudioHALOverloadCapture, AudioHALOverloadSource)] = [:]
    private var timer: DispatchSourceTimer?

    static func uid(_ id: AudioObjectID) -> String { AOMCoreAudio.string(id, kAudioDevicePropertyDeviceUID) }

    func register(_ capture: AudioHALOverloadCapture, source: AudioHALOverloadSource) {
        queue.async { [self] in
            captures[ObjectIdentifier(capture)] = (capture, source)
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            // Context is captured at notice time; a single coalescible drain
            // for all active listeners is not a realtime or recovery clock.
            timer.schedule(deadline: .now() + .seconds(3), repeating: .seconds(3), leeway: .milliseconds(500))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                for (capture, source) in self.captures.values { self.drain(capture, source: source) }
            }
            self.timer = timer
            timer.resume()
        }
    }

    func unregister(_ capture: AudioHALOverloadCapture, removal: @escaping () -> AudioHALOverloadRemoval) {
        queue.async { [self] in
            let entry = captures.removeValue(forKey: ObjectIdentifier(capture))
            if captures.isEmpty { timer?.cancel(); timer = nil }
            let status = removal()
            guard let (capture, source) = entry else { return }
            // Disarmed regardless of the HAL removal result. Its object may
            // no longer be provable, in which case the final output is null.
            drainRetired(capture, source: source, status: status, retries: 8)
        }
    }

    private func drainRetired(_ capture: AudioHALOverloadCapture, source: AudioHALOverloadSource,
                              status: AudioHALOverloadRemoval, retries: Int) {
        let settled = capture.isQuiescent
        if !settled, retries > 0 {
            queue.asyncAfter(deadline: .now() + .milliseconds(5)) { [self] in
                drainRetired(capture, source: source, status: status, retries: retries - 1)
            }
            return
        }
        drain(capture, source: source)
        let time = Date()
        let fields = Self.removalFields(status, scope: source.scope, streamSession: source.streamSession,
                                        drainComplete: settled, at: time)
        guard let line = Self.jsonLine(fields) else { return }
        AudioEventLog.shared.record(.overloadListenerState, source: "HAL", session: source.streamSession ?? 0,
                                    detail: line, at: time)
        Self.logger.notice("AOMAudioHALListenerState \(line, privacy: .public)")
    }

    private func drain(_ capture: AudioHALOverloadCapture, source: AudioHALOverloadSource) {
        let batch = capture.read()
        guard !batch.records.isEmpty || batch.missing > 0 else { return }
        let now = Date(), host = mach_continuous_time()
        // Lost-context counts are never attributed, so a batch with only
        // loss does not call HAL or look up an identity it cannot report.
        let output = batch.records.isEmpty ? nil : source.confirmedOutput(uid: Self.uid) { id in
            AOMCoreAudio.get(id, kAudioDevicePropertyTransportType, as: UInt32.self)
        }
        for record in batch.records {
            let context = AudioHALOverloadContext(value: record.value, extra: record.extra)
            let age = record.host <= host ? Double(host - record.host) * AudioHALOverloadState.shared.msPerTick / 1000 : 0
            emit(context, count: 1, output: output, source: source, at: now.addingTimeInterval(-age))
        }
        if batch.missing > 0 { emit(nil, count: batch.missing, output: nil, source: source, at: now) }
    }

    private func emit(_ context: AudioHALOverloadContext?, count: UInt64, output: String?,
                      source: AudioHALOverloadSource, at time: Date) {
        let reading = Reading(context: context, count: count, output: output, scope: source.scope,
                              time: time, streamSession: source.streamSession)
        AudioEventLog.shared.recordHALOverload(reading, receiver: output == nil ? "" : source.legacyReceiver)
        guard let line = Self.jsonLine(reading.fields) else { return }
        Self.logger.notice("AOMAudioHALOverload \(line, privacy: .public)")
    }

    private static func jsonLine(_ fields: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func removalFields(_ status: AudioHALOverloadRemoval, scope: AudioHALOverloadSource.Scope,
                              streamSession: UInt64?, drainComplete: Bool, at time: Date) -> [String: Any] {
        var fields: [String: Any] = [
            "evidence": "aom-hal-listener", "operation": "remove", "status": status.label,
            "timestamp": AudioEventLog.Event.timeString(time), "scope": scope.rawValue, "drainComplete": drainComplete,
            "osStatus": NSNull(), "streamSession": NSNull(), "launch": launch,
        ]
        if let code = status.code { fields["osStatus"] = code }
        if let streamSession { fields["streamSession"] = streamSession }
        return fields
    }

    struct Reading: Equatable {
        let context: AudioHALOverloadContext?
        let count: UInt64
        let output: String?
        let scope: AudioHALOverloadSource.Scope
        let time: Date
        var streamSession: UInt64? = nil

        var fields: [String: Any] {
            func json<T>(_ value: T?) -> Any {
                if let value { return value }
                return NSNull()
            }
            let bufferEvidence = scope == .privateAggregate ? "last-aggregate-callback" : "last-device-configuration"
            return [
            "evidence": "aom-hal-notice", "status": context != nil ? "notice" : "lost-context",
            "timestamp": AudioEventLog.Event.timeString(time),
            "timeBasis": context != nil ? "notice-delivery" : "drain",
            "count": count, "scope": scope.rawValue,
            "streamSession": json(streamSession),
            "launch": AudioHALOverloadDiagnostics.launch,
            "output": json(output), "transport": json(output != nil ? "AirPlay" : nil),
            "identityEvidence": json(output != nil ? "listener-object-validated-at-drain" : nil),
            "ioBufferFrames": json(context?.ioBufferFrames),
            "bufferEvidence": json(context?.ioBufferFrames != nil ? bufferEvidence : nil),
            "trackedAOMTaps": json(context?.trackedAOMTaps),
            "recentDefaultChangeMS": json(context?.recentDefaultChangeMS),
            "recentWakeMS": json(context?.recentWakeMS),
            "recentWindowMS": AudioHALOverloadContext.recentLimitMS,
            ]
        }
    }
}
