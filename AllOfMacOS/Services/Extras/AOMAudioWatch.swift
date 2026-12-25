import AOMCore
import CoreAudio
import Foundation

/// Told, on the main queue, when a CoreAudio property changes, for as long as
/// this is kept.
final class AOMAudioWatch {
    private let listener: AOMPropertyListener

    init?(_ selector: AudioObjectPropertySelector, of object: AudioObjectID = AudioObjectID(kAudioObjectSystemObject),
          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, told: @escaping @MainActor () -> Void) {
        guard let listener = AOMPropertyListener(object, AOMCoreAudio.address(selector, scope: scope),
                                                 told: { MainActor.assumeIsolated { told() } }) else { return nil }
        self.listener = listener
    }
}

/// What kind of output a device is, asked of CoreAudio.
enum AOMOutputKind {
    static func deviceIDs() -> Set<AudioDeviceID> {
        Set(AOMCoreAudio.list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices, of: AudioDeviceID.self))
    }

    static func transport(_ id: AudioDeviceID) -> UInt32 {
        AOMCoreAudio.get(id, kAudioDevicePropertyTransportType, as: UInt32.self) ?? 0
    }

    static func isBluetooth(_ id: AudioDeviceID) -> Bool {
        [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport(id))
    }

    /// The Mac's own speakers. Earphones in its jack are built in as well, and
    /// say what they are in their data source.
    static func isBuiltInSpeaker(_ id: AudioDeviceID) -> Bool {
        guard transport(id) == kAudioDeviceTransportTypeBuiltIn else { return false }
        let source = AOMCoreAudio.get(id, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, as: UInt32.self)
        return source.map { $0 == Self.internalSpeaker } ?? true
    }

    private static let internalSpeaker: UInt32 = 0x6973_706B // 'ispk'
}
