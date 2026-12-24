import AOMCore
import CoreMediaIO
import Foundation

/// 9.4 (E2): whether any camera is on, told on the main queue as it changes, for
/// as long as this is kept. CoreMediaIO's own notices; no camera is opened, so
/// macOS asks for nothing.
@MainActor
final class AOMCameraWatch {
    private let told: (Bool) -> Void
    private var watched: [CMIOObjectID: CMIOObjectPropertyListenerBlock] = [:]
    private(set) var isOn = false

    init(told: @escaping (Bool) -> Void) {
        self.told = told
        listen(CMIOObjectID(kCMIOObjectSystemObject), CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        follow()
        isOn = AOMInUse.isAnyCameraOn()
    }

    deinit {
        for (object, block) in watched {
            var address = AOMInUse.cameraAddress(Self.selector(of: object))
            CMIOObjectRemovePropertyListenerBlock(object, &address, .main, block)
        }
    }

    nonisolated private static func selector(of object: CMIOObjectID) -> CMIOObjectPropertySelector {
        object == CMIOObjectID(kCMIOObjectSystemObject)
            ? CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices) : CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
    }

    private func listen(_ object: CMIOObjectID, _ selector: CMIOObjectPropertySelector) {
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.look() }
        }
        var address = AOMInUse.cameraAddress(selector)
        if CMIOObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr { watched[object] = block }
    }

    /// Cameras come and go.
    private func follow() {
        let now = Set(AOMInUse.cameras())
        for object in watched.keys where object != CMIOObjectID(kCMIOObjectSystemObject) && !now.contains(object) { watched[object] = nil }
        for camera in now where watched[camera] == nil { listen(camera, Self.selector(of: camera)) }
    }

    private func look() {
        follow()
        let now = AOMInUse.isAnyCameraOn()
        guard now != isOn else { return }
        isOn = now
        told(now)
    }
}
