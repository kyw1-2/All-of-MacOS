import AOMCore
import CoreAudio
import CoreMediaIO
import Foundation

/// 9.4: told when a CoreAudio or CoreMediaIO property changes, until this is
/// let go of. AOM's own way because `AudioObjectRemovePropertyListenerBlock`
/// takes nothing away from Swift: it looks for the block it was given, and
/// Swift makes a new one of the closure at each call. Every listener that was
/// "removed" went on hearing (a check on macOS says so, AOM94ListenerTests).
/// These go by a number instead, which is the same at both ends.
final class AOMPropertyListener: @unchecked Sendable {
    private struct Ear { let queue: DispatchQueue; let told: () -> Void }
    private struct Ears { var last: UInt = 0; var all: [UInt: Ear] = [:] }
    private static let ears = AOMLocked(Ears())
    /// Some notices come from a device's own audio thread, which must not wait
    /// for a lock: they are looked up here.
    private static let relay = DispatchQueue(label: "aom.property-listeners", qos: .userInitiated)

    private let number: UInt
    private let takeAway: () -> Void

    init?(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, on queue: DispatchQueue = .main, told: @escaping () -> Void) {
        let number = Self.enter(Ear(queue: queue, told: told)), data = UnsafeMutableRawPointer(bitPattern: number)
        var wanted = address
        guard AudioObjectAddPropertyListener(object, &wanted, Self.heardAudio, data) == noErr else { Self.leave(number); return nil }
        self.number = number
        takeAway = {
            var address = address
            AudioObjectRemovePropertyListener(object, &address, AOMPropertyListener.heardAudio, data)
        }
    }

    init?(camera object: CMIOObjectID, _ address: CMIOObjectPropertyAddress, on queue: DispatchQueue = .main, told: @escaping () -> Void) {
        let number = Self.enter(Ear(queue: queue, told: told)), data = UnsafeMutableRawPointer(bitPattern: number)
        var wanted = address
        guard CMIOObjectAddPropertyListener(object, &wanted, Self.heardCamera, data) == noErr else { Self.leave(number); return nil }
        self.number = number
        takeAway = {
            var address = address
            CMIOObjectRemovePropertyListener(object, &address, AOMPropertyListener.heardCamera, data)
        }
    }

    /// Nothing more is told from here on, a notice on its way included.
    func remove() {
        if Self.leave(number) { takeAway() }
    }

    /// The same for an object that is gone: CoreAudio isn't asked, which would
    /// only log that it doesn't know the object.
    func forget() { Self.leave(number) }

    deinit { remove() }

    private static func enter(_ ear: Ear) -> UInt {
        ears.withValue { ears in
            ears.last += 1
            ears.all[ears.last] = ear
            return ears.last
        }
    }

    @discardableResult private static func leave(_ number: UInt) -> Bool {
        ears.withValue { $0.all.removeValue(forKey: number) != nil }
    }

    private static let heardAudio: AudioObjectPropertyListenerProc = { _, _, _, data in
        AOMPropertyListener.tell(data)
        return noErr
    }
    private static let heardCamera: CMIOObjectPropertyListenerProc = { _, _, _, data in
        AOMPropertyListener.tell(data)
        return noErr
    }

    private static func tell(_ data: UnsafeMutableRawPointer?) {
        let number = UInt(bitPattern: data)
        relay.async {
            guard let ear = ears.value.all[number] else { return }
            ear.queue.async { if ears.value.all[number] != nil { ear.told() } }
        }
    }
}
