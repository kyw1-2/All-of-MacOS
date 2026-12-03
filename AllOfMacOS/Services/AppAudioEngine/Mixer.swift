import AOMCore
import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Routes by channel count, not buffer count: mono, interleaved stereo and
/// planar stereo all share the same gain/mute/EQ path. Extra outputs are silent.
nonisolated enum Mixer {
    static func clamp(_ gain: Float) -> Float { gain.isFinite ? min(max(gain, 0), 2) : 1 }

    static func mix(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>, box: MixerBox) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        // Cleared first: a cycle whose tap delivered fewer frames (or none)
        // than the output asks for writes only those, and the rest must be
        // silence. 7.28 (audio review P0-4): memset, not vDSP — the clear
        // stays, but the IO thread no longer pulls in Accelerate's code pages.
        for buffer in outputs {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        var peak: Float = 0
        defer { box.publishPeak(peak) }
        guard box.inputBufferOffset < inputs.count else { return }
        box.beginRender()
        let first = inputs[box.inputBufferOffset]
        let planar = first.mNumberChannels == 1 && inputs.count > box.inputBufferOffset + 1
        let channels = planar ? 2 : Int(first.mNumberChannels)
        guard channels > 0, let leftInput = first.mData?.assumingMemoryBound(to: Float.self) else { return }
        let second = planar ? inputs[box.inputBufferOffset + 1] : first
        let rightInput = planar ? second.mData?.assumingMemoryBound(to: Float.self) : leftInput
        var frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * Int(first.mNumberChannels))
        if planar { frames = min(frames, Int(second.mDataByteSize) / MemoryLayout<Float>.size) }
        let outputChannels = outputs.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard outputChannels > 0 else { return }
        // Balance needs a stereo source and a stereo destination. A mono
        // input is duplicated to both sides and a mono output sums them, so
        // attenuating one side there would only lose level: left untouched.
        // Only the first two input channels form the app's bus, so a wider
        // input is balanced on exactly those two.
        let balanced = channels >= 2 && outputChannels >= 2
        var offset = 0
        while offset < frames {
            let count = min(MixerBox.chunk, frames - offset)
            for index in 0..<count {
                let frame = offset + index
                let l = leftInput[planar ? frame : frame * channels]
                let r = planar ? (rightInput?[frame] ?? 0) : leftInput[frame * channels + min(1, channels - 1)]
                box.left[index] = l.isFinite ? l : 0
                box.right[index] = r.isFinite ? r : 0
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
