import AOMCore
import AppKit
import CoreAudio

/// What the system holds for one app AOM plays itself: the tap that mutes the
/// app and hears it, a private device over the tap, and the callback that
/// fills the app's transport. Made, started and taken apart on one queue, in
/// that order and off the main thread (9.2): the tap and its device held the
/// main thread each time an app with an effect began to play, 122 ms when it
/// was measured.
@available(macOS 14.2, *)
struct LocalAudioCapture {
    /// Serial, so an app's new capture is made after its old one is gone.
    static let queue = DispatchQueue(label: "com.kyw.allofmacos.audio.capture", qos: .userInitiated)

    /// Why there is no capture, as the app's row says it.
    struct Refusal: Error { let message: String }

    let tapID: AudioObjectID
    let aggregateID: AudioObjectID
    let procID: AudioDeviceIOProcID
    let description: CATapDescription
    let transport: AppAudioTransport
    let sampleRate: Double

    /// On `queue`. The capture isn't running yet.
    static func make(pid: pid_t, bundleID: String, processIDs: [AudioObjectID], isAirPlay: Bool) throws -> LocalAudioCapture {
        let description = AppAudioEngine.captureDescription(processIDs: processIDs, bundleID: bundleID)
        var tapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &tapID)
        guard tapStatus == noErr, tapID != kAudioObjectUnknown else {
            throw Refusal(message: "Cannot capture this app’s audio (\(tapStatus)). Check Screen & System Audio Recording permission.")
        }
        // Capture-only aggregate: no microphone, hardware output streams,
        // or assumptions about the tap being the last buffer in a mixed device.
        let aggregateDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AOM App Audio \(pid)",
            kAudioAggregateDeviceUIDKey: "\(AOMApp.tapAggregatePrefix)\(pid).\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                              kAudioSubTapDriftCompensationKey: true]]
        ]
        var aggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregateDict as CFDictionary, &aggregateID)
        guard aggregateStatus == noErr, aggregateID != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(tapID)
            throw Refusal(message: "Audio capture device could not be created (\(aggregateStatus)).")
        }
        if isAirPlay { preferLargePackets(aggregateID) }
        guard let format = AppAudioEngine.property(tapID, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              AppAudioEngine.supports(format) else {
            takeApart(tapID: tapID, aggregateID: aggregateID, procID: nil)
            throw Refusal(message: "The app audio format or selected output is unavailable.")
        }
        let transport = AppAudioTransport(sampleRate: format.mSampleRate, bufferedForAirPlay: isAirPlay,
                                          requiresStereo: format.mChannelsPerFrame == 2)
        var procID: AudioDeviceIOProcID?
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, input, inputTime, _, _ in
            let stamp = inputTime.pointee
            transport.capture(input, sampleTime: stamp.mFlags.contains(.sampleTimeValid) ? stamp.mSampleTime : -1)
        }
        guard procStatus == noErr, let procID else {
            takeApart(tapID: tapID, aggregateID: aggregateID, procID: nil)
            throw Refusal(message: "Audio capture could not start (\(procStatus)). Check Screen & System Audio Recording permission.")
        }
        return LocalAudioCapture(tapID: tapID, aggregateID: aggregateID, procID: procID, description: description,
                                 transport: transport, sampleRate: format.mSampleRate)
    }

    private static func preferLargePackets(_ aggregateID: AudioObjectID) {
        var address = AudioOutputService.address(kAudioDevicePropertyBufferFrameSize)
        var writable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(aggregateID, &address, &writable) == noErr, writable.boolValue else { return }
        var preferred: UInt32 = 1024
        if let range = AppAudioEngine.property(aggregateID, selector: kAudioDevicePropertyBufferFrameSizeRange, as: AudioValueRange.self),
           range.mMinimum.isFinite, range.mMaximum.isFinite,
           range.mMinimum >= 1, range.mMaximum >= range.mMinimum, range.mMaximum <= 32768 {
            preferred = UInt32(min(range.mMaximum, max(range.mMinimum, Double(preferred))))
        }
        _ = AudioObjectSetPropertyData(aggregateID, &address, 0, nil, 4, &preferred)
    }

    /// One that no session took over.
    func discard() {
        let (tapID, aggregateID, procID) = (tapID, aggregateID, procID)
        Self.queue.async { Self.takeApart(tapID: tapID, aggregateID: aggregateID, procID: procID) }
    }

    /// On `queue`: the callback stops before the device and the tap go. With
    /// the tap the app plays by itself again.
    static func takeApart(tapID: AudioObjectID, aggregateID: AudioObjectID, procID: AudioDeviceIOProcID?) {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        AudioHardwareDestroyAggregateDevice(aggregateID)
        AudioHardwareDestroyProcessTap(tapID)
    }
}
