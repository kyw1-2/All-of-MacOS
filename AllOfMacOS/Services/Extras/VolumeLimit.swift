import AOMCore
import AppKit
import CoreAudio

/// 9.4 (C4): after a wake, or when headphones go away and the sound comes out
/// of a speaker, a volume above the limit comes down to it. It never makes
/// anything louder and never lifts a mute.
@MainActor
final class VolumeLimit: AOMExtraService {
    static let wakeKey = "AOMVolumeLimit.wakes"
    static let wakePercentKey = "AOMVolumeLimit.wakePercent"
    static let unplugKey = "AOMVolumeLimit.unplugs"
    static let unplugPercentKey = "AOMVolumeLimit.unplugPercent"
    static let everyOutputKey = "AOMVolumeLimit.everyOutput"
    static let usualWakePercent = 40.0
    static let usualUnplugPercent = 30.0

    struct Reading: Equatable {
        var level: Float?
        var isMuted: Bool?
        var isWritable = true
    }

    /// The level to set, in percent, or nil to leave it. `before`: the level as
    /// the output changed; another one now was chosen by the person.
    nonisolated static func lowered(_ now: Reading, before: Reading? = nil, limit: Double) -> Double? {
        guard now.isWritable, now.isMuted != true, let level = now.level, level.isFinite else { return nil }
        if let earlier = before?.level, abs(earlier - level) > 0.01 { return nil }
        return Double(level) * 100 > limit + 0.5 ? limit : nil
    }

    private var output: AudioDeviceID?
    private var watch: AOMAudioWatch?
    private var wakes: NSObjectProtocol?
    private var restart: NSObjectProtocol?
    private var pending: DispatchWorkItem?

    private static func percent(_ key: String, _ usual: Double) -> Double {
        min(100, max(0, UserDefaults.standard.object(forKey: key) as? Double ?? usual))
    }
    private static func isOn(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    func start() {
        listen()
        AudioServiceRestart.watch()
        restart = NotificationCenter.default.addObserver(forName: AudioServiceRestart.didRestart, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.listen() }
        }
        wakes = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.woke() }
        }
    }

    private func listen() {
        pending?.cancel()
        output = AudioOutputService.rawDefaultOutputID()
        watch = AOMAudioWatch(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.outputChanged() }
    }

    func stop() {
        pending?.cancel()
        watch = nil
        if let restart { NotificationCenter.default.removeObserver(restart) }
        restart = nil
        if let wakes { NSWorkspace.shared.notificationCenter.removeObserver(wakes) }
        wakes = nil
    }

    private func woke() {
        guard Self.isOn(Self.wakeKey) else { return }
        look(after: 1, limit: Self.percent(Self.wakePercentKey, Self.usualWakePercent), before: nil) { true }
    }

    private func outputChanged() {
        let last = output
        output = AudioOutputService.rawDefaultOutputID()
        guard Self.isOn(Self.unplugKey), let last, last != output, let device = AudioOutputService.currentDevice() else { return }
        let before = Self.read(device)
        // Chosen by hand, the old output is still there. One that was pulled out
        // or let go is gone from the list a moment later.
        look(after: 1, limit: Self.percent(Self.unplugPercentKey, Self.usualUnplugPercent), before: before, device: device) {
            !AOMOutputKind.deviceIDs().contains(last)
        }
    }

    private static func read(_ device: AudioOutputDevice) -> Reading? {
        AudioOutputService.readback(for: device).map { Reading(level: $0.level, isMuted: $0.mute, isWritable: $0.writable) }
    }

    private func look(after delay: TimeInterval, limit: Double, before: Reading?, device expected: AudioOutputDevice? = nil,
                      isMeant: @escaping () -> Bool) {
        pending?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard let device = AudioOutputService.currentDevice(), expected == nil || expected == device, isMeant(),
                      UserDefaults.standard.bool(forKey: Self.everyOutputKey) || AOMOutputKind.isBuiltInSpeaker(device.id),
                      let now = Self.read(device), let percent = Self.lowered(now, before: before, limit: limit) else { return }
                AudioOutputService.shared.limitVolume(percent: percent, expected: device) { done in
                    guard done else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            AOMExtraNotice.say("Volume lowered", "\(Int(percent.rounded()))%", symbol: "speaker.wave.1", key: "volumeLimit")
                        }
                    }
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
