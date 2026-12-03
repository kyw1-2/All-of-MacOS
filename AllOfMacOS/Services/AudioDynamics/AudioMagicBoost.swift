import AOMCore
import Foundation
import Darwin
import AudioToolbox

// 7.27: split out of AudioDynamics.swift (one type per file).

final class AudioMagicBoost {
    static let lookaheadFrames = 512
    static let threshold: Float = 0.9
    static let attackRate: Float = 0.015
    static let releaseRate: Float = 5e-7
    static let maximumGain: Float = 100
    static let kneeStep: Float = 0.1
    static let kneeCeiling: Float = 200
    static let kneeAttackDrop: Float = 5
    static let makeup: Float = 1
    /// 3.3.4 (N334): a block whose peak stays under this (−60 dBFS) releases
    /// like digital silence (a hundredth of the rate), so noise is not lifted.
    static let nearSilence: Float = 0.001

    private let rateScale: Float
    private let fadeStep: Float
    private let delay: UnsafeMutablePointer<Float>
    private var writeIndex = 0
    private var filled = 0
    private(set) var gain: Float = 1
    private var knee: Float = 1
    private(set) var mix: Float = 0
    /// 3.3.3 (S06): the preset the control thread wants (an index into
    /// `AudioBoostPreset.all`) and, render thread only, the one in use, read
    /// from a table made at init (no array or allocation on the render path).
    private let presetSlot = AudioAtomicCounter(0)
    private var appliedPreset = 0
    private let presetCount: Int
    private let table: UnsafeMutablePointer<Float>
    private static let fields = 5
    private var threshold = AudioMagicBoost.threshold
    private var releaseRate = AudioMagicBoost.releaseRate
    private var maximumGain = AudioMagicBoost.maximumGain
    /// The blend's dry share and makeup glide to a new preset's (about 20 ms)
    /// so switching never steps the level.
    private var dry: Float = 0.85, dryTarget: Float = 0.85
    private var makeupGain: Float = AudioMagicBoost.makeup, makeupTarget: Float = AudioMagicBoost.makeup
    private let glide: Float

    init(sampleRate: Double) {
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 48000
        rateScale = Float(44100 / rate)
        fadeStep = Float(1 / (0.04 * rate))
        glide = Float(1 / (0.02 * rate))
        delay = .allocate(capacity: Self.lookaheadFrames * 2)
        delay.initialize(repeating: 0, count: Self.lookaheadFrames * 2)
        let presets = AudioBoostPreset.all
        presetCount = presets.count
        table = .allocate(capacity: presets.count * Self.fields)
        for (index, preset) in presets.enumerated() {
            let row = table + index * Self.fields
            row[0] = preset.threshold; row[1] = preset.releaseScale; row[2] = preset.maximumGain
            row[3] = preset.dry; row[4] = preset.makeup
        }
    }
    deinit {
        AudioRealtimeMemory.unwire(regions: regions, wired: wired)
        delay.deallocate(); table.deallocate()
    }

    /// 7.28.1: wired with a direct stream's mixer (control thread).
    private var wired: [Bool] = []
    private var regions: [(UnsafeMutableRawPointer, Int)] {
        [(UnsafeMutableRawPointer(delay), Self.lookaheadFrames * 2 * MemoryLayout<Float>.stride),
         (UnsafeMutableRawPointer(table), presetCount * Self.fields * MemoryLayout<Float>.stride)]
    }

    func wireBuffers() {
        guard wired.isEmpty else { return }
        wired = AudioRealtimeMemory.wire(regions: regions)
    }

    /// Control thread: the tuning to use from the next block on.
    func setPreset(index: Int) {
        presetSlot.store(UInt64(min(max(0, index), AudioBoostPreset.all.count - 1)))
    }
    var presetIndex: Int { Int(presetSlot.load()) }

    /// Render thread: takes up a new preset (five loads from the table).
    @inline(__always)
    private func adoptPreset() {
        let wanted = Int(presetSlot.load())
        guard wanted != appliedPreset, wanted >= 0, wanted < presetCount else { return }
        appliedPreset = wanted
        let row = table + wanted * Self.fields
        threshold = row[0]
        releaseRate = Self.releaseRate * row[1]
        maximumGain = row[2]
        dryTarget = row[3]
        makeupTarget = row[4]
        if gain > maximumGain { gain = maximumGain }
    }

    /// True while processing or crossfading; false means audio passes untouched.
    var isActive: Bool { mix > 0 || filled > 0 }
    var latencyFrames: Int { Self.lookaheadFrames }

    private func reset() {
        memset(delay, 0, Self.lookaheadFrames * 2 * MemoryLayout<Float>.size)
        writeIndex = 0; filled = 0; gain = 1; knee = 1; mix = 0
    }

    /// In place. `left` and `right` may be the same pointer for mono.
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                 frames: Int, enabled: Bool) {
        guard frames > 0 else { return }
        if !enabled && mix == 0 {
            if filled > 0 { reset() }
            return
        }
        // SoundSource releases a hundred times slower over digital silence so
        // the gain does not climb during a pause and blast the next sound.
        // 3.3.4 (N334): so does AOM over near-silence, a block whose peak
        // stays under −60 dBFS (`nearSilence`). Codec or room noise in a quiet
        // passage is not digital zero, and the full release lifted it about
        // +34 dB in 11 s: a hiss rising for ten seconds. Every block at or
        // above −60 dBFS, and exact zeros, behave as before.
        adoptPreset()
        var silent = true
        for frame in 0..<frames where !(abs(left[frame]) < Self.nearSilence && abs(right[frame]) < Self.nearSilence) {
            silent = false; break
        }
        let release = releaseRate * rateScale * (silent ? 0.01 : 1)
        let attack = Self.attackRate * rateScale
        let capacity = Self.lookaheadFrames
        let gliding = dry != dryTarget || makeupGain != makeupTarget
        for frame in 0..<frames {
            let inputLeft = left[frame].isFinite ? left[frame] : 0
            let inputRight = right[frame].isFinite ? right[frame] : 0
            let slot = writeIndex * 2
            let delayedLeft = delay[slot], delayedRight = delay[slot + 1]
            delay[slot] = inputLeft; delay[slot + 1] = inputRight
            writeIndex += 1
            if writeIndex == capacity { writeIndex = 0 }
            if filled < capacity { filled += 1 }
            // The stereo-linked gain is updated once per channel, as in the
            // reference; an exact zero leaves it unchanged.
            detect(inputLeft, attack: attack, release: release)
            detect(inputRight, attack: attack, release: release)
            if enabled {
                // Only crossfade once the delay line holds real audio.
                if filled >= capacity && mix < 1 { mix = min(1, mix + fadeStep) }
            } else {
                mix = max(0, mix - fadeStep)
            }
            if gliding {
                dry += max(-glide, min(glide, dryTarget - dry))
                makeupGain += max(-glide, min(glide, makeupTarget - makeupGain))
            }
            // The reference blend, makeup × (gain + dry) / 2 (Music: dry 0.85).
            let wet = makeupGain * (gain + dry) * 0.5
            left[frame] = inputLeft + (delayedLeft * wet - inputLeft) * mix
            right[frame] = inputRight + (delayedRight * wet - inputRight) * mix
        }
        if !enabled && mix == 0 { reset() }
    }

    @inline(__always)
    private func detect(_ sample: Float, attack: Float, release: Float) {
        guard sample != 0 else { return }
        if abs(sample * gain) > threshold {
            gain = max(0.0001, gain - max(gain, 1) * attack)
            // The reference can push the knee below 1 (a brief negative
            // release); AOM floors it at 1 so release never lowers the gain.
            if knee > 1 { knee = max(1, knee - Self.kneeAttackDrop) }
        } else {
            let next = gain + release * knee
            if next < maximumGain { gain = next }
            if knee < Self.kneeCeiling { knee += Self.kneeStep }
        }
    }
}
