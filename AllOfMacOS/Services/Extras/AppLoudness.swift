import AOMCore
import Accelerate
import CoreAudio
import Foundation

/// 9.4 (C1): how loud some apps are now, heard beside them: they play on as they
/// do. Kept only while it matters; nothing of the sound is stored.
@available(macOS 14.2, *)
final class AppLoudness: @unchecked Sendable {
    /// The highest of the last moment, as the bits of a Float.
    private let peak = AudioAtomicCounter()
    // All of these on `LocalAudioCapture.queue`.
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var isOver = false

    /// From 0 to about 1. 0 as well while it isn't listening yet.
    var level: Float { Float(bitPattern: UInt32(truncatingIfNeeded: peak.load())) }

    init(of objects: [AudioObjectID]) {
        LocalAudioCapture.queue.async { self.begin(objects) }
    }

    func end() {
        LocalAudioCapture.queue.async {
            self.isOver = true
            self.takeApart()
        }
    }

    private func begin(_ objects: [AudioObjectID]) {
        guard !isOver, !objects.isEmpty else { return }
        let description = CATapDescription(monoMixdownOfProcesses: objects)
        description.name = "AOM Loudness"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr, tap != kAudioObjectUnknown else { return }
        let parts: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AOM Loudness",
            // The same beginning as AOM's other private devices, which its lists leave out.
            kAudioAggregateDeviceUIDKey: "\(AOMApp.tapAggregatePrefix)loudness.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        guard AudioHardwareCreateAggregateDevice(parts as CFDictionary, &device) == noErr, device != kAudioObjectUnknown,
              let format = AppAudioEngine.property(tap, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              AppAudioEngine.supports(format) else { return takeApart() }
        let peak = peak
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil, { _, input, _, _, _ in
            var highest: Float = 0
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                var one: Float = 0
                vDSP_maxmgv(data, 1, &one, vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size))
                highest = max(highest, one)
            }
            // It falls slowly, so that a look a few times a second misses nothing.
            let before = Float(bitPattern: UInt32(truncatingIfNeeded: peak.load())) * 0.9
            peak.store(UInt64(max(highest.isFinite ? highest : 0, before).bitPattern))
        }) == noErr, let proc, AudioDeviceStart(device, proc) == noErr else { return takeApart() }
    }

    private func takeApart() {
        if tap != kAudioObjectUnknown || device != kAudioObjectUnknown {
            LocalAudioCapture.takeApart(tapID: tap, aggregateID: device, procID: proc)
        }
        proc = nil
        tap = AudioObjectID(kAudioObjectUnknown)
        device = AudioObjectID(kAudioObjectUnknown)
        peak.store(0)
    }
}
