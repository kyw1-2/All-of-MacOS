import AOMCore
import AppKit

/// 7.42.2 (7.42.1 menu bar report, decision 2): beside AOM's icon, at most
/// one thing that is running now and one value the person chose to keep
/// there. Idle, the icon stands alone; a timed Keep Awake session adds
/// "Awake 18m", a recording "REC 04m". A state with its own menu bar item
/// (the meeting countdown or muted-mic icon) isn't repeated.
enum AOMMenuBarStatus {
    /// What is running, as the app knows it now.
    struct Inputs: Equatable {
        var recordingSeconds: Int?
        var recordingPaused = false
        var micMuted = false
        var micShownElsewhere = false
        var triggersPaused = false
        var meetingMinutes: Int?
        var meetingShownElsewhere = false
        var keepAwakeMinutesLeft: Int?
    }

    /// The running states, in the order they win the one place.
    enum Live: Equatable {
        case recording(minutes: Int, paused: Bool)
        case micMuted
        case triggersPaused
        case meeting(minutes: Int)
        case keepAwake(minutes: Int)

        /// The words in the menu bar.
        var text: String {
            switch self {
            case .recording(let minutes, let paused):
                return (paused ? "REC ❚❚ " : "REC ") + String(format: "%02dm", minutes)
            case .micMuted: return "Mic Off"
            case .triggersPaused: return "Paused"
            case .meeting(let minutes): return MenuBarMeetingCountdown.token(minutes)
            case .keepAwake(let minutes): return "Awake \(minutes)m"
            }
        }

        /// What VoiceOver and the tooltip say.
        var spoken: String {
            switch self {
            case .recording(let minutes, let paused):
                return paused ? "Screen recording paused at \(minutes) min" : "Screen recording, \(minutes) min"
            case .micMuted: return "Microphone muted"
            case .triggersPaused: return "Gestures and shortcuts paused"
            case .meeting(let minutes):
                return minutes > 0 ? "Next meeting in \(MenuBarMeetingCountdown.minuteLabel(minutes))" : "Meeting in progress"
            case .keepAwake(let minutes):
                return "Keep Awake, \(MenuBarMeetingCountdown.minuteLabel(minutes)) remaining"
            }
        }
    }

    /// Recording → muted mic → paused triggers → next meeting → Keep Awake.
    /// When the one on top ends, the next that still holds shows again.
    static func live(_ inputs: Inputs) -> Live? {
        if let seconds = inputs.recordingSeconds {
            return .recording(minutes: max(0, seconds) / 60, paused: inputs.recordingPaused)
        }
        if inputs.micMuted, !inputs.micShownElsewhere { return .micMuted }
        if inputs.triggersPaused { return .triggersPaused }
        if let minutes = inputs.meetingMinutes, !inputs.meetingShownElsewhere { return .meeting(minutes: max(0, minutes)) }
        if let minutes = inputs.keepAwakeMinutesLeft, minutes > 0 { return .keepAwake(minutes: minutes) }
        return nil
    }

    /// The value kept beside the icon whatever runs.
    enum Pinned: String, CaseIterable, Identifiable {
        case none, weather, shelf, volume, battery
        case cpu, memory, cpuAndMemory, network

        var isStat: Bool {
            switch self {
            case .cpu, .memory, .cpuAndMemory, .network: true
            default: false
            }
        }
        var title: String {
            switch self {
            case .none: "Nothing"
            case .weather: "Weather"
            case .shelf: "Drop Shelf items"
            case .volume: "Volume"
            case .battery: "Battery"
            case .cpu: "CPU usage"
            case .memory: "Memory usage"
            case .cpuAndMemory: "CPU and memory"
            case .network: "Network speed"
            }
        }
    }

    static let previousKey = "AOMBeforeSystemStats"
    static let pinnedKey = "AOMMenuBarPinnedValue"
    static let showsLiveKey = "AOMMenuBarShowsLiveStatus"

    /// On unless turned off in Settings › Menu Bar.
    static var showsLive: Bool {
        get { UserDefaults.standard.object(forKey: showsLiveKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: showsLiveKey); changed() }
    }

    /// The weather keeps its 7.24 switch (Weather › Inside AOM's icon), so
    /// people who had combined it keep it, and choosing it here sets it.
    @MainActor static var pinned: Pinned {
        if MenuBarWeather.showsInAOMIcon { return .weather }
        return Pinned(rawValue: UserDefaults.standard.string(forKey: pinnedKey) ?? "") ?? .none
    }

    @MainActor static func setPinned(_ choice: Pinned) {
        if choice.isStat, !pinned.isStat {
            UserDefaults.standard.set(pinned.rawValue, forKey: previousKey)
        }
        UserDefaults.standard.set(choice == .weather ? Pinned.none.rawValue : choice.rawValue, forKey: pinnedKey)
        if choice == .weather {
            _ = AOMModuleSwitches.shared.set(.weather, on: true)
            MenuBarWeather.shared.setShowsInAOMIcon(true)
        } else if MenuBarWeather.showsInAOMIcon {
            MenuBarWeather.shared.setShowsInAOMIcon(false)
        }
        changed()
    }

    static func changed() { NotificationCenter.default.post(name: AOMCombinedStatus.didChange, object: nil) }

    /// The text after the icon: " REC 04m | 3°", " 18m", " 3°" or "".
    static func title(live: Live?, pinned: String?) -> String {
        let parts = [live?.text, pinned].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "" : " " + parts.joined(separator: " | ")
    }

    // MARK: Reading the app

    @MainActor static func currentInputs() -> Inputs {
        var inputs = Inputs()
        let recorder = ScreenRecordingService.shared
        if recorder.isRecording {
            inputs.recordingSeconds = recorder.elapsedSeconds
            inputs.recordingPaused = recorder.isPaused
        }
        let mic = MicMuteController.shared
        inputs.micMuted = mic.isMuted
        inputs.micShownElsewhere = mic.showsIndicator
        inputs.triggersPaused = TriggerSuppression.shared.isPaused
        inputs.meetingMinutes = MeetingAlerts.shared.minutesToNext
        inputs.meetingShownElsewhere = MeetingAlerts.shared.showsCountdownItem
        inputs.keepAwakeMinutesLeft = KeepAwakeService.remainingMinutes(until: KeepAwakeService.shared.endsAt, now: Date())
        return inputs
    }

    @MainActor static func pinnedText(_ choice: Pinned) -> String? {
        switch choice {
        case .cpu, .memory, .cpuAndMemory, .network:
            return StatsReadout.shared.value?.text
        case .none: return nil
        case .weather: return MenuBarWeather.shared.combinedText
        case .shelf:
            let count = FilesShelfStore.shared.items.count
            return count == 0 ? nil : "\(count)"
        case .volume:
            if AudioOutputService.isOutputMuted() { return "Muted" }
            return AudioOutputService.currentVolume().map { "\(Int((Double($0) * 100).rounded()))%" }
        case .battery:
            return HardwareCareModel.shared.power?.percent.map { "\(Int($0))%" }
        }
    }

    /// Whether the title needs reading again on its own: a minute count
    /// moves, or a pinned value changes without telling AOM. Nothing runs
    /// while AOM is idle with nothing pinned (or only the weather, which
    /// posts its own changes).
    static func needsTimer(live: Live?, pinned: Pinned) -> Bool {
        switch live {
        case .recording, .meeting, .keepAwake: return true
        default: return pinned.isStat || pinned == .volume || pinned == .battery || pinned == .shelf
        }
    }
}
