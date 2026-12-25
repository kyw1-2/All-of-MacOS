import AOMCore
import CoreMediaIO
import Foundation

/// 9.4 (E2): whether any camera is on, told on the main queue as it changes, for
/// as long as this is kept. CoreMediaIO's own notices; no camera is opened, so
/// macOS asks for nothing.
@MainActor
final class AOMCameraWatch {
    private let told: (Bool) -> Void
    private var watched: [CMIOObjectID: AOMPropertyListener] = [:]
    private(set) var isOn = false

    init(told: @escaping (Bool) -> Void) {
        self.told = told
        listen(CMIOObjectID(kCMIOObjectSystemObject), CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        follow()
        isOn = AOMInUse.isAnyCameraOn()
    }

    nonisolated private static func selector(of object: CMIOObjectID) -> CMIOObjectPropertySelector {
        object == CMIOObjectID(kCMIOObjectSystemObject)
            ? CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices) : CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
    }

    private func listen(_ object: CMIOObjectID, _ selector: CMIOObjectPropertySelector) {
        watched[object] = AOMPropertyListener(camera: object, AOMInUse.cameraAddress(selector)) { [weak self] in
            MainActor.assumeIsolated { self?.look() }
        }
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
