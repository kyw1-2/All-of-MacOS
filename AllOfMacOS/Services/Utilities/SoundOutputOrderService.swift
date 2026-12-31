import AOMCore
import AppKit
import CoreAudio

/// 9.4: "Sound output order". Core Audio says when a device comes or goes and
/// when the sound moves; a second later AOM puts it where the order says.
/// Nothing is asked in between.
@MainActor
final class SoundOutputOrderService: ObservableObject {
    static let shared = SoundOutputOrderService()
    private static let listKey = "AOMSoundOutputOrderList"

    struct Row: Codable, Identifiable, Equatable {
        let uid: String
        var name: String
        /// `SoundOutputOrder.Kind`, for its symbol while it isn't connected.
        var kind: Int
        /// Sound goes there only by hand.
        var isNever = false
        var id: String { uid }
        var symbol: String {
            switch SoundOutputOrder.Kind(rawValue: kind) ?? .other {
            case .worn: "headphones"
            case .plugged: "hifispeaker"
            case .builtIn: "laptopcomputer"
            case .other: "speaker.wave.2"
            case .screen: "display"
            }
        }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var connected: Set<String> = []
    @Published private(set) var current: String?

    private var order: SoundOutputOrder?
    private var listeners: [AOMPropertyListener] = []
    private var followsAudioService = false
    private var epoch = 0
    private var decision: DispatchWorkItem?
    private var throttle = MicrophonePinThrottle()
    /// AOM asked for this one: the sound arriving there is no one's pick.
    private var asked: String?

    // MARK: On and off

    func apply() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        guard EverydaySettings.soundOrder else { stop(); return }
        guard listeners.isEmpty else { return }
        if !followsAudioService {
            followsAudioService = true
            AudioServiceRestart.onRestart { [weak self] in
                guard let self, self.order != nil else { return }
                self.stop()
                AudioOutputService.invalidateDeviceCache()
                self.apply()
            }
        }
        guard let saved = Self.load(UserDefaults.standard.object(forKey: Self.listKey)) else {
            GestureLog.shared.logFromAnyThread("Unreadable sound output order; automatic switching paused", level: .error)
            return
        }
        rows = saved
        let outputs = Self.outputs()
        learn(outputs)
        current = AudioOutputService.currentDevice()?.uid
        connected = Set(outputs.map(\.device.uid))
        order = SoundOutputOrder(outputs: outputs.map(\.plan), current: current)
        listeners = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].compactMap { selector in
            AOMPropertyListener(AudioObjectID(kAudioObjectSystemObject), AOMCoreAudio.address(selector)) {
                MainActor.assumeIsolated { SoundOutputOrderService.shared.heard() }
            }
        }
    }

    func stop() {
        epoch &+= 1
        asked = nil
        listeners.forEach { $0.remove() }
        listeners = []
        decision?.cancel()
        decision = nil
        order = nil
    }

    // MARK: News

    private func heard() {
        guard order != nil else { return }
        AudioOutputService.invalidateDeviceCache()
        let outputs = Self.outputs()
        learn(outputs)
        let here = Set(outputs.map(\.device.uid))
        if connected != here { connected = here }
        // Don't route over the mixer or across a gap in the default. Keep
        // the last complete plan until HAL can tell us both sides again.
        guard let now = AudioOutputService.currentDevice()?.uid, here.contains(now) else {
            current = nil
            asked = nil
            decision?.cancel(); decision = nil
            return
        }
        if current != now { current = now }
        let service = AudioOutputService.shared
        order?.changed(outputs: outputs.map(\.plan), current: now, order: rows.map(\.uid), byAOM: asked == now,
                       inAOM: service.isSelectingOutput || (service.selectedOutputUID == now && asked != now),
                       at: ProcessInfo.processInfo.systemUptime)
        if asked == now { asked = nil }
        decide(after: SoundOutputOrder.patience)
    }

    private func decide(after delay: TimeInterval) {
        decision?.cancel()
        guard wanted != nil else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.move() } }
        decision = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var wanted: String? {
        order?.wanted(order: rows.map(\.uid), never: Set(rows.filter(\.isNever).map(\.uid)))
    }

    private func move() {
        guard let uid = wanted, let row = rows.first(where: { $0.uid == uid }) else { return }
        guard let current, !AudioOutputService.shared.isSelectingOutput else { return }
        AudioOutputService.invalidateDeviceCache()
        guard connected == Set(AudioOutputService.devices().map(\.uid)),
              AudioOutputService.currentDevice()?.uid == current else { heard(); return }
        let now = ProcessInfo.processInfo.systemUptime
        guard throttle.allows(now: now) else {
            decide(after: throttle.restingUntil - now + 1)
            return
        }
        let from = rows.first { $0.uid == current }?.name
        asked = uid
        let epoch = epoch
        AudioOutputService.shared.select(name: row.name, uid: uid) { [weak self] moved in
            MainActor.assumeIsolated {
                guard let self, self.epoch == epoch else { return }
                guard moved else { self.asked = nil; return }
                // Something else keeps taking the sound: AOM lets it, for a minute.
                if self.throttle.record(now: now) {
                    GestureHUD.shared.show(title: "Sound order paused", detail: "Something keeps moving the sound; trying again in a minute",
                                           icon: "speaker.slash")
                } else {
                    GestureHUD.shared.show(title: row.name, detail: from.map { "Sound moved from \($0)" }, icon: row.symbol)
                }
            }
        }
    }

    // MARK: The list

    func move(from: Int, to: Int) {
        guard rows.indices.contains(from), rows.indices.contains(to) else { return }
        rows.insert(rows.remove(at: from), at: to)
        save()
    }

    func setNever(_ uid: String, _ never: Bool) {
        guard let index = rows.firstIndex(where: { $0.uid == uid }) else { return }
        rows[index].isNever = never
        save()
    }

    /// One that is not there: it comes back at the end when it connects again.
    func forget(_ uid: String) {
        guard !connected.contains(uid) else { return }
        rows.removeAll { $0.uid == uid }
        save()
    }

    func play(on row: Row) { AudioOutputService.shared.select(name: row.name, uid: row.uid) { _ in } }

    private func save() {
        guard Self.load(UserDefaults.standard.object(forKey: Self.listKey)) != nil,
              let data = try? JSONEncoder().encode(rows) else { return }
        UserDefaults.standard.set(data, forKey: Self.listKey)
    }

    // Only a missing setting may be seeded from the current devices.
    nonisolated static func load(_ stored: Any?) -> [Row]? {
        guard let stored else { return [] }
        guard let data = stored as? Data, let rows = try? JSONDecoder().decode([Row].self, from: data),
              !rows.contains(where: { $0.uid.isEmpty }), Set(rows.map(\.uid)).count == rows.count else { return nil }
        return rows
    }

    private func learn(_ outputs: [Found]) {
        // A room or a HomePod is there while it plays, under one name for all of them.
        let real = outputs.filter { !$0.plan.isAirPlay }
        var next = rows
        for index in next.indices {
            if let name = real.first(where: { $0.device.uid == next[index].uid })?.device.name, !name.isEmpty { next[index].name = name }
        }
        var known = Set(next.map(\.uid))
        let new = real.filter { !$0.device.uid.isEmpty && known.insert($0.device.uid).inserted }
        let uids = next.isEmpty ? SoundOutputOrder.firstOrder(new.map { ($0.device.uid, $0.kind) }) : new.map(\.device.uid)
        next += uids.compactMap { uid in
            new.first { $0.device.uid == uid }.map { Row(uid: uid, name: $0.device.name, kind: $0.kind.rawValue) }
        }
        guard next != rows else { return }
        rows = next
        save()
    }

    struct Found {
        let device: AudioOutputDevice
        let kind: SoundOutputOrder.Kind
        let plan: SoundOutputOrder.Output
    }

    private static func outputs() -> [Found] {
        AudioOutputService.devices().map { device in
            let transport = AudioOutputRestore.transportType(of: device.id)
            return Found(device: device, kind: kind(transport),
                         plan: .init(uid: device.uid, isAirPlay: transport == kAudioDeviceTransportTypeAirPlay))
        }
    }

    nonisolated static func kind(_ transport: UInt32) -> SoundOutputOrder.Kind {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .worn
        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeFireWire,
             kAudioDeviceTransportTypePCI: .plugged
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: .screen
        default: .other
        }
    }

    // MARK: Preview

    /// Isolated screenshots: made-up devices.
    func showPreviewSample() {
        guard PresetManager.isUIPreview, rows.isEmpty else { return }
        rows = [Row(uid: "a", name: "AirPods Pro", kind: 0), Row(uid: "b", name: "Desk Speakers", kind: 1),
                Row(uid: "c", name: "MacBook Air Speakers", kind: 2), Row(uid: "d", name: "TV", kind: 4, isNever: true)]
        connected = ["a", "c", "d"]
        current = "a"
    }
}
