import CoreAudio
import Foundation

/// The default devices' volume and mute, told as they change: Core Audio's own
/// listeners, nothing polled. System Tools follows both directions; the volume
/// pinned beside AOM's menu bar icon only the output.
@MainActor
final class AudioLevelListener {
    private let followsInput: Bool
    private var changed: (() -> Void)?
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init(followsInput: Bool) { self.followsInput = followsInput }

    func start(_ changed: @escaping () -> Void) {
        guard self.changed == nil else { return }
        self.changed = changed
        bind()
    }

    func stop() {
        changed = nil
        removeAll()
    }

    private func bind() {
        removeAll()
        let system = AudioObjectID(kAudioObjectSystemObject)
        listen(system, AudioOutputService.address(kAudioHardwarePropertyDefaultOutputDevice), rebinds: true)
        listen(system, AudioOutputService.address(kAudioHardwarePropertyDevices), rebinds: true)
        if followsInput { listen(system, AudioOutputService.address(kAudioHardwarePropertyDefaultInputDevice), rebinds: true) }
        var devices = [(AudioOutputService.currentDeviceID(), kAudioDevicePropertyScopeOutput)]
        if followsInput { devices.append((AudioOutputService.defaultInputDeviceID(), kAudioDevicePropertyScopeInput)) }
        for (device, scope) in devices {
            guard let device else { continue }
            for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
                for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1, 2] {
                    listen(device, AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element))
                }
            }
        }
    }

    private func listen(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress, rebinds: Bool = false) {
        var property = property
        guard AudioObjectHasProperty(device, &property) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let changed = self.changed else { return }
                if rebinds { self.bind() }
                changed()
            }
        }
        if AudioObjectAddPropertyListenerBlock(device, &property, .main, block) == noErr {
            listeners.append((device, property, block))
        }
    }

    private func removeAll() {
        Self.remove(listeners)
        listeners.removeAll()
    }

    private nonisolated static func remove(_ listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]) {
        for (device, property, block) in listeners {
            var property = property
            AudioObjectRemovePropertyListenerBlock(device, &property, .main, block)
        }
    }

    deinit { Self.remove(listeners) }
}
