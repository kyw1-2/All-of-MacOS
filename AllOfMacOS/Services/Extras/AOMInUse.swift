import AOMCore
import AppKit
import CoreAudio
import CoreMediaIO

/// 9.4: which apps play and record now, asked of CoreAudio once, and whether a
/// camera is on. Nothing here opens a device or asks for a permission.
enum AOMInUse {
    struct Sound: Equatable, Sendable {
        var playing = Set<pid_t>()
        var recording = Set<pid_t>()
    }

    /// Off the main thread. Nil before macOS 14.2, which can't tell the apps apart.
    static func sound() -> Sound? {
        guard #available(macOS 14.2, *), let objects = AppAudioEngine.readProcessObjectList() else { return nil }
        var sound = Sound()
        for (pid, objects) in AppAudioEngine.processObjectsByOwner(objects: objects) {
            for object in objects {
                if AppAudioEngine.property(object, selector: kAudioProcessPropertyIsRunningOutput, as: UInt32.self) == 1 { sound.playing.insert(pid) }
                if AppAudioEngine.property(object, selector: kAudioProcessPropertyIsRunningInput, as: UInt32.self) == 1 { sound.recording.insert(pid) }
            }
        }
        return sound
    }

    // MARK: Cameras

    /// How many of AOM's own windows and recordings have a camera on.
    static let ownCameras = AOMLocked(0)

    static func cameras() -> [CMIOObjectID] {
        var address = cameraAddress(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    static func cameraAddress(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector, mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    /// Some app, any app, reads this camera.
    static func isRunning(_ camera: CMIOObjectID) -> Bool {
        var address = cameraAddress(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        var running: UInt32 = 0, used: UInt32 = 0
        return CMIOObjectGetPropertyData(camera, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &running) == noErr && running != 0
    }

    static func isAnyCameraOn() -> Bool { cameras().contains(where: isRunning) }
}
