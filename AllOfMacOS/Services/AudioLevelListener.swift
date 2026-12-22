import AOMCore
import Combine
import CoreAudio
import Foundation

/// The default devices' volume and mute, told as they change: Core Audio's own
/// listeners, nothing polled. System Tools follows both directions; the volume
/// pinned beside AOM's menu bar icon and the panel's Volume tile only the
/// output. A monitor's own volume and AOM's software volume are no Core Audio
/// property: AudioOutputService says when it set one.
@MainActor
final class AudioLevelListener {
    private let followsInput: Bool
    private var changed: (() -> Void)?
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var quietChanges: NSObjectProtocol?

    init(followsInput: Bool) { self.followsInput = followsInput }

    func start(_ changed: @escaping () -> Void) {
        guard self.changed == nil else { return }
        self.changed = changed
        bind()
        quietChanges = NotificationCenter.default.addObserver(forName: AudioOutputService.didSetQuietLevel, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed?() }
        }
    }

    func stop() {
        changed = nil
        removeAll()
        if let quietChanges { NotificationCenter.default.removeObserver(quietChanges) }
        quietChanges = nil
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

    deinit {
        Self.remove(listeners)
        if let quietChanges { NotificationCenter.default.removeObserver(quietChanges) }
    }
}

/// The output the Mac plays through and its level, for the views that show
/// it: read once when the first of them appears, and again when something
/// changed it. Nothing is read while a view draws.
@MainActor
final class AOMOutputLevel: ObservableObject {
    static let shared = AOMOutputLevel()
    @Published private(set) var device: AudioOutputDevice?
    @Published private(set) var reading = AudioOutputReadback()
    private let listener = AudioLevelListener(followsInput: false)
    private var viewers = 0
    private var readsSoon = false

    /// One more view shows the level.
    func follow() {
        viewers += 1
        guard viewers == 1 else { return }
        read()
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        listener.start { [weak self] in self?.readSoon() }
    }

    /// The last view to go ends the listeners.
    func leave() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { listener.stop() }
    }

    func read() {
        let next: (AudioOutputDevice?, AudioOutputReadback)
        if PresetManager.isUIPreview {
            next = (AudioOutputDevice(id: 0, uid: "preview", name: "MacBook Pro Speakers"), AudioOutputReadback(level: 0.58, mute: false, writable: true))
        } else {
            let device = AudioOutputService.currentDevice()
            next = (device, device.flatMap(AudioOutputReadback.measured) ?? AudioOutputReadback())
        }
        if device != next.0 { device = next.0 }
        if reading != next.1 { reading = next.1 }
    }

    /// One turn of the volume is told by the mute and by each channel.
    private func readSoon() {
        guard !readsSoon else { return }
        readsSoon = true
        AOMMain.async { [weak self] in
            self?.readsSoon = false
            self?.read()
        }
    }
}
