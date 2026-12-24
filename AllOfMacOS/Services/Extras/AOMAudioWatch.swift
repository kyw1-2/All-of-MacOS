import AOMCore
import CoreAudio
import Foundation

/// Told, on the main queue, when a CoreAudio property changes, for as long as
/// this is kept.
final class AOMAudioWatch {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private var block: AudioObjectPropertyListenerBlock?

    init?(_ selector: AudioObjectPropertySelector, of object: AudioObjectID = AudioObjectID(kAudioObjectSystemObject),
          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, told: @escaping @MainActor () -> Void) {
        self.object = object
        address = AOMCoreAudio.address(selector, scope: scope)
        let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { told() } }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return nil }
        self.block = block
    }

    deinit {
        if let block { AudioObjectRemovePropertyListenerBlock(object, &address, .main, block) }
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
