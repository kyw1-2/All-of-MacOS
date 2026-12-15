import AOMCore
import CoreAudio
import Foundation

/// A HAL object ID is only a handle. macOS can recycle it after unplugging,
/// and a previously known UID can reconnect under a different ID. A gesture
/// or queued write belongs to the *pair* the user acted on, never a name.
struct AudioOutputTarget: Hashable {
    let id: AudioDeviceID
    let uid: String

    init?(id: AudioDeviceID, uid: String) {
        guard id != 0, !uid.isEmpty, !uid.hasPrefix(AOMApp.tapAggregatePrefix) else { return nil }
        self.id = id
        self.uid = uid
    }

    static var current: Self? { AudioOutputOrigin.current?.device }

    var isCurrent: Bool { self == Self.current }
    var isConnected: Bool { AudioOutputService.deviceUID(id) == uid }

    func matches(_ expected: AudioOutputDevice?) -> Bool {
        guard let expected else { return true }
        return expected.id == id && expected.uid == uid
    }

    /// Used immediately before changing a machine-wide default. Resolving an
    /// old UID can take long enough for the user to have picked another output.
    func apply(from source: AudioOutputOrigin, current: () -> AudioOutputOrigin?,
               lookup: (AudioDeviceID) -> String?, write: (AudioDeviceID) -> Bool) -> Bool {
        guard lookup(id) == uid, current() == source else { return false }
        return write(id)
    }
}

/// A successful HAL read of zero means no default. A failed read, disappearing
/// identity or torn pair is unknown, not permission to change the default.
enum AudioOutputOrigin: Equatable {
    case noneSelected
    case selected(AudioOutputTarget)

    static var current: Self? {
        read(defaultID: AudioOutputService.rawDefaultOutputID, uid: AudioOutputService.deviceUID)
    }

    static func read(defaultID: () -> AudioDeviceID?, uid: (AudioDeviceID) -> String?) -> Self? {
        guard let id = defaultID() else { return nil }
        if id == 0 { return defaultID() == 0 ? .noneSelected : nil }
        guard let value = uid(id), let target = AudioOutputTarget(id: id, uid: value),
              defaultID() == id else { return nil }
        return .selected(target)
    }

    var device: AudioOutputTarget? {
        if case .selected(let target) = self { return target }
        return nil
    }
}

/// The queue owns the in-flight request at index zero. A drag may supersede
/// its own waiting value, never a mute, step or another output's request.
struct AudioVolumeRequest {
    enum Change: Equatable {
        case set(Double), step(Double), toggleMute
    }
    let target: AudioOutputTarget
    let change: Change
    let completion: (Bool) -> Void

    /// Return the superseded callback *after* updating the queue: an action
    /// completion can re-enter this service synchronously.
    func enqueue(in pending: inout [Self]) -> ((Bool) -> Void)? {
        if case .set = change, pending.count >= 2, let waiting = pending.last,
           target == waiting.target, case .set = waiting.change {
            pending[pending.count - 1] = self
            return waiting.completion
        }
        pending.append(self)
        return nil
    }

    /// No switch and no known level: require the user to choose a level
    /// rather than unmuting a newly connected output at an invented volume.
    static func unmutePercent(_ saved: Double?) -> Double? {
        guard let saved, saved.isFinite, saved > 0, saved <= 1 else { return nil }
        return saved * 100
    }
}
