import AOMCore
import AppKit
import Combine
import CoreAudio
import AudioToolbox
import Foundation

/// The default output's or input's volume and mute, told as they change: Core
/// Audio's own listeners, nothing polled. A monitor's own volume and AOM's
/// software volume are no Core Audio property: AudioOutputService says when it
/// set one.
@MainActor
final class AudioLevelListener {
    enum Side { case output, input }
    private let side: Side
    private static weak var output: Source?
    private static weak var input: Source?
    private var source: Source?
    private var subscription: AnyCancellable?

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
        guard subscription == nil else { return }
        let live = (side == .output ? Self.output : Self.input) ?? Source(side)
        if side == .output { Self.output = live } else { Self.input = live }
        source = live
        subscription = live.changed.sink { changed() }
    }

    func stop() {
        subscription = nil
        source = nil
    }

    /// Include the very same virtual master scalar used for output readback.
    /// Devices need not expose a writable per-channel scalar.
    static func levelProperties(_ side: Side) -> [AudioObjectPropertyAddress] {
        let scope = side == .output ? kAudioDevicePropertyScopeOutput : kAudioDevicePropertyScopeInput
        var properties = [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar].flatMap { selector in
            [kAudioObjectPropertyElementMain, 1, 2].map { element in
                AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
            }
        }
        if side == .output {
            properties.append(AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                         mScope: scope, mElement: kAudioObjectPropertyElementMain))
        }
        return properties
    }

    /// One set of HAL listeners per side, owned only by active readers. Rebind
    /// before notifying them so a wake or a route change cannot leave a reader
    /// attached to the previous device. AOMPropertyListener removes on deinit.
    @MainActor
    private final class Source {
        let changed = PassthroughSubject<Void, Never>()
        private let side: Side
        private var listeners: [AOMPropertyListener] = []
        private var observations: Set<AnyCancellable> = []

        init(_ side: Side) {
            self.side = side
            bind()
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
                .merge(with: NotificationCenter.default.publisher(for: AudioServiceRestart.didRestart))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refreshRoute() }.store(in: &observations)
            if side == .output {
                NotificationCenter.default.publisher(for: AudioOutputService.didSetQuietLevel)
                    .merge(with: NotificationCenter.default.publisher(for: DisplayMediaKeys.controlsDiscovered))
                    .sink { [weak self] _ in AOMMain.now { self?.changed.send() } }.store(in: &observations)
            }
        }

        private func refreshRoute() {
            AudioOutputService.invalidateDeviceCache()
            bind()
            changed.send()
        }

        private func bind() {
            listeners.removeAll()
            let system = AudioObjectID(kAudioObjectSystemObject)
            listen(system, AudioOutputService.address(kAudioHardwarePropertyServiceRestarted), rebinds: true)
            listen(system, AudioOutputService.address(kAudioHardwarePropertyDevices), rebinds: true)
            listen(system, AudioOutputService.address(side == .output ? kAudioHardwarePropertyDefaultOutputDevice
                                                                      : kAudioHardwarePropertyDefaultInputDevice), rebinds: true)
            guard let device = side == .output ? AudioOutputService.currentDeviceID() : AudioOutputService.defaultInputDeviceID() else { return }
            for property in AudioLevelListener.levelProperties(side) { listen(device, property) }
        }

        private func listen(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress, rebinds: Bool = false) {
            var property = property
            guard AudioObjectHasProperty(device, &property) else { return }
            let listener = AOMPropertyListener(device, property) { [weak self] in
                MainActor.assumeIsolated {
                    if rebinds { self?.refreshRoute() } else { self?.changed.send() }
                }
            }
            if let listener { listeners.append(listener) }
        }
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
    private var viewCycle = 0

    /// One more view shows the level.
    func follow() {
        viewers += 1
        guard viewers == 1 else { return }
        viewCycle += 1
        read()
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        listener.start { [weak self] in self?.readSoon() }
    }

    /// The last view to go ends the listeners.
    func leave() {
        viewers = max(0, viewers - 1)
        if viewers == 0 {
            viewCycle += 1
            readsSoon = false
            listener.stop()
        }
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
        guard viewers > 0, !readsSoon else { return }
        readsSoon = true
        let cycle = viewCycle
        AOMMain.async { [weak self] in
            guard let self, self.viewCycle == cycle, self.viewers > 0 else { return }
            self.readsSoon = false
            self.read()
        }
    }
}
