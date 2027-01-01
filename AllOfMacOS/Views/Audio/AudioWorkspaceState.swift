import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

/// A route is a preference, not evidence that an app has an active tap or
/// that its sound reached a device. Never fall back to a same-name device.
struct AudioWorkspaceDirectory: Equatable {
    let devices: [AudioOutputDevice]
    let current: AudioOutputDevice?
    let airPlay: Set<String>
    let transports: [String: UInt32]

    init(devices: [AudioOutputDevice] = [], currentID: AudioDeviceID? = nil,
         airPlay: Set<String> = [], transports: [String: UInt32] = [:]) {
        self.devices = devices
        self.current = devices.first { $0.id == currentID && !$0.uid.isEmpty }
        self.airPlay = airPlay
        self.transports = transports
    }

    /// Whether an app's sound can go there now: the menu, a line's end and the
    /// keys ask the same (9.5.9). AirPlay needs AOM's HomePod effects.
    func canTake(_ device: AudioOutputDevice, airPlayEffects: Bool) -> Bool { airPlayEffects || !airPlay.contains(device.uid) }

    var currentIsAirPlay: Bool { current.map { airPlay.contains($0.uid) } ?? false }

    func name(_ device: AudioOutputDevice) -> String {
        let title = device.name.isEmpty ? "Output device" : device.name
        // Use the known connection first; stable ordinals are only for
        // otherwise indistinguishable peers. A label never identifies a route.
        let kind = Self.connection(transports[device.uid])
        var peers = 0, similar = 0, ordinal = 1, present = false
        for peer in devices where peer.name == device.name {
            peers += 1
            guard Self.connection(transports[peer.uid]) == kind else { continue }
            similar += 1
            if peer.uid == device.uid { present = true }
            else if peer.uid < device.uid { ordinal += 1 }
        }
        guard peers > 1, present else { return title }
        let label = kind.map { "\(title) (\($0))" } ?? title
        return similar > 1 ? "\(ordinal). \(label)" : label
    }

    private static func connection(_ kind: UInt32?) -> String? {
        switch kind ?? 0 {
        case kAudioDeviceTransportTypeBuiltIn: "Built-in"
        case kAudioDeviceTransportTypeHDMI: "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: "DisplayPort"
        case kAudioDeviceTransportTypeUSB: "USB"
        case kAudioDeviceTransportTypeThunderbolt: "Thunderbolt"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "Bluetooth"
        case kAudioDeviceTransportTypeAirPlay: "AirPlay"
        case kAudioDeviceTransportTypeVirtual: "Virtual"
        default: nil
        }
    }

    enum Choice: Equatable { case available, disconnected, needsEffects, unknownTransport }

    func choice(for device: AudioOutputDevice, observedUID: String,
                transport: UInt32, effectsEnabled: Bool) -> Choice {
        guard !device.uid.isEmpty, devices.contains(device), observedUID == device.uid else { return .disconnected }
        if !effectsEnabled {
            if transport == 0 { return .unknownTransport }
            if transport == kAudioDeviceTransportTypeAirPlay { return .needsEffects }
        }
        return .available
    }

    struct Route: Equatable {
        let uid: String?
        let label: String
        let detail: String
        let missing: Bool
        var hasDeviceName = true
        var displayName: String { hasDeviceName ? label : "Saved Output" }
    }

    func route(for uid: String?) -> Route {
        guard let uid, !uid.isEmpty else {
            return Route(uid: nil, label: "System", detail: "System Default", missing: false)
        }
        guard !devices.isEmpty else {
            return Route(uid: uid, label: "Unknown", detail: "Saved output unavailable", missing: true, hasDeviceName: false)
        }
        guard let saved = devices.first(where: { $0.uid == uid }) else {
            let fallback = current == nil ? "No default detected" : "System Default available, playback unconfirmed"
            return Route(uid: uid, label: "Missing", detail: "Saved output disconnected. \(fallback).", missing: true, hasDeviceName: false)
        }
        let title = name(saved)
        return Route(uid: uid, label: title, detail: "Saved: \(title)", missing: false)
    }
}

/// 7.69: one status in the same place on every app row and channel. A
/// fallback can render audio, but that does not apply a disconnected route.
enum AudioRouteState: String {
    case error = "Error", reconnecting = "Reconnecting", overloaded = "Overloaded"
    case applied = "Applied", connecting = "Connecting", off = "Off"
    case idle = "Idle", native = "Native"

    static func application(_ app: AppAudioState, enabled: Bool,
                            route: AudioWorkspaceDirectory.Route, currentUID: String?) -> Self {
        guard enabled, app.processing != .off else { return .off }
        if app.error != nil || app.processing == .error { return .error }
        guard !route.missing, let target = route.uid ?? currentUID, !target.isEmpty else { return .reconnecting }
        switch app.processing {
        case .reconnecting(let uid): return uid == target ? .reconnecting : .connecting
        case .overloaded(let uid): return uid == target ? .overloaded : .connecting
        case .applied(let uid): return uid == target ? .applied : .connecting
        case .connecting: return .connecting
        case .idle: return .idle
        case .native: return .native
        case .off: return .off
        case .error: return .error
        }
    }

    /// The system device is still active with mixing off. Only a recovery
    /// or load warning for that exact output belongs on its master line.
    static func system(uid: String?, issue: Bool, switching: Bool, apps: [AppAudioState]) -> Self {
        if issue { return .error }
        guard let uid, !uid.isEmpty else { return .reconnecting }
        if apps.contains(where: { $0.processing == .reconnecting(uid) }) { return .reconnecting }
        if apps.contains(where: { $0.processing == .overloaded(uid) }) { return .overloaded }
        if switching { return .connecting }
        // A macOS default device remains useful with no processor attached.
        // A saved destination or another output's fallback is not an application.
        return apps.contains {
            $0.error == nil && $0.processing == .applied(uid) &&
                ($0.outputDeviceUID == nil || $0.outputDeviceUID == "" || $0.outputDeviceUID == uid)
        } ? .applied : .native
    }

    func systemLabel(airPlay: Bool, muted: Bool) -> String {
        let route: String = switch self {
        case .native: airPlay ? "AirPlay by macOS" : "System Output"
        case .applied: "System Output · Mixing"
        // 9.16: what it means for who listens, with the reason right under it.
        case .overloaded: "System Output · May Crackle"
        default: "System Output · \(rawValue)"
        }
        return muted ? "\(route) · Muted" : route
    }

    var color: Color {
        switch self {
        case .error: return AOMColor.dangerText
        case .reconnecting, .overloaded: return AOMColor.warningText
        default: return AOMColor.textGuide
        }
    }
}

/// One decision for table rows, strip faders and the floating mixer. In
/// particular an old tap or the process playing natively cannot light a meter.
struct AudioMixPresentation: Equatable {
    enum EffectMode: String { case saved = "Saved", bypassed = "Bypassed", applied = "Applied" }
    let status: AudioRouteState
    let effectMode: EffectMode
    let canInspect: Bool
    let canEdit: Bool
    let showsMeter: Bool
    let showsPlayback: Bool

    init(app: AppAudioState, enabled: Bool, route: AudioWorkspaceDirectory.Route,
         currentUID: String?, simulatedSignal: Bool = false, airPlayBypass: Bool = false) {
        status = AudioRouteState.application(app, enabled: enabled, route: route, currentUID: currentUID)
        effectMode = status == .applied ? .applied : status == .native && airPlayBypass ? .bypassed : .saved
        canInspect = Self.hasPreferences(app)
        canEdit = Self.editable(app, enabled: enabled)
        showsPlayback = status == .applied && app.isPlaying && !app.muted
        showsMeter = showsPlayback && (app.tapped || simulatedSignal)
    }

    private static func hasPreferences(_ app: AppAudioState) -> Bool {
        !app.bundleID.isEmpty && !app.bundleID.hasPrefix("pid-")
    }

    static func editable(_ app: AppAudioState, enabled: Bool) -> Bool {
        enabled && app.processing != .off && hasPreferences(app)
    }

    /// A menu may outlive a disable/re-enable, a route change or a reused PID.
    /// Never reinterpret the earlier selection against the new source.
    static func canRoute(_ source: AppAudioState, live: AppAudioState, enabled: Bool) -> Bool {
        source.id == live.id && source.bundleID == live.bundleID &&
            source.outputDeviceUID == live.outputDeviceUID &&
            editable(source, enabled: enabled) && editable(live, enabled: enabled)
    }

    func volumeValue(_ percent: String) -> String {
        if effectMode == .bypassed { return "HomePod effects bypassed, saved value \(percent)" }
        switch status {
        case .off: return "Mixing off, saved value \(percent)"
        case .applied: return percent
        default: return "\(status.rawValue), saved value \(percent)"
        }
    }

    /// The timer entry survives while the audio engine changes routes.
    /// A time in the table or inspector is a claim about the live app, not
    /// evidence that a preference or a pending operation exists.
    func activeMuteEnd(muted: Bool, deadline: Date?, now: Date? = nil) -> Date? {
        guard effectMode == .applied, muted, let deadline, deadline > (now ?? .now) else { return nil }
        return deadline
    }

    func showsBoost(_ volume: Double) -> Bool {
        effectMode == .applied && volume > 1.0001
    }

    func rowSymbol(muted: Bool, timed: Bool = false) -> String {
        if effectMode == .bypassed { return "pause.circle" }
        switch status {
        case .error, .overloaded: return "exclamationmark.triangle"
        case .connecting, .reconnecting: return "arrow.triangle.2.circlepath"
        case .applied where muted: return timed ? "clock" : "speaker.slash"
        case .applied: return showsPlayback ? "waveform" : "checkmark.circle"
        case .native: return "speaker.wave.2"
        case .off, .idle: return "circle"
        }
    }

    func rowStatus(muted: Bool, timed: Bool = false) -> String {
        if status == .off { return "Saved" }
        if effectMode == .bypassed { return "Bypassed" }
        if status == .applied && muted { return timed ? "Timed Mute" : "Muted" }
        return status.rawValue
    }
}

struct AudioAppStatusLabel: View {
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    let app: AppAudioState
    let mix: AudioMixPresentation
    var timedMute = false

    var body: some View {
        let state = mix.status
        let detail: String = switch state {
        case .off: outputs.directory.currentIsAirPlay ? "AirPlay by macOS. Mix saved." : "System output. Mix saved."
        case .error: app.error ?? app.processingStatus
        case .reconnecting: reconnectDetail
        case .connecting where app.processing != .connecting: "Waiting for the selected output."
        default: app.processingStatus
        }
        let title = mix.rowStatus(muted: app.muted, timed: timedMute)
        HStack(spacing: AOMSpace.x1) {
            Image(systemName: mix.rowSymbol(muted: app.muted, timed: timedMute))
                .accessibilityHidden(true)
            Text(title).lineLimit(1)
        }
        .aomText(AOMFont.caption, state.color)
        .help(detail)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(detail))
    }

    private var reconnectDetail: String {
        let route = outputs.route(for: app)
        if route.missing { return route.detail }
        if route.uid == nil && outputs.directory.current == nil { return "Waiting for a system output." }
        return app.processingStatus
    }
}

/// One directory per Audio page, published only when the master line’s
/// existing refresh sees a change. Never poll a device from each app strip.
@MainActor
final class AudioWorkspaceOutputs: ObservableObject {
    @Published private(set) var directory = AudioWorkspaceDirectory()

    private var lastNames: [String: String] = [:]

    func update(_ next: AudioWorkspaceDirectory) {
        if next != directory {
            for device in next.devices where !device.uid.isEmpty { lastNames[device.uid] = next.name(device) }
            directory = next
        }
    }

    func status(for app: AppAudioState, enabled: Bool) -> AudioRouteState {
        AudioRouteState.application(app, enabled: enabled, route: route(for: app), currentUID: directory.current?.uid)
    }

    func presentation(for app: AppAudioState, enabled: Bool, airPlayEffects: Bool = true) -> AudioMixPresentation {
        AudioMixPresentation(app: app, enabled: enabled, route: route(for: app),
                             currentUID: directory.current?.uid,
                             simulatedSignal: app.pid == 0 && PresetManager.isUIPreview,
                             airPlayBypass: !airPlayEffects && playsToAirPlay(app))
    }

    /// Whether the app's output, its own or the system's, is an AirPlay receiver.
    func playsToAirPlay(_ app: AppAudioState) -> Bool {
        let route = route(for: app)
        return !route.missing && (route.uid ?? directory.current?.uid).map(directory.airPlay.contains) == true
    }

    func route(for app: AppAudioState) -> AudioWorkspaceDirectory.Route {
        let result = directory.route(for: app.outputDeviceUID)
        guard result.missing, let uid = result.uid, let last = lastNames[uid] else { return result }
        return .init(uid: uid, label: last, detail: "Saved output unavailable: " + last + ". Playback route unconfirmed.", missing: true)
    }
}

/// A nil read cannot become 0%, a mute indicator or a writable slider.
struct AudioOutputReadback: Equatable {
    let percent: Double?
    let muted: Bool?
    let writable: Bool

    init(level: Float? = nil, mute: Bool? = nil, writable: Bool = false) {
        let resolved = level.flatMap { $0.isFinite ? Double(min(1, max(0, $0))) * 100 : nil }
        percent = resolved
        muted = mute ?? resolved.map { $0 == 0 }
        self.writable = writable
    }

    static func measured(_ device: AudioOutputDevice) -> Self? {
        guard let value = AudioOutputService.readback(for: device) else { return nil }
        return Self(level: value.level, mute: value.mute, writable: value.writable)
    }

    var adjustable: Bool { writable && percent != nil }
    var label: String {
        if muted == true { return "Muted" }
        if let percent { return "\(Int(percent.rounded()))%" }
        return writable ? "Level unavailable" : "Device volume"
    }
}

/// A toggle is an instruction to do the action that was shown, not to
/// silently reverse a change made by a key or another app. Admit a click
/// only after one live read; a stale menu does not start polling the device.
struct AudioMuteIntent {
    let device: AudioOutputDevice
    let muted: Bool

    init?(_ device: AudioOutputDevice?, reading: AudioOutputReadback) {
        guard let device, !device.uid.isEmpty, let muted = reading.muted else { return nil }
        self.device = device
        self.muted = muted
    }

    func accepts(_ current: AudioOutputDevice?, reading: AudioOutputReadback,
                 read: (AudioOutputDevice) -> AudioOutputReadback?) -> Bool {
        device == current && muted == reading.muted && read(device)?.muted == muted
    }
}

/// Sliders cannot follow a change of hardware mid-drag, even when the
/// previous device comes back before mouse-up. A keyboard step has no origin.
struct AudioDeviceGesture {
    private var origin: AudioOutputDevice?
    private var interrupted = false
    var active: Bool { origin != nil }

    mutating func begin(_ device: AudioOutputDevice) {
        if origin == nil { origin = device }
    }

    func allows(_ device: AudioOutputDevice) -> Bool {
        !interrupted && !device.uid.isEmpty && (origin == nil || origin == device)
    }

    mutating func deviceChanged() {
        interrupted = active
    }

    mutating func end() {
        origin = nil
        interrupted = false
    }
}

/// Keep the latest master volume draft until the write settles and discard
/// callbacks from a previous device or an earlier point in the same gesture.
struct AudioVolumeInteraction {
    private var gesture = AudioDeviceGesture()
    private var latest: UUID?
    private(set) var draft: Double?
    var busy: Bool { latest != nil || gesture.active }

    mutating func beginDrag(_ device: AudioOutputDevice) { gesture.begin(device) }

    mutating func request(_ value: Double, on device: AudioOutputDevice) -> UUID? {
        guard gesture.allows(device), value.isFinite, (0...100).contains(value) else { return nil }
        let token = UUID()
        draft = value
        latest = token
        return token
    }

    mutating func endDrag() {
        gesture.end()
        if latest == nil { draft = nil }
    }

    mutating func deviceChanged() {
        gesture.deviceChanged()
        latest = nil
        draft = nil
    }

    mutating func finish(_ token: UUID) -> Bool {
        guard latest == token else { return false }
        latest = nil
        if !gesture.active { draft = nil }
        return true
    }
}
