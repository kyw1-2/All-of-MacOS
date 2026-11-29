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
    private let lock = NSLock()
    private var desiredGain: Float
    private var desiredMuted: Bool
    private var desiredBoost: Bool
    private var desiredOverdrive: Float = 1
    private var desiredDeviceGain: Float = 1
    private var peak: Float = 0
    var peakLevel: Float {
        lock.lock(); defer { lock.unlock() }; return peak
    }
    func publishPeak(_ value: Float) {
        guard lock.try() else { return }
        peak = value
        lock.unlock()
    }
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
    /// The rate the chain runs at: the shared renderer's for queued
    /// sessions, the aggregate's nominal rate on the AirPlay direct path.
    let sampleRate: Double
    let boostProcessor: AudioMagicBoost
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
        let headroom = AudioEQ.headroomGain(app: eq, master: master.eq)
        desiredEQHeadroom = headroom; renderEQHeadroom = headroom
        left = .allocate(capacity: Self.chunk); left.initialize(repeating: 0, count: Self.chunk)
        right = .allocate(capacity: Self.chunk); right.initialize(repeating: 0, count: Self.chunk)
        previousLeft = .allocate(capacity: Self.chunk); previousLeft.initialize(repeating: 0, count: Self.chunk)
        previousRight = .allocate(capacity: Self.chunk); previousRight.initialize(repeating: 0, count: Self.chunk)
    }
    deinit {
        left.deallocate(); right.deallocate(); previousLeft.deallocate(); previousRight.deallocate()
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
        guard lock.try() else { return }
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
        appEQ.process(left, frames: frames, channel: 0)
        appEQ.process(right, frames: frames, channel: 1)
        masterEQ.process(left, frames: frames, channel: 0)
        masterEQ.process(right, frames: frames, channel: 1)
        guard transition else { return }
        for frame in 0..<frames where eqTransitionRemaining > 0 {
            let blend = Float(481 - eqTransitionRemaining) / 480
            left[frame] = previousLeft[frame] + (left[frame] - previousLeft[frame]) * blend
            right[frame] = previousRight[frame] + (right[frame] - previousRight[frame]) * blend
            eqTransitionRemaining -= 1
        }
    }
}
