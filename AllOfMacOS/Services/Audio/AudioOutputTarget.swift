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

/// One volume intent, or adjacent same-direction intents with one confirmed
/// result. Callbacks are flat and counted by the service admission limit.
struct AudioVolumeRequest {
    enum Change: Equatable {
        case set(Double), step(Double), toggleMute
        // A ceiling must neither replace a waiting manual fader change nor
        // be interpreted as a request to turn the output up.
        case limit(Double)
    }
    private struct Member {
        let points: Double
        let submittedAt: TimeInterval
        let complete: (Bool) -> Void
    }

    let id = UUID()
    let target: AudioOutputTarget
    let routeGeneration: UInt64
    let nativeOnly: Bool
    private(set) var change: Change
    private var members: [Member]
    var hasMembers: Bool { !members.isEmpty }

    init(target: AudioOutputTarget, change: Change, routeGeneration: UInt64, nativeOnly: Bool = false,
         submittedAt: TimeInterval = ProcessInfo.processInfo.systemUptime, completion: @escaping (Bool) -> Void) {
        self.target = target
        self.change = change
        self.routeGeneration = routeGeneration
        self.nativeOnly = nativeOnly
        let points: Double
        if case let .step(amount) = change { points = amount }
        else { points = 0 }
        self.members = [.init(points: points, submittedAt: submittedAt, complete: completion)]
    }

    var completion: (Bool) -> Void {
        let members = members
        return { applied in members.forEach { $0.complete(applied) } }
    }

    func matches(target: AudioOutputTarget?, generation: UInt64) -> Bool {
        self.target == target && routeGeneration == generation
    }

    var isCurrent: Bool {
        // A fresh ID/UID read is required even before a HAL listener arrives.
        guard AudioOutputService.outputRouteGeneration == routeGeneration else { return false }
        return matches(target: AudioOutputTarget.current, generation: AudioOutputService.outputRouteGeneration)
    }

    fileprivate mutating func mergeSteps(_ next: Self, points: Double) -> Bool {
        guard members.count + next.members.count <= AudioVolumeAdmission.capacity else { return false }
        // Clamp a monotonic run to the full 0–100% range. Never net
        // direction changes: +10, -5 from 98% must leave 95%.
        change = .step(Self.bounded(points))
        members.append(contentsOf: next.members)
        return true
    }

    fileprivate mutating func expireSteps(at now: TimeInterval) -> [(Bool) -> Void] {
        guard case .step = change else { return [] }
        var fresh: [Member] = []
        var expired: [(Bool) -> Void] = []
        var points = 0.0
        for member in members {
            if now - member.submittedAt >= AudioVolumeQueue.maximumStepAge {
                expired.append(member.complete)
            } else {
                fresh.append(member)
                points += member.points
            }
        }
        if !expired.isEmpty {
            members = fresh
            change = .step(Self.bounded(points))
        }
        return expired
    }

    private static func bounded(_ points: Double) -> Double { max(-100, min(100, points)) }
}

/// The waiting queue alone may coalesce. Once dispatched, its request and
/// completion set are immutable, even if another event arrives mid-readback.
struct AudioVolumeQueue {
    static let maximumWaiting = 6
    static let maximumStepAge = 1.5
    private(set) var waiting: [AudioVolumeRequest] = []
    private(set) var active: AudioVolumeRequest?
    // A rejected direction, mute or set intent still separates what arrived
    // before and after it. Don't fold later input backward across that gap.
    private var tailIsContiguous = true
    var hasWaiting: Bool { !waiting.isEmpty }

    /// Return the rejected or replaced callback after mutating, so that a
    /// synchronous external completion can safely re-enter the service.
    mutating func enqueue(_ request: AudioVolumeRequest) -> ((Bool) -> Void)? {
        if tailIsContiguous, let last = waiting.indices.last,
           let end = waiting.last, request.nativeOnly == end.nativeOnly,
           request.matches(target: end.target, generation: end.routeGeneration) {
            switch (end.change, request.change) {
            case (.set, .set):
                waiting[last] = request
                return end.completion
            case let (.step(queued), .step(next)) where queued > 0 && next > 0 || queued < 0 && next < 0:
                if waiting[last].mergeSteps(request, points: queued + next) { return nil }
                tailIsContiguous = false
                return request.completion
            default:
                break
            }
        }
        guard waiting.count < Self.maximumWaiting else {
            tailIsContiguous = false
            return request.completion
        }
        waiting.append(request)
        tailIsContiguous = true
        return nil
    }

    mutating func beginNext(at now: TimeInterval = ProcessInfo.processInfo.systemUptime)
        -> (request: AudioVolumeRequest, expired: [(Bool) -> Void])? {
        guard active == nil, !waiting.isEmpty else { return nil }
        var next = waiting.removeFirst()
        let expired = next.expireSteps(at: now)
        active = next
        return (next, expired)
    }

    /// A timeout/late completion must never consume a newer active request.
    mutating func complete(_ id: UUID) -> Bool {
        guard active?.id == id else { return false }
        active = nil
        return true
    }
}

/// Limit accepted callbacks before dispatching to main. Even a producer on a
/// background queue cannot enqueue unlimited blocks while main is occupied.
final class AudioVolumeAdmission {
    static let capacity = 32
    private let lock = NSLock()
    private var outstanding = 0

    func reserve() -> Bool {
        lock.withLock {
            guard outstanding < Self.capacity else { return false }
            outstanding += 1
            return true
        }
    }

    func release() {
        lock.withLock { outstanding -= 1 }
    }
}
