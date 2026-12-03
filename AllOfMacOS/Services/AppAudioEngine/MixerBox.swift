import AOMCore
import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Control writes are short and synchronized. The audio callback never waits
/// for the UI; it retains the previous render configuration on contention.
/// Rendering is block based: EQ, Magic Boost, volume with balance and Volume
/// Overdrive run over preallocated deinterleaved chunks.
final class MixerBox {
    static let chunk = 512
    /// 7.28 (audio review P0-4): os_unfair_lock, a C call, instead of NSLock
    /// (an Objective-C message on the IO thread every cycle). The render side
    /// still only try-locks.
    private let lock = AudioUnfairLock()
    private var desiredGain: Float
    private var desiredMuted: Bool
    private var desiredBoost: Bool
    private var desiredOverdrive: Float = 1
    private var desiredDeviceGain: Float = 1
    /// 7.28: the cycle's peak as an atomic word; no lock on either side.
    private let peakBits = AudioAtomicCounter()
    var peakLevel: Float { Float(bitPattern: UInt32(truncatingIfNeeded: peakBits.load())) }
    func publishPeak(_ value: Float) { peakBits.store(UInt64(value.bitPattern)) }
    private var desiredAppEQ: AudioEQProcessor
    private var desiredMasterEQ: AudioEQProcessor
    private var desiredEQHeadroom: Float
    var renderEQHeadroom: Float
    var gainRamp: AudioGainRamp
    private var hasRendered = false
    var previousAppEQ: AudioEQProcessor?
    var previousMasterEQ: AudioEQProcessor?
    var previousEQHeadroom: Float = 1
    var eqTransitionRemaining = 0
    var renderGain: Float
    var renderMuted: Bool
    /// SoundSource-style Magic Boost: on or off, no strength levels.
    var renderBoost = false
    var renderOverdrive: Float = 1
    var renderDeviceGain: Float = 1
    var appEQ: AudioEQProcessor
    var masterEQ: AudioEQProcessor
    /// Unretained views of `appEQ`/`masterEQ`, updated with them (7.28.1).
    private var renderApp: Unmanaged<AudioEQProcessor>
    private var renderMaster: Unmanaged<AudioEQProcessor>
    /// The rate the chain runs at: the shared renderer's for queued
    /// sessions, the aggregate's nominal rate on the AirPlay direct path.
    let sampleRate: Double
    let boostProcessor: AudioMagicBoost
    /// 7.28: frames Magic Boost delays the signal by while it is on (IO thread).
    var boostLatencyFrames: Int { boostProcessor.isActive ? boostProcessor.latencyFrames : 0 }
    /// 7.28.1: everything after the tap that delays the signal now: Magic
    /// Boost while active, Overdrive's limiter while engaged (IO thread).
    var chainLatencyFrames: Int { boostLatencyFrames + overdriveProcessor.latencyFrames }
    /// 3.3.3 (S06): the app's Magic Boost preset (an index into
    /// `AudioBoostPreset.all`); the processor takes it up lock-free.
    var boostPreset: Int {
        get { boostProcessor.presetIndex }
        set { boostProcessor.setPreset(index: newValue) }
    }
    /// Volume Overdrive. While the app plays to AirPlay (`usesNetworkDynamics`)
    /// its limiter releases like the network bus; the release switches in
    /// place (3.3.2 review: a second, preallocated processor took over with a
    /// stale delay line, which could click when an overdriven app moved).
    let overdriveProcessor: AudioVolumeOverdrive
    private let networkDynamicsFlag = AudioAtomicCounter()
    /// Snapshot per callback (render thread only).
    var renderNetworkDynamics = false
    /// Set on the control thread when the app's output is (or stops being)
    /// an AirPlay receiver; one atomic load per callback.
    var usesNetworkDynamics: Bool {
        get { networkDynamicsFlag.load() == 1 }
        set { networkDynamicsFlag.store(newValue ? 1 : 0) }
    }
    /// EQ processors the render thread retired, freed later on the control
    /// thread (`setEffects`) so no deinit/free runs on the mix thread.
    private var retiredAppEQ: AudioEQProcessor?
    private var retiredMasterEQ: AudioEQProcessor?
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    let previousLeft: UnsafeMutablePointer<Float>
    let previousRight: UnsafeMutablePointer<Float>
    var inputBufferOffset = 0 // immutable once the IOProc starts
    var leftOutputChannel = 0
    var rightOutputChannel = 1
    /// Stereo balance is published lock-free into this preallocated box: the
    /// control thread stores the clamped value's bit pattern and the render
    /// callback loads it once per callback (no lock, allocation or ObjC call),
    /// then ramps each side over the same 5 ms as the gain.
    private let balanceBits = AudioAtomicCounter(UInt64(Float(0).bitPattern))
    var leftBalanceRamp = AudioGainRamp(1)
    var rightBalanceRamp = AudioGainRamp(1)
    private var balanceStarted = false

    /// -1 (left) … 0 (centre) … +1 (right).
    var balance: Float {
        get { Float(bitPattern: UInt32(truncatingIfNeeded: balanceBits.load())) }
        set { balanceBits.store(UInt64(AudioBalance.clamp(newValue).bitPattern)) }
    }

    var deviceGain: Float {
        get { lock.lock(); defer { lock.unlock() }; return desiredDeviceGain }
        set { lock.lock(); desiredDeviceGain = Mixer.clamp(newValue); lock.unlock() }
    }
    var gain: Float {
        get { lock.lock(); defer { lock.unlock() }; return desiredGain }
        set { lock.lock(); desiredGain = Mixer.clamp(newValue); lock.unlock() }
    }
    var muted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return desiredMuted }
        set { lock.lock(); desiredMuted = newValue; lock.unlock() }
    }
    var magicBoost: Bool {
        get { lock.lock(); defer { lock.unlock() }; return desiredBoost }
        set { lock.lock(); desiredBoost = newValue; lock.unlock() }
    }
    /// Volume Overdrive multiplier, 1...4 (100–400 %), limited after gain.
    var overdrive: Float {
        get { lock.lock(); defer { lock.unlock() }; return desiredOverdrive }
        set { lock.lock(); desiredOverdrive = AudioVolumeOverdrive.clamp(newValue); lock.unlock() }
    }
    init(gain: Float, muted: Bool, magicBoost: Bool = false, eq: AudioEQ = AudioEQ(),
         sampleRate: Double = SharedOutputRenderer.sampleRate) {
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : SharedOutputRenderer.sampleRate
        self.sampleRate = rate
        boostProcessor = AudioMagicBoost(sampleRate: rate)
        overdriveProcessor = AudioVolumeOverdrive(sampleRate: rate, chunk: MixerBox.chunk)
        desiredGain = Mixer.clamp(gain); renderGain = Mixer.clamp(gain)
        gainRamp = AudioGainRamp(muted ? 0 : Mixer.clamp(gain))
        desiredMuted = muted; renderMuted = muted
        desiredBoost = magicBoost
        let app = AudioEQProcessor(eq), master = AudioEQProcessor(AudioEQ(sampleRate: eq.sampleRate))
        desiredAppEQ = app; appEQ = app
        desiredMasterEQ = master; masterEQ = master
        renderApp = Unmanaged.passUnretained(app); renderMaster = Unmanaged.passUnretained(master)
        let headroom = AudioEQ.headroomGain(app: eq, master: master.eq)
        desiredEQHeadroom = headroom; renderEQHeadroom = headroom
        left = .allocate(capacity: Self.chunk); left.initialize(repeating: 0, count: Self.chunk)
        right = .allocate(capacity: Self.chunk); right.initialize(repeating: 0, count: Self.chunk)
        previousLeft = .allocate(capacity: Self.chunk); previousLeft.initialize(repeating: 0, count: Self.chunk)
        previousRight = .allocate(capacity: Self.chunk); previousRight.initialize(repeating: 0, count: Self.chunk)
    }
    deinit {
        unwireBuffers()
        left.deallocate(); right.deallocate(); previousLeft.deallocate(); previousRight.deallocate()
    }

    /// 7.28 (audio review P0-3): the four chunk buffers the IO thread works
    /// in, wired while an AirPlay direct stream uses this box (per buffer:
    /// `wire` counts pages, so only what was wired is unwired).
    private var wired: [Bool] = []
    private var buffers: [UnsafeMutablePointer<Float>] { [left, right, previousLeft, previousRight] }

    func wireBuffers() {
        guard wired.isEmpty else { return }
        wired = buffers.map { AudioRealtimeMemory.wire($0, count: Self.chunk) }
        // 7.28.1 (audio check 1): the effects' own memory too, and every EQ
        // made from now on (`setEffects`).
        boostProcessor.wireBuffers()
        overdriveProcessor.wireBuffers()
        lock.lock()
        wantsWiredEQ = true
        for processor in [appEQ, masterEQ, desiredAppEQ, desiredMasterEQ] { processor.wireBuffers() }
        lock.unlock()
    }

    /// The EQ processors of a wired box are wired as they are made.
    private var wantsWiredEQ = false
    var eqWired: Bool { lock.lock(); defer { lock.unlock() }; return appEQ.buffersWired && masterEQ.buffersWired }

    var buffersWired: Bool { !wired.isEmpty && wired.allSatisfy { $0 } }

    private func unwireBuffers() {
        for (buffer, ok) in zip(buffers, wired) {
            AudioRealtimeMemory.unwire(UnsafeMutableRawPointer(buffer), bytes: Self.chunk * MemoryLayout<Float>.stride, wired: ok)
        }
        wired = []
    }
    /// `appBoost` is the Magic Boost switch (any value above zero is on).
    func setEffects(app: AudioEQ, master: AudioEQ, appBoost: Int) {
        // Coefficients and headroom are prepared on the control thread. The
        // audio callback uses its previous configuration on lock contention.
        lock.lock(); defer { lock.unlock() }
        if desiredAppEQ.eq != app || desiredMasterEQ.eq != master {
            desiredEQHeadroom = AudioEQ.headroomGain(app: app, master: master)
            // Both chains need independent histories during a crossfade, even
            // if only one EQ changed. Never process the same filter twice.
            desiredAppEQ = AudioEQProcessor(app)
            desiredMasterEQ = AudioEQProcessor(master)
            if wantsWiredEQ { desiredAppEQ.wireBuffers(); desiredMasterEQ.wireBuffers() }
        }
        desiredBoost = appBoost > 0
        // Free what the render thread retired (this thread, under the lock
        // the render thread only try-locks).
        retiredAppEQ = nil; retiredMasterEQ = nil
    }
    func beginRender() {
        renderNetworkDynamics = networkDynamicsFlag.load() == 1
        // An AirPlay route releases Overdrive's limiter like the network bus,
        // switched in place (no second limiter, no stale delay line).
        overdriveProcessor.useNetworkRelease(renderNetworkDynamics)
        // Balance does not wait on the control lock below: one atomic load
        // per callback. The first callback starts at the target; changes ramp.
        let sides = AudioBalance.sideGains(balance)
        if balanceStarted {
            leftBalanceRamp.setTarget(sides.left); rightBalanceRamp.setTarget(sides.right)
        } else {
            leftBalanceRamp = AudioGainRamp(sides.left); rightBalanceRamp = AudioGainRamp(sides.right)
            balanceStarted = true
        }
        guard lock.tryLock() else { return }
        renderGain = desiredGain; renderMuted = desiredMuted
        renderBoost = desiredBoost
        renderOverdrive = desiredOverdrive
        renderDeviceGain = desiredDeviceGain
        if !hasRendered || (eqTransitionRemaining == 0 && appEQ !== desiredAppEQ) {
            if hasRendered {
                // The processor dropped here would be freed on the render
                // (AirPlay mix) thread; park it for `setEffects` instead.
                // A swap needs a new desired chain, which only `setEffects`
                // makes after emptying these slots, so they are free here.
                if retiredAppEQ == nil { retiredAppEQ = previousAppEQ }
                if retiredMasterEQ == nil { retiredMasterEQ = previousMasterEQ }
                previousAppEQ = appEQ; previousMasterEQ = masterEQ
                previousEQHeadroom = renderEQHeadroom
                eqTransitionRemaining = 480
            }
            renderEQHeadroom = desiredEQHeadroom
            if !hasRendered {
                // `setEffects` may have replaced the initial chain before the
                // first callback: park those processors too, or their deinit
                // (a free) would run here, on the render (AirPlay mix) thread.
                if retiredAppEQ == nil, appEQ !== desiredAppEQ { retiredAppEQ = appEQ }
                if retiredMasterEQ == nil, masterEQ !== desiredMasterEQ { retiredMasterEQ = masterEQ }
            }
            appEQ = desiredAppEQ; masterEQ = desiredMasterEQ
            renderApp = Unmanaged.passUnretained(appEQ); renderMaster = Unmanaged.passUnretained(masterEQ)
        }
        let target = renderMuted ? 0 : renderGain * renderDeviceGain
        if !hasRendered { gainRamp = AudioGainRamp(target); hasRendered = true }
        else { gainRamp.setTarget(target) }
        lock.unlock()
    }

    /// Headroom + app EQ + master EQ over the current chunk, crossfading a
    /// replaced curve for 10 ms.
    func filter(frames: Int) {
        let transition = eqTransitionRemaining > 0 && previousAppEQ != nil && previousMasterEQ != nil
        if transition, let previousAppEQ, let previousMasterEQ {
            for frame in 0..<frames {
                previousLeft[frame] = left[frame] * previousEQHeadroom
                previousRight[frame] = right[frame] * previousEQHeadroom
            }
            previousAppEQ.process(previousLeft, frames: frames, channel: 0)
            previousAppEQ.process(previousRight, frames: frames, channel: 1)
            previousMasterEQ.process(previousLeft, frames: frames, channel: 0)
            previousMasterEQ.process(previousRight, frames: frames, channel: 1)
        }
        if renderEQHeadroom != 1 {
            for frame in 0..<frames { left[frame] *= renderEQHeadroom; right[frame] *= renderEQHeadroom }
        }
        // 7.28.1 (audio review P0-4c): no retain/release of the processors
        // on the IO thread; `renderApp`/`renderMaster` always name the
        // processors `appEQ`/`masterEQ` keep alive.
        let left = self.left, right = self.right
        renderApp._withUnsafeGuaranteedRef { eq in
            eq.process(left, frames: frames, channel: 0)
            eq.process(right, frames: frames, channel: 1)
        }
        renderMaster._withUnsafeGuaranteedRef { eq in
            eq.process(left, frames: frames, channel: 0)
            eq.process(right, frames: frames, channel: 1)
        }
        guard transition else { return }
        for frame in 0..<frames where eqTransitionRemaining > 0 {
            let blend = Float(481 - eqTransitionRemaining) / 480
            left[frame] = previousLeft[frame] + (left[frame] - previousLeft[frame]) * blend
            right[frame] = previousRight[frame] + (right[frame] - previousRight[frame]) * blend
            eqTransitionRemaining -= 1
        }
    }
}
