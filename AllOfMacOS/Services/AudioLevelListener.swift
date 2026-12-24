import AOMCore
import Combine
import CoreAudio
import Foundation

/// The default output's or input's volume and mute, told as they change: Core
/// Audio's own listeners, nothing polled. A monitor's own volume and AOM's
/// software volume are no Core Audio property: AudioOutputService says when it
/// set one.
@MainActor
final class AudioLevelListener {
    enum Side { case output, input }
    private let side: Side
    private var changed: (() -> Void)?
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var quietChanges: NSObjectProtocol?

    init(_ side: Side) { self.side = side }

    /// A value at once and one after each change, for as long as it is read.
    static func changes(of side: Side) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let listener = AudioLevelListener(side)
            // One turn of the volume is told by the mute and by each channel.
            var isTelling = false
            listener.start {
                guard !isTelling else { return }
                isTelling = true
                AOMMain.async {
                    isTelling = false
                    continuation.yield()
                }
            }
            continuation.yield()
            continuation.onTermination = { _ in Task { @MainActor in listener.stop() } }
        }
    }

    func start(_ changed: @escaping () -> Void) {
        guard self.changed == nil else { return }
        self.changed = changed
        bind()
        guard side == .output else { return }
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
        // 9.3.1: with a restart of macOS's audio service every listener is gone.
        listen(system, AudioOutputService.address(kAudioHardwarePropertyServiceRestarted), rebinds: true)
        listen(system, AudioOutputService.address(kAudioHardwarePropertyDevices), rebinds: true)
        listen(system, AudioOutputService.address(side == .output ? kAudioHardwarePropertyDefaultOutputDevice
                                                                  : kAudioHardwarePropertyDefaultInputDevice), rebinds: true)
        guard let device = side == .output ? AudioOutputService.currentDeviceID() : AudioOutputService.defaultInputDeviceID() else { return }
        for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
            for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1, 2] {
                listen(device, AudioObjectPropertyAddress(mSelector: selector,
                                                          mScope: side == .output ? kAudioDevicePropertyScopeOutput : kAudioDevicePropertyScopeInput,
                                                          mElement: element))
            }
        }
    }

    private func listen(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress, rebinds: Bool = false) {
        var property = property
        guard AudioObjectHasProperty(device, &property) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, let changed = self.changed else { return }
                if rebinds {
                    AudioOutputService.invalidateDeviceCache()
                    self.bind()
                }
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
    private let listener = AudioLevelListener(.output)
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
