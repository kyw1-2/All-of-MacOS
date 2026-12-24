import AOMCore
import AppKit
import CoreAudio

/// 9.4: "Sound output order". Core Audio says when a device comes or goes and
/// when the sound moves; a second later AOM puts it where the order says.
/// Nothing is asked in between.
@MainActor
final class SoundOutputOrderService: ObservableObject {
    static let shared = SoundOutputOrderService()
    nonisolated static let enabledKey = "AOMSoundOutputOrder"
    private static let listKey = "AOMSoundOutputOrderList"
    @StoredFlag(SoundOutputOrderService.enabledKey) nonisolated static var isOn: Bool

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
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var decision: DispatchWorkItem?
    private var throttle = MicrophonePinThrottle()
    /// AOM asked for this one: the sound arriving there is no one's pick.
    private var asked: String?

    // MARK: On and off

    func apply() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        guard Self.isOn else { stop(); return }
        guard listeners.isEmpty else { return }
        rows = Self.load()
        let outputs = Self.outputs()
        learn(outputs)
        current = AudioOutputService.currentDevice()?.uid
        connected = Set(outputs.map(\.device.uid))
        order = SoundOutputOrder(outputs: outputs.map(\.plan), current: current)
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AOMCoreAudio.address(selector)
            let block: AudioObjectPropertyListenerBlock = { _, _ in
                MainActor.assumeIsolated { SoundOutputOrderService.shared.heard() }
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr {
                listeners.append((address, block))
            }
        }
    }

    func stop() {
        for (address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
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
        // One of AOM's own devices has the sound: the app mixer's business.
        guard let now = AudioOutputService.currentDevice()?.uid else { return }
        learn(outputs)
        let here = Set(outputs.map(\.device.uid))
        if connected != here { connected = here }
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
        let now = ProcessInfo.processInfo.systemUptime
        guard throttle.allows(now: now) else { return }
        let from = rows.first { $0.uid == current }?.name
        asked = uid
        AudioOutputService.shared.select(name: row.name, uid: uid) { [weak self] moved in
            MainActor.assumeIsolated {
                guard let self else { return }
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

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(rows), forKey: Self.listKey) }

    private static func load() -> [Row] {
        guard let data = UserDefaults.standard.data(forKey: listKey) else { return [] }
        return (try? JSONDecoder().decode([Row].self, from: data)) ?? []
    }

    private func learn(_ outputs: [Found]) {
        // A room or a HomePod is there while it plays, under one name for all of them.
        let real = outputs.filter { !$0.plan.isAirPlay }
        var next = rows
        for index in next.indices {
            if let name = real.first(where: { $0.device.uid == next[index].uid })?.device.name, !name.isEmpty { next[index].name = name }
        }
        let known = Set(next.map(\.uid))
        let new = real.filter { !known.contains($0.device.uid) }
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
