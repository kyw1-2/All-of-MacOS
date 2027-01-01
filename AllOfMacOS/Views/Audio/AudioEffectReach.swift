import AOMCore
import SwiftUI

// 9.16 (UI/UX spec 2): "on" beside each output effect, and a HomePod that
// played without it. Each effect now says what becomes of the sound that plays
// now, read from the apps' own route and processing.

enum AudioEffectReach {
    enum Effect: CaseIterable {
        case magicBoost, equalizer, audioUnit

        /// A HomePod's own stream runs an app's chain: the output's equalizer is
        /// in it, the output's boost and Audio Unit are not.
        func reaches(airPlay: Bool, direct: Bool, stable: Bool) -> Bool {
            guard airPlay else { return true }
            switch self {
            case .equalizer: return true
            case .magicBoost: return !direct && !stable
            case .audioUnit: return !direct
            }
        }

        var elsewhere: String {
            switch self {
            case .magicBoost: return "There, turn on Magic Boost for each app."
            case .equalizer: return ""
            case .audioUnit: return "There, each app has its own effects."
            }
        }
    }

    /// What the engine says now.
    struct Sound: Equatable {
        var supported = true
        var mixing = true
        var apps: [AppAudioState] = []
        /// The receivers, and the names of all outputs, by uid.
        var airPlay: Set<String> = []
        var names: [String: String] = [:]
        var current: String?
        var airPlayEffects = true
        var direct = true
        var stable = false

        func name(_ uid: String) -> String { names[uid] ?? "the output" }
    }

    static func state(_ effect: Effect, isOn: Bool, sound: Sound) -> AOMWorkState {
        guard sound.supported else { return .init(.unsupported, "It needs macOS 14.2 or newer.") }
        guard isOn else { return .init(.off) }
        guard sound.mixing else { return .init(.waiting, "Kept. It is heard once app mixing is on.") }
        let heard = sound.apps.filter { $0.isPlaying && !$0.muted }
        guard !heard.isEmpty else { return .init(.waiting, "Nothing is playing. It starts with the next sound.") }
        var reached: [String] = [], missed: [String] = []
        var connecting = false, native = false
        var failure: String?
        for app in heard {
            switch app.processing {
            case .applied(let uid), .overloaded(let uid):
                if effect.reaches(airPlay: sound.airPlay.contains(uid), direct: sound.direct, stable: sound.stable) {
                    if !reached.contains(uid) { reached.append(uid) }
                } else if !missed.contains(uid) { missed.append(uid) }
            case .reconnecting, .connecting, .idle: connecting = true
            case .error: failure = failure ?? app.error ?? app.processingStatus
            case .native, .off: native = true
            }
        }
        let places = { (uids: [String]) in uids.map(sound.name).sorted().formatted(.list(type: .and)) }
        if !reached.isEmpty {
            let note = missed.isEmpty ? "" : ", not on \(places(missed))"
            return .init(.working, "On \(places(reached))\(note).")
        }
        if !missed.isEmpty { return .init(.unsupported, "\(places(missed)) plays without it. \(effect.elsewhere)".trimmingCharacters(in: .whitespaces)) }
        if let failure { return .init(.failed, failure) }
        if connecting { return .init(.waiting, "The output is still connecting.") }
        if native, let current = sound.current, sound.airPlay.contains(current), !sound.airPlayEffects {
            return .init(.unsupported, "HomePod effects are off, so macOS plays it directly.")
        }
        return .init(.unknown, "AOM can’t tell whether it is heard. Check the output, then Reconnect Audio.")
    }

    /// The system's own balance: no mixing needed, only an output with two sides.
    static func balance(output: String?, adjustable: Bool) -> AOMWorkState? {
        guard let output else { return .init(.unknown, "No output was found.") }
        return adjustable ? nil : .init(.unsupported, "\(output) has one volume for both sides.")
    }

    static func homePod(isOn: Bool, mixing: Bool, preparing: Bool, active: Bool, recovering: Bool, playsToAirPlay: Bool) -> AOMWorkState {
        guard isOn else { return .init(.off, "macOS plays to a HomePod directly.") }
        guard mixing else { return .init(.waiting, "Kept. It is heard once app mixing is on.") }
        if recovering { return .init(.waiting, "Reconnecting. macOS plays directly until it answers.") }
        if preparing { return .init(.waiting, "Connecting. What plays now goes on.") }
        if active { return .init(.working) }
        return playsToAirPlay ? .init(.waiting, "It starts when an app plays there.") : .init(.waiting, "No HomePod or AirPlay output is in use.")
    }

    /// Why a receiver may crackle, and what would help. The cause is what was
    /// measured; without one it is said that there is none.
    static func overload(_ causes: [AudioSystemLoad.Cause]) -> String {
        causes.isEmpty ? "The cause isn’t known. Check the output, then look again." : AudioSystemLoad.detail(causes)
    }
}

/// The line under one effect. It reads what the page already holds.
struct AudioEffectReachLine: View {
    let effect: AudioEffectReach.Effect
    let isOn: Bool
    @EnvironmentObject private var updates: AudioMixerSurface
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs

    var body: some View {
        AOMStateLine(state: AudioEffectReach.state(effect, isOn: isOn, sound: .init(updates.service, outputs: outputs)))
    }
}

@MainActor
extension AudioEffectReach.Sound {
    init(_ service: AppAudioMixerService, outputs: AudioWorkspaceOutputs) {
        let directory = outputs.directory
        self.init(supported: service.isSupported, mixing: service.soundEnabled, apps: service.apps, airPlay: directory.airPlay,
                  names: Dictionary(directory.devices.map { ($0.uid, directory.name($0)) }, uniquingKeysWith: { first, _ in first }),
                  current: directory.current?.uid, airPlayEffects: service.airPlayProcessingEnabled,
                  direct: AirPlayDirectStream.isEnabled(), stable: service.stableAirPlayDynamics)
    }
}
