import Foundation
import AudioToolbox
import CoreAudio
import Darwin

/// One output-only HAL client per connected AirPlay device. The local 48 kHz
/// DSP clock is independent of the HAL callback and of the main/UI run loop.
/// macOS owns discovery, pairing, network transport and HomePod remote control.
final class AirPlayOutputRenderer {
    enum State {
        case preparing
        case ready
        case failed(String)
    }
    let deviceID: AudioDeviceID
    /// −1 dBTP: the receiver decodes a lossy stream, whose overshoot would
    /// clip a mix limited to −0.2 dB sample peak (3.3.2 audit), released
    /// slowly enough not to modulate bass (`networkRelease`). 3.3.4 (N334):
    /// levelled first (`AppAudioRenderBus.network()`), so the 1.3 ms
    /// limiter no longer takes several dB off transients Magic Boost lifted.
    let bus = AppAudioRenderBus.network()
    // Replacements of one device share a disposal/start barrier; unrelated
    // receivers must never wait behind its potentially blocking HAL lifecycle.
    private let queue: DispatchQueue
    private let stateLock = NSLock()
    private var phase: State = .preparing
    private let bridge = AirPlayPCMBridge()
    // Everything below is confined to queue; callback only touches bridge.
    private var unit: AudioUnit?
    /// Health checks only; mixing runs on a dedicated realtime thread.
    private var timer: DispatchSourceTimer?
    private var mixerStorage: AirPlayMixThread?
    /// Read by diagnostics on main while the device queue owns its lifetime.
    private var mixer: AirPlayMixThread? {
        get { stateLock.lock(); defer { stateLock.unlock() }; return mixerStorage }
        set { stateLock.lock(); mixerStorage = newValue; stateLock.unlock() }
    }
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var startedAt: TimeInterval = 0
    /// The rate the bridge resamples to and the AUHAL input format uses.
    private var configuredRate: Double = 0
    private var configuredFrames: UInt32 = 0
    private var configuredChannels: UInt32 = 0
    /// What the device itself reported right after the format was applied
    /// (crackle audit 3.3.2, follow-up). Notifications compare against these
    /// readings, like with like: comparing the nominal rate with a rate taken
    /// from the AUHAL format (or the other way round) classified every later
    /// notification as a format change, and each one restarted the unit and
    /// cleared the bridge — at least 150 ms of silence per notification.
    private var baseline = ConfigurationBaseline(nominalRate: 0, deviceRate: 0, channels: 0)
    /// Keeps App Nap and timer coalescing away from the mix clock while this
    /// output exists (start() … tearDown(), device queue only).
    private let napGuard = AirPlayNapGuard(reason: "AirPlay output mixing (realtime audio)")
    private var recoveryEvidence = AirPlayOverloadRecoveryEvidence()
    private var nativeFallback = AirPlayNativeFallbackPolicy()
    private static let recoveryLock = NSLock()
    private static var recoveryBudgets: [String: AirPlayOverloadRecoveryBudget] = [:]
    private func permitsAutomaticRecovery(now: TimeInterval) -> Bool {
        Self.recoveryLock.lock()
        defer { Self.recoveryLock.unlock() }
        var budget = Self.recoveryBudgets[uid] ?? AirPlayOverloadRecoveryBudget()
        let permitted = budget.allow(now: now)
        Self.recoveryBudgets[uid] = budget
        return permitted
    }

    private var stopped = false
    private var failureDelivered = false
    private let changed: () -> Void
    /// Seconds without a HAL render request (or without rendered audio)
    /// before native playback is restored. HomePods can pause a few seconds
    /// on Wi-Fi hiccups; the PCM bridge rides those out.
    static let stallLimit: TimeInterval = 6

    init(deviceID: AudioDeviceID, uid: String = "", changed: @escaping () -> Void) {
        self.deviceID = deviceID
        self.uid = uid
        self.queue = AirPlayDeviceQueues.queue(for: deviceID)
        self.changed = changed
        queue.async { [self] in start() }
    }

    /// The device UID, for the event log (3.3.3, A03).
    let uid: String
    /// Device queue only: this output's registration with the event log.
    private var eventSource: AudioEventLog.Source?
    private var eventName: String { "output:" + (uid.isEmpty ? String(deviceID) : uid) }

    /// Counters for the event log's totals (its poller's queue).
    private var eventCounters: [String: UInt64] {
        var result = bridge.eventCounters
        result["output.reconfigurations"] = reconfigurations.load()
        result["output.ignoredFormatNotices"] = ignoredFormatNotices.load()
        result["output.processorOverloads"] = processorOverloads.load()
        result["output.limiterEngagements"] = bus.limiterEngagements.load()
        result["output.levelerEngagements"] = bus.levelerEngagements.load()
        if let mixer { result["output.mixLateWakes"] = mixer.timeline.lateWakes.load() }
        return result
    }

    var state: State {
        stateLock.lock(); defer { stateLock.unlock() }
        return phase
    }

    private func publish(_ value: State) {
        stateLock.lock(); phase = value; stateLock.unlock()
        DispatchQueue.main.async(execute: changed)
    }

    /// Source removal is the DSP lifetime barrier. HAL teardown can block on
    /// a remote device, so it never runs on the menu / main thread.
    func stop() {
        bus.removeAll()
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            tearDown()
        }
    }

    private func check(_ status: OSStatus, _ operation: String) -> Bool {
        guard status == noErr else {
            fail("AirPlay \(operation) failed (\(status)). Native playback restored; use Reconnect to retry.")
            return false
        }
        return true
    }

    /// Diagnostic reference only. HomePod does not retain this buffer size;
    /// the renderer never writes the physical device's IO size.
    static let preferredIOFrames: UInt32 = 1024

    /// One .error line per device and launch for IO-size problems (device
    /// queue; the set is shared by the renderers that replace each other).
    private static let ioLogLock = NSLock()
    private static var ioLoggedDevices = Set<AudioDeviceID>()
    private func logIOBufferProblemOnce(_ message: String) {
        Self.ioLogLock.lock()
        let first = Self.ioLoggedDevices.insert(deviceID).inserted
        Self.ioLogLock.unlock()
        if first { GestureLog.shared.logFromAnyThread(message, level: .error) }
    }

    // No periodic IO-size property writes on a running HomePod. The static
    // legacy policy above is retained for test/documentation compatibility,
    // but no control path invokes it after AudioOutputUnitStart.

    private func start() {
        guard !stopped else { return }
        // Held until tearDown (every failure path goes through fail →
        // tearDown, and stop → tearDown); begin/end run on this queue.
        napGuard.acquire()
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else {
            fail("AirPlay output component unavailable. Native playback restored."); return
        }
        var instance: AudioUnit?
        guard check(AudioComponentInstanceNew(component, &instance), "create") else { return }
        guard let instance else { fail("AirPlay output instance unavailable. Native playback restored."); return }
        unit = instance
        var off: UInt32 = 0
        var on: UInt32 = 1
        var id = deviceID
        guard check(AudioUnitSetProperty(instance, kAudioOutputUnitProperty_EnableIO,
                    kAudioUnitScope_Input, 1, &off, 4), "disable input"),
              check(AudioUnitSetProperty(instance, kAudioOutputUnitProperty_EnableIO,
                    kAudioUnitScope_Output, 0, &on, 4), "enable output"),
              check(AudioUnitSetProperty(instance, kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global, 0, &id, 4), "select device") else { return }
        var hardware = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: hardware))
        guard check(AudioUnitGetProperty(instance, kAudioUnitProperty_StreamFormat,
                    kAudioUnitScope_Output, 0, &hardware, &size), "read format"),
              hardware.mSampleRate.isFinite, (8000...192000).contains(hardware.mSampleRate),
              hardware.mChannelsPerFrame >= 2 else {
            fail("AirPlay stereo output format unavailable. Native playback restored."); return
        }
        // AUHAL does not provide arbitrary sample rate conversion. Match the
        // device clock here; bridge converts from the fixed local mixing rate.
        var format = AudioStreamBasicDescription(mSampleRate: hardware.mSampleRate,
            mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var maximum: UInt32 = 16384
        guard check(AudioUnitSetProperty(instance, kAudioUnitProperty_StreamFormat,
                    kAudioUnitScope_Input, 0, &format, UInt32(MemoryLayout.size(ofValue: format))), "set format"),
              check(AudioUnitSetProperty(instance, kAudioUnitProperty_MaximumFramesPerSlice,
                    kAudioUnitScope_Global, 0, &maximum, 4), "set buffer limit") else { return }
        // Read only. The receiver accepts a 1024-frame write but runs at
        // 128; even setup writes can perturb another active HAL client.
        var frameAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var deviceFrames: UInt32 = 0
        size = 4
        guard check(AudioObjectGetPropertyData(deviceID, &frameAddress, 0, nil, &size, &deviceFrames),
                    "read buffer size"), deviceFrames > 0, deviceFrames <= maximum,
              Double(deviceFrames) * 48000 / format.mSampleRate <= 32000 else {
            fail("AirPlay buffer size unsupported. Native playback restored."); return
        }
        configuredRate = format.mSampleRate
        configuredFrames = deviceFrames
        configuredChannels = hardware.mChannelsPerFrame
        baseline = observedBaseline(unit: instance, appliedRate: format.mSampleRate)
        bridge.configure(outputRate: format.mSampleRate, deviceFrames: Int(deviceFrames))
        var callback = AURenderCallbackStruct(inputProc: { context, _, timeStamp, _, frames, buffers in
            guard let buffers else { return noErr }
            // The device's sample time tells cycles the HAL skipped (an
            // overload is a gap in it), which is what the user hears as a click.
            let stamp = timeStamp.pointee
            let sampleTime = stamp.mFlags.contains(.sampleTimeValid) ? stamp.mSampleTime : -1
            Unmanaged<AirPlayPCMBridge>.fromOpaque(context).takeUnretainedValue()
                .render(frames: Int(frames), output: buffers, sampleTime: sampleTime)
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(bridge).toOpaque())
        guard check(AudioUnitSetProperty(instance, kAudioUnitProperty_SetRenderCallback,
                    kAudioUnitScope_Input, 0, &callback, UInt32(MemoryLayout.size(ofValue: callback))), "set callback"),
              check(AudioUnitInitialize(instance), "initialize") else { return }
        // Silence is prebuffered before any muting process tap is attached.
        bridge.prime()
        startedAt = ProcessInfo.processInfo.systemUptime
        guard check(AudioOutputUnitStart(instance), "start") else { return }
        // Read the actual post-start size without writing the shared device.
        size = 4
        if AudioObjectGetPropertyData(deviceID, &frameAddress, 0, nil, &size, &deviceFrames) == noErr,
           deviceFrames > 0, deviceFrames <= maximum,
           Double(deviceFrames) * 48000 / format.mSampleRate <= 32000 {
            configuredFrames = deviceFrames
            bridge.updateDeviceFrames(Int(deviceFrames))
        }
        GestureLog.shared.logFromAnyThread("AirPlay output: \(Int(format.mSampleRate)) Hz, \(configuredFrames)-frame IO",
                                           level: .noMatch)
        // HomePod can ignore an accepted 1024-frame request and continue at
        // 128. Do not reapply a HAL device property periodically while audio
        // is running: on this receiver even a same-value set disrupts IO.
        // Read the device size for diagnostics and adapt the bridge instead.
        if configuredFrames < Self.preferredIOFrames {
            logIOBufferProblemOnce("AirPlay HAL retains \(configuredFrames)-frame IO; " +
                "AOM will avoid further live IO-size writes and use its buffered realtime bridge")
        }
        for selector in [kAudioDevicePropertyDeviceIsAlive, kAudioDevicePropertyNominalSampleRate,
                         kAudioDevicePropertyBufferFrameSize, kAudioDevicePropertyStreamConfiguration] {
            var address = AudioObjectPropertyAddress(mSelector: selector,
                mScope: selector == kAudioDevicePropertyStreamConfiguration ? kAudioDevicePropertyScopeOutput : kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.configurationChanged()
            }
            if AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, listener) == noErr {
                listeners.append((address, listener))
            }
        }
        // 3.3.3 (A01): the HAL's own word for an IO cycle that ran past its
        // deadline (kAudioDeviceProcessorOverload, documented in
        // AudioHardware.h; sent from the IO thread, delivered here on the
        // device queue). Counted beside the sample-time gaps it explains.
        var overloadAddress = AudioObjectPropertyAddress(mSelector: kAudioDeviceProcessorOverload,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let overloadListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.processorOverloaded()
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &overloadAddress, queue, overloadListener) == noErr {
            listeners.append((overloadAddress, overloadListener))
        }
        // The share of the IO cycle's client portion the HAL gives this
        // process (kAudioDevicePropertyIOCycleUsage, 0…1). 1, the default,
        // is already the most: the IO thread starts as early as it can, and
        // a lower value would only shorten AOM's time. Read, not set.
        var usageAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOCycleUsage,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var usage: Float32 = 0
        size = 4
        if AudioObjectGetPropertyData(deviceID, &usageAddress, 0, nil, &size, &usage) == noErr, usage.isFinite {
            ioCycleUsageBits.store(UInt64(usage.bitPattern))
        }
        let thread = AirPlayMixThread(bus: bus, bridge: bridge)
        thread.start()
        mixer = thread
        // 3.3.3 (A03): the HAL thread's ring (gaps, bridge trims/underruns),
        // the mix thread's (limiter, late wake-ups) and the counters.
        eventSource = AudioEventLog.shared.register(name: eventName, rings: [bridge.events, bus.events]) { [weak self] in
            self?.eventCounters ?? [:]
        }
        let usageBits = ioCycleUsageBits.load()
        AudioEventLog.shared.record(.outputStarted, source: eventName, value: Int64(configuredFrames),
            detail: "AirPlay \(Int(configuredRate)) Hz, \(configuredFrames)-frame IO, IO cycle usage "
                + (usageBits == 0 ? "unread" : String(format: "%.2f", Float(bitPattern: UInt32(truncatingIfNeeded: usageBits)))))
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(15))
        source.setEventHandler { [weak self] in self?.checkHealth() }
        timer = source
        source.resume()
    }

    /// What a device notification means for the running output (3.3.2).
    /// Until 3.3.1 any difference failed the output: the taps were released
    /// and the HomePod reconnected seconds later, a gap of several seconds
    /// for a change as small as a new IO buffer size.
    enum ConfigurationChange: Equatable {
        case none
        /// The IO buffer size changed: retarget the bridge, keep playing.
        case bufferSize(UInt32)
        /// Rate or channel layout changed: reapply the format in place.
        case format
        /// The device is gone.
        case lost
    }

    /// nil arguments are reads that failed; a failed read on a live device is
    /// treated as transient (the health check catches a real stall).
    /// One configured rate for both readings (kept for existing callers).
    static func classify(alive: UInt32?, frames: UInt32?, nominalRate: Double?, deviceRate: Double?,
                         channels: UInt32?, configuredRate: Double, configuredFrames: UInt32,
                         configuredChannels: UInt32) -> ConfigurationChange {
        classify(alive: alive, frames: frames, nominalRate: nominalRate, deviceRate: deviceRate, channels: channels,
                 baseline: ConfigurationBaseline(nominalRate: configuredRate, deviceRate: configuredRate,
                                                 channels: configuredChannels),
                 configuredFrames: configuredFrames)
    }

    /// What the device reported once the current format was applied. Each
    /// reading is compared with the same reading taken then: the device's
    /// nominal rate and the AUHAL's hardware format can legitimately differ,
    /// and comparing either with the other's value made every notification
    /// a "format change" (unit restart and bridge clear, again and again).
    struct ConfigurationBaseline: Equatable {
        var nominalRate: Double
        var deviceRate: Double
        var channels: UInt32
    }

    /// The baseline from readings right after the format was applied; a
    /// failed read falls back to the applied rate.
    static func baseline(appliedRate: Double, nominalRate: Double?, deviceRate: Double?,
                         channels: UInt32) -> ConfigurationBaseline {
        ConfigurationBaseline(nominalRate: nominalRate ?? appliedRate, deviceRate: deviceRate ?? appliedRate,
                              channels: channels)
    }

    static func classify(alive: UInt32?, frames: UInt32?, nominalRate: Double?, deviceRate: Double?,
                         channels: UInt32?, baseline: ConfigurationBaseline,
                         configuredFrames: UInt32) -> ConfigurationChange {
        // A failed property read is not evidence that the device died.
        // The callback watchdog still detects an actual disconnected/stalled IO.
        if let alive, alive == 0 { return .lost }
        if let nominalRate, nominalRate != baseline.nominalRate { return .format }
        if let deviceRate, deviceRate != baseline.deviceRate { return .format }
        if let channels, channels != baseline.channels { return .format }
        if let frames, frames > 0, frames != configuredFrames { return .bufferSize(frames) }
        return .none
    }

    /// Reads the device's nominal rate and the AUHAL hardware format now
    /// (device queue, after the unit took its format).
    private func observedBaseline(unit: AudioUnit, appliedRate: Double) -> ConfigurationBaseline {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var nominal: Double = 0
        var size: UInt32 = 8
        let nominalOK = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &nominal) == noErr
        var hardware = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout.size(ofValue: hardware))
        let hardwareOK = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0,
                                              &hardware, &size) == noErr
        return Self.baseline(appliedRate: appliedRate, nominalRate: nominalOK ? nominal : nil,
                             deviceRate: hardwareOK ? hardware.mSampleRate : nil,
                             channels: hardwareOK ? hardware.mChannelsPerFrame : configuredChannels)
    }

    /// In-place format changes survived (diagnostics; written on the device queue).
    let reconfigurations = AudioAtomicCounter()
    /// kAudioDeviceProcessorOverload notifications (device queue).
    let processorOverloads = AudioAtomicCounter()
    /// kAudioDevicePropertyIOCycleUsage read at start (Float32 bits; 0: unread).
    private let ioCycleUsageBits = AudioAtomicCounter()

    private func processorOverloaded() {
        guard !stopped else { return }
        processorOverloads.add()
        AudioEventLog.shared.record(.overload, source: eventName, detail: AudioSystemLoad.overloadDetail())
        // Health polling correlates sustained faults; one notification must
        // not schedule an immediate output/tap teardown.
    }

    private func configurationChanged(confirmed: Bool = false) {
        guard !stopped, !failureDelivered, let unit else { return }
        // HAL sends redundant notifications during route settlement. A
        // notification alone must never tear down a playing connection.
        var alive: UInt32 = 0
        var frames: UInt32 = 0
        var rate: Double = 0
        var format = AudioStreamBasicDescription()
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 4
        let aliveStatus = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &alive)
        address.mSelector = kAudioDevicePropertyBufferFrameSize; size = 4
        let bufferStatus = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &frames)
        address.mSelector = kAudioDevicePropertyNominalSampleRate; size = 8
        let rateStatus = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &rate)
        size = UInt32(MemoryLayout.size(ofValue: format))
        let formatStatus = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output, 0, &format, &size)
        let change = Self.classify(alive: aliveStatus == noErr ? alive : nil,
                                   frames: bufferStatus == noErr ? frames : nil,
                                   nominalRate: rateStatus == noErr ? rate : nil,
                                   deviceRate: formatStatus == noErr ? format.mSampleRate : nil,
                                   channels: formatStatus == noErr ? format.mChannelsPerFrame : nil,
                                   baseline: baseline, configuredFrames: configuredFrames)
        switch change {
        case .none:
            break
        case .lost:
            fail("AirPlay device disconnected. Native playback restored; use Reconnect to retry.")
        case .bufferSize(let size):
            guard size <= 16384, Double(size) * 48000 / configuredRate <= 32000 else {
                fail("AirPlay buffer size unsupported. Native playback restored."); return
            }
            configuredFrames = size
            bridge.updateDeviceFrames(Int(size))
            AudioEventLog.shared.record(.bufferSize, source: eventName, value: Int64(size), detail: "IO buffer size changed")
            // A smaller buffer is diagnostic; preserve the running stream.
            if size < Self.preferredIOFrames {
                logIOBufferProblemOnce("AirPlay HAL changed IO size to \(size) while running; " +
                    "AOM will preserve the stream rather than write the live device property")
            }
        case .format:
            // A notice that leaves AOM's stream as it is (the same rate, at
            // least stereo) refreshes the baseline instead of restarting the
            // unit, and a new rate is confirmed 250 ms later first (crackle
            // audit 3.3.2, follow-up): every restart is a gap the receiver
            // hears, and the HAL sends such notices during route settlement.
            switch Self.formatResponse(nominalRate: rateStatus == noErr ? rate : nil,
                                       deviceRate: formatStatus == noErr ? format.mSampleRate : nil,
                                       channels: formatStatus == noErr ? format.mChannelsPerFrame : nil,
                                       configuredRate: configuredRate, confirmed: confirmed) {
            case .refreshBaseline:
                baseline = observedBaseline(unit: unit, appliedRate: configuredRate)
                ignoredFormatNotices.add()
                AudioEventLog.shared.record(.formatNotice, source: eventName, detail: "format notice; stream unchanged, no restart")
            case .confirmLater:
                guard !formatRecheckPending else { return }
                formatRecheckPending = true
                queue.asyncAfter(deadline: .now() + Self.formatConfirmDelay) { [weak self] in
                    guard let self else { return }
                    self.formatRecheckPending = false
                    self.configurationChanged(confirmed: true)
                }
            case .reconfigure:
                if !reconfigure(unit, nominalRate: rateStatus == noErr ? rate : nil) {
                    fail("AirPlay device format changed and could not be reapplied. Native playback restored; use Reconnect to retry.")
                }
            }
        }
    }

    /// Format notices that changed nothing AOM depends on (diagnostics).
    let ignoredFormatNotices = AudioAtomicCounter()
    /// A rate change waits this long to be confirmed by a second reading.
    static let formatConfirmDelay: TimeInterval = 0.25
    /// Device queue only.
    private var formatRecheckPending = false

    /// What a format notice does.
    enum FormatResponse: Equatable {
        /// AOM's stream is unchanged: new baseline readings, no restart.
        case refreshBaseline
        /// Read again after `formatConfirmDelay`; act only if it holds.
        case confirmLater
        /// Restart the unit with the new format in place.
        case reconfigure
    }

    /// The rate AOM's stream would run at is the nominal rate (else the
    /// AUHAL hardware rate); while it equals the configured rate and the
    /// device is still at least stereo, `reconfigure` would apply the same
    /// format again, so nothing restarts.
    static func formatResponse(nominalRate: Double?, deviceRate: Double?, channels: UInt32?,
                               configuredRate: Double, confirmed: Bool) -> FormatResponse {
        let stereo = channels.map { $0 >= 2 } ?? true
        let rate = nominalRate ?? deviceRate ?? configuredRate
        if stereo, rate.isFinite, abs(rate - configuredRate) < 0.5 { return .refreshBaseline }
        return confirmed ? .reconfigure : .confirmLater
    }

    /// Applies a new device format in place: the unit stops, takes the new
    /// rate and starts again while the taps, sources and mix clock stay.
    /// The bridge fades its queued audio out and restarts at the new rate.
    private func reconfigure(_ unit: AudioUnit, nominalRate: Double?) -> Bool {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        var hardware = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: hardware))
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0,
                                   &hardware, &size) == noErr, hardware.mChannelsPerFrame >= 2 else { return false }
        let rate = nominalRate ?? hardware.mSampleRate
        guard rate.isFinite, (8000...192000).contains(rate) else { return false }
        var format = AudioStreamBasicDescription(mSampleRate: rate,
            mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        guard AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0,
                                   &format, UInt32(MemoryLayout.size(ofValue: format))) == noErr else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var frames: UInt32 = 0
        size = 4
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &frames) == noErr,
              frames > 0, frames <= 16384, Double(frames) * 48000 / rate <= 32000 else { return false }
        // Only a new rate makes the queued audio wrong. A notification that
        // changed nothing the bridge depends on (channel layout, a reading
        // that only looked different) keeps its audio: clearing it cost at
        // least 150 ms of silence each time.
        if rate != configuredRate {
            bridge.reconfigure(outputRate: rate, deviceFrames: Int(frames))
        } else {
            bridge.updateDeviceFrames(Int(frames))
        }
        guard AudioUnitInitialize(unit) == noErr, AudioOutputUnitStart(unit) == noErr else { return false }
        configuredRate = rate
        configuredFrames = frames
        configuredChannels = hardware.mChannelsPerFrame
        // The readings the next notification is compared with, taken now
        // that the unit runs the new format.
        baseline = observedBaseline(unit: unit, appliedRate: rate)
        reconfigurations.add()
        AudioEventLog.shared.record(.reconfiguration, source: eventName, value: Int64(frames),
                                    detail: "reconfigured in place: \(Int(rate)) Hz, \(frames)-frame IO")
        GestureLog.shared.logFromAnyThread("AirPlay output reconfigured in place: \(Int(rate)) Hz, \(frames)-frame IO",
                                           level: .noMatch)
        return true
    }

    var statistics: [String: Any] {
        var result = bridge.statistics
        let mixer = mixer
        result["delayedMixResets"] = mixer?.delayedMixResets.load() ?? 0
        result["maximumMixDelayMS"] = Double(mixer?.maximumMixDelay.load() ?? 0) / 1_000_000
        result["catchUpBlocks"] = mixer?.catchUpBlocks.load() ?? 0
        result["realtimeMixer"] = mixer?.isRealtime ?? false
        result["reconfigurations"] = reconfigurations.load()
        // Crackle audit 3.3.2, follow-up: format notices that restarted
        // nothing, and IO-size requests the device did not keep.
        result["ignoredFormatNotices"] = ignoredFormatNotices.load()
        // 3.3.3 (A01): the HAL's overload notices, and the cycle share it gives AOM.
        result["processorOverloads"] = processorOverloads.load()
        let usageBits = ioCycleUsageBits.load()
        result["ioCycleUsage"] = usageBits == 0 ? -1 : Double(Float(bitPattern: UInt32(truncatingIfNeeded: usageBits)))
        if let report = mixer?.timeline.report() {
            // Start-up and sustained supply, separately (audit F12).
            result["mixThreadStartMS"] = report.threadStart.map { Double($0) / 1_000_000 } ?? -1
            result["mixFirstBlockMS"] = report.firstMix.map { Double($0) / 1_000_000 } ?? -1
            result["mixRealtimeEffective"] = report.scheduling?.realtime ?? false
            result["mixSchedulingPriority"] = Int(report.scheduling?.priority ?? -1)
            result["mixLateWakes"] = report.lateWakes
            result["mixBudgetLimitedWakes"] = report.budgetLimitedWakes
            if let rate = report.sustainedRate(warmUp: 250_000_000) {
                result["mixSustainedFramesPerSecond"] = rate.framesPerSecond.rounded()
                result["mixWorstLagAfterWakeMS"] = Double(rate.worstLagAfterWake) / 1_000_000
            }
        }
        return result
    }

    /// Queue-confined: the scheduling state last written to the log.
    private var loggedRealtime: Bool?

    /// Says when macOS runs the mix clock outside the realtime band (or
    /// refused the promotion), and when it is realtime again; the mix thread
    /// itself never logs.
    private func logSchedulingChange() {
        guard let mixer, let reading = mixer.timeline.scheduling, reading.realtime != loggedRealtime else { return }
        let previous = loggedRealtime
        loggedRealtime = reading.realtime
        if !reading.realtime {
            let request = mixer.isRealtime ? "realtime accepted but not applied" : "realtime promotion refused"
            GestureLog.shared.logFromAnyThread(
                "AirPlay mix clock runs timeshare at priority \(reading.priority) (\(request)); catching up without a time budget",
                level: .error)
        } else if previous == false {
            GestureLog.shared.logFromAnyThread("AirPlay mix clock runs realtime again (priority \(reading.priority))",
                                               level: .noMatch)
        }
    }

    private func checkHealth() {
        guard !stopped, !failureDelivered else { return }
        logSchedulingChange()
        let health = bridge.health
        let uptime = ProcessInfo.processInfo.systemUptime
        // Rebuild only for a sustained burst of independently correlated
        // faults. Isolated, already-repaired gaps do not justify destroying
        // a running output and every capture tap.
        let unstable = recoveryEvidence.observe(overloads: processorOverloads.load(),
            gaps: bridge.deviceCycleGaps, gapFrames: bridge.deviceGapFrames,
            now: uptime, startedAt: startedAt)
        if nativeFallback.observe(episode: recoveryEvidence.lastEpisodeObserved,
                                  now: uptime),
           case .ready = state, !bus.hasNoLiveSources {
            // The same receiver broke its HAL deadline twice independently:
            // stop participating in its 128-frame hardware clock. Main queue
            // owns the session and safely releases the muting taps.
            DispatchQueue.main.async {
                if #available(macOS 14.2, *) {
                    AppAudioEngine.shared.fallBackToNativeAirPlay(
                        reason: "Repeated HomePod HAL deadline faults; AOM AirPlay effects disabled to restore native audio")
                }
            }
            return
        }
        // Isolated overload/cycle-gap episodes are already repaired by the
        // bridge's clock-skip and fade-in. Resetting every capture tap on the
        // first recovered gap injects a much longer interruption than the HAL
        // miss itself. Only the sustained threshold below may rebuild output.
        if unstable {
            if case .ready = state, !bus.hasNoLiveSources, permitsAutomaticRecovery(now: uptime) {
                AudioEventLog.shared.record(.outputAutoRecovery, source: eventName,
                    detail: "Sustained HAL faults: 3 correlated overload/gap episodes within 10 seconds; rebuilding output and taps")
                fail("HomePod sustained HAL failures. Native playback restored; AOM will reconnect.")
                return
            }
            AudioEventLog.shared.record(.outputAutoRecoverySuppressed, source: eventName,
                detail: "sustained HAL recovery suppressed (not ready, idle output, or reconnect budget)")
        }
        if health.invalidFormat {
            fail("AirPlay supplied an unsupported render buffer. Native playback restored.")
        } else if health.lastCallback > 0 && uptime - health.lastCallback > Self.stallLimit {
            fail("AirPlay output stopped requesting audio. Native playback restored; AOM will reconnect.")
        } else if health.lastCallback == 0 && uptime - startedAt > 15 {
            fail("AirPlay output did not start. Native playback restored; AOM will reconnect.")
        } else if health.lastAudio > 0 && uptime - health.lastAudio > Self.stallLimit {
            fail("AirPlay audio buffer could not recover. Native playback restored; AOM will reconnect.")
        } else if case .preparing = state, health.lastAudio > 0 {
            // AudioOutputUnitStart success alone does not prove a live clock.
            publish(.ready)
        }
    }

    private func fail(_ message: String) {
        guard !stopped, !failureDelivered else { return }
        failureDelivered = true
        AudioEventLog.shared.record(.outputFailed, source: eventName, detail: message)
        // Notify main before potentially slow HAL teardown, allowing the owner
        // to release muting taps promptly. No automatic reconnect loop.
        publish(.failed(message))
        tearDown()
    }

    private func tearDown() {
        // The mixer thread exits before the bus or bridge can be released.
        let running = mixer
        mixer = nil
        running?.stop()
        if let source = eventSource {
            // The last records and counts before the rings go (3.3.3, A03).
            AudioEventLog.shared.unregister(source)
            eventSource = nil
            AudioEventLog.shared.record(.outputStopped, source: eventName)
        }
        napGuard.release()
        timer?.cancel(); timer = nil
        for entry in listeners {
            var address = entry.0
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, queue, entry.1)
        }
        listeners.removeAll()
        if let unit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            self.unit = nil
        }
    }
}
