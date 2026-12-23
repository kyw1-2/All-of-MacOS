import AOMCore
import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

/// A borrowed view for one IO cycle. Capture health and DSP must agree about
/// how many *complete* frames the tap delivered, including both planar sides.
/// No allocation or copying, and the pointers must not escape the callback.
nonisolated struct AudioTapInput {
    private let left: UnsafePointer<Float>
    private let right: UnsafePointer<Float>
    private let stride: Int
    let frames: Int
    let stereo: Bool

    init?(_ input: UnsafePointer<AudioBufferList>, offset: Int = 0, requiresPlanarPair: Bool = false) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard offset >= 0, offset < buffers.count else { return nil }
        let first = buffers[offset]
        let channels = Int(first.mNumberChannels)
        guard channels > 0, let data = first.mData?.assumingMemoryBound(to: Float.self) else { return nil }
        let available = Int(first.mDataByteSize) / (MemoryLayout<Float>.stride * channels)
        guard available > 0 else { return nil }
        left = UnsafePointer(data)
        stride = channels
        if channels == 1, requiresPlanarPair || offset + 1 < buffers.count {
            guard offset + 1 < buffers.count else { return nil }
            let second = buffers[offset + 1]
            guard second.mNumberChannels == 1, let other = second.mData?.assumingMemoryBound(to: Float.self) else { return nil }
            let shared = min(available, Int(second.mDataByteSize) / MemoryLayout<Float>.stride)
            guard shared > 0 else { return nil }
            right = UnsafePointer(other)
            frames = shared
            stereo = true
        } else {
            right = UnsafePointer(data + (channels > 1 ? 1 : 0))
            frames = available
            stereo = channels > 1
        }
    }

    init(interleavedStereo data: UnsafePointer<Float>, frames: Int) {
        left = data; right = data + 1; stride = 2
        self.frames = frames; stereo = true
    }

    /// Whether any frame is more than digital silence.
    var hasSound: Bool {
        (0..<frames).contains { left[$0 * stride] != 0 || right[$0 * stride] != 0 }
    }

    @inline(__always) func sample(_ frame: Int) -> (Float, Float) {
        let index = frame * stride
        return (left[index], right[index])
    }
}

/// Routes by channel count, not buffer count: mono, interleaved stereo and
/// planar stereo all share the same gain/mute/EQ path. Extra outputs are silent.
nonisolated enum Mixer {
    static func clamp(_ gain: Float) -> Float { gain.isFinite ? min(max(gain, 0), 2) : 1 }

    /// Advance every stage by the output clock, not by the input byte count.
    /// A short tap is zero-padded *before* the chain: otherwise delayed audio
    /// stays frozen in Boost/Overdrive and jumps out when capture resumes.
    static func mix(input: AudioTapInput?, frames: Int, output: UnsafeMutablePointer<AudioBufferList>, box: MixerBox) {
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        // A handover can intentionally render less than the destination holds.
        for buffer in outputs {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        var peak: Float = 0
        defer { box.publishPeak(peak) }
        let outputChannels = outputs.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard frames > 0, outputChannels > 0 else { return }
        box.beginRender()
        // Balance needs a stereo source and a stereo destination. A mono
        // input is duplicated to both sides and a mono output sums them, so
        // attenuating one side there would only lose level: left untouched.
        // Only the first two input channels form the app's bus, so a wider
        // input is balanced on exactly those two.
        let balanced = input?.stereo != false && outputChannels >= 2
        var offset = 0
        while offset < frames {
            let count = min(MixerBox.chunk, frames - offset)
            let available = min(count, max(0, (input?.frames ?? 0) - offset))
            if let input {
                for index in 0..<available {
                    let (l, r) = input.sample(offset + index)
                    box.left[index] = l.isFinite ? l : 0
                    box.right[index] = r.isFinite ? r : 0
                }
            }
            if available < count {
                let bytes = (count - available) * MemoryLayout<Float>.stride
                memset(box.left + available, 0, bytes)
                memset(box.right + available, 0, bytes)
            }
            box.filter(frames: count)
            box.boostProcessor.process(left: box.left, right: box.right, frames: count, enabled: box.renderBoost)
            for index in 0..<count {
                let gain = box.gainRamp.next()
                // Both side ramps advance every sample, so a bypassed block
                // never leaves them behind their target.
                let leftBalance = box.leftBalanceRamp.next(), rightBalance = box.rightBalanceRamp.next()
                box.left[index] *= balanced ? gain * leftBalance : gain
                box.right[index] *= balanced ? gain * rightBalance : gain
            }
            // No class reference is copied into a local here (no retain on
            // the render thread). One Overdrive whose release follows the
            // route (`beginRender`).
            box.overdriveProcessor.process(left: box.left, right: box.right, frames: count,
                                           multiplier: box.renderOverdrive)
            for index in 0..<count {
                let frame = offset + index
                // Preserve peaks until the linked limiter on the final summing bus.
                let l = box.left[index].isFinite ? box.left[index] : 0
                let r = box.right[index].isFinite ? box.right[index] : 0
                peak = max(peak, max(abs(l), abs(r)))
                var channel = 0
                for buffer in outputs {
                    let width = Int(buffer.mNumberChannels)
                    if width > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self),
                       frame < Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * width) {
                        for slot in 0..<width {
                            let target = channel + slot
                            data[frame * width + slot] = outputChannels == 1 ? (l + r) * 0.5
                                : (target == box.leftOutputChannel ? l : (target == box.rightOutputChannel ? r : 0))
                        }
                    }
                    channel += width
                }
            }
            offset += count
        }
    }
}
