import AOMCore
import AppKit
import CoreAudio

/// 9.4 (C3): the Play key with nothing to play, or earphones that connect,
/// make macOS open Music. It is ended before it shows. Opened by hand it opens.
/// (noTunes ends it at the same notice; MIT.)
@MainActor
final class MusicGuard: AOMExtraService {
    static let alwaysKey = "AOMMusicGuard.always"
    static let insteadKey = "AOMMusicGuard.instead"
    static let music = "com.apple.Music"

    /// What just happened, that would make macOS open Music by itself.
    struct Signs: Equatable {
        static let keyTime: TimeInterval = 3
        static let headphoneTime: TimeInterval = 5
        var playKey: TimeInterval?
        var headphones: TimeInterval?

        func openedByItself(at now: TimeInterval) -> Bool {
            if let playKey, now - playKey <= Self.keyTime { return true }
            if let headphones, now - headphones <= Self.headphoneTime { return true }
            return false
        }
    }

    /// Pure: whether Music, about to open, is ended. ⇧ lets it through where it
    /// is always kept closed.
    nonisolated static func ends(always: Bool, shift: Bool, signs: Signs, at now: TimeInterval) -> Bool {
        always ? !shift : signs.openedByItself(at: now)
    }

    /// Pure: the Play, Next, Previous or rewind key of a system event ("data1").
    nonisolated static func isPlayKey(_ data1: Int) -> Bool {
        [16, 17, 18, 19, 20].contains((data1 >> 16) & 0xffff) && (data1 >> 8) & 0xff == 0x0a
    }

    private var signs = Signs()
    private var observers: [NSObjectProtocol] = []
    private var keys: ManagedEventTap?
    private var devices: AOMAudioWatch?
    private var known = Set<AudioDeviceID>()
    private var endedAt: TimeInterval?

    private static weak var active: MusicGuard?

    func start() {
        Self.active = self
        let center = NSWorkspace.shared.notificationCenter
        // The second notice is for a macOS that doesn't tell beforehand.
        for name in [NSWorkspace.willLaunchApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.launching(app) }
            })
        }
        settingsChanged()
    }

    func settingsChanged() {
        // Kept closed always, it needs no reason.
        guard !UserDefaults.standard.bool(forKey: Self.alwaysKey) else {
            keys?.invalidate()
            keys = nil
            devices = nil
            return
        }
        guard keys == nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        known = AOMOutputKind.deviceIDs()
        devices = AOMAudioWatch(kAudioHardwarePropertyDevices) { [weak self] in self?.devicesChanged() }
        // Only heard: the key goes on to whatever plays.
        keys = ManagedEventTap(location: .cghidEventTap, options: .listenOnly,
                               mask: CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue, callback: { _, type, event, _ in
            MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let port = MusicGuard.active?.keys?.port { CGEvent.tapEnable(tap: port, enable: true) }
                } else if let key = NSEvent(cgEvent: event), key.type == .systemDefined, key.subtype.rawValue == 8,
                          MusicGuard.isPlayKey(key.data1) {
                    MusicGuard.active?.signs.playKey = ProcessInfo.processInfo.systemUptime
                }
            }
            return Unmanaged.passUnretained(event)
        })
    }

    func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
        keys?.invalidate()
        keys = nil
        devices = nil
        signs = Signs()
        endedAt = nil
    }

    private func devicesChanged() {
        let now = AOMOutputKind.deviceIDs()
        if now.subtracting(known).contains(where: AOMOutputKind.isBluetooth) { signs.headphones = ProcessInfo.processInfo.systemUptime }
        known = now
    }

    private func launching(_ app: NSRunningApplication?) {
        guard let app, app.bundleIdentifier == Self.music else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // The same start, told a second time.
        if let endedAt, now - endedAt < 3 { app.forceTerminate(); return }
        guard Self.ends(always: UserDefaults.standard.bool(forKey: Self.alwaysKey), shift: NSEvent.modifierFlags.contains(.shift),
                        signs: signs, at: now) else { return }
        endedAt = now
        signs = Signs()
        app.forceTerminate()
        AOMExtraNotice.say("Music kept closed", symbol: "music.note", key: "musicGuard")
        let instead = UserDefaults.standard.string(forKey: Self.insteadKey) ?? ""
        guard !instead.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: instead) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
