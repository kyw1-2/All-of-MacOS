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
                return (paused ? "REC paused " : "REC ") + String(format: "%02dm", minutes)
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

    /// 9.18: how often a system reading is taken, in Activity Monitor's words
    /// and with its usual pace. Every reading has macOS draw the whole status
    /// item again, on each display; until now it was every two seconds.
    enum Pace: Int, CaseIterable, Identifiable {
        case often = 2, normally = 5, rarely = 10

        static let key = "AOMMenuBarReadingPace"
        static let usual = Pace.normally
        static var chosen: Pace { Pace(rawValue: UserDefaults.standard.integer(forKey: key)) ?? usual }

        var id: Int { rawValue }
        var seconds: TimeInterval { TimeInterval(rawValue) }
        var title: String {
            switch self {
            case .often: "Often (2 sec)"
            case .normally: "Normally (5 sec)"
            case .rarely: "Rarely (10 sec)"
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
            AOMModuleSwitches.shared.set(.weather, on: true)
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

    /// What of the title moves on its own. A recording's minutes, the shelf's
    /// count and the weather post their own changes; nothing runs while AOM is
    /// idle with nothing pinned.
    static func needs(live: Live?, pinned: Pinned, countdowns: [Date], now: Date, pace: Pace = .chosen) -> MenuBarStatusClock.Needs {
        var needs = MenuBarStatusClock.Needs(stats: pinned.isStat, volume: pinned == .volume, battery: pinned == .battery,
                                             next: pinned.isStat ? nil : MenuBarStatusClock.nextMinute(after: now, towards: countdowns))
        if pinned.isStat { needs.every = pace.seconds }
        return needs
    }

    /// The dates the shown minutes run down to.
    @MainActor static func countdowns(live: Live?, now: Date) -> [Date] {
        var dates: [Date?] = []
        switch live {
        case .meeting: dates.append(MeetingAlerts.shared.upcoming?.start)
        case .keepAwake: dates.append(KeepAwakeService.shared.endsAt)
        default: break
        }
        if MenuBarTokens.isOn(.focus) { dates.append(FocusSession.shared.run.map { now.addingTimeInterval($0.remaining(at: now)) }) }
        if MenuBarTokens.isOn(.nextEvent) { dates.append(MeetingAlerts.shared.upcoming?.start) }
        return dates.compactMap { $0 }
    }
}

/// 8.18 (spec UI 2; Dot, Dato): the tokens beside AOM's icon, between the
/// live state and the pinned value. Stored as their raw names in order.
enum MenuBarTokens {
    static let key = "AOMMenuBarTokens.v1"

    static var enabled: [MenuBarToken] {
        get {
            let stored = UserDefaults.standard.stringArray(forKey: key).map { $0.compactMap(MenuBarToken.init(rawValue:)) } ?? MenuBarToken.defaults
            let helpers = MenuBarToken.allCases.filter { helper(of: $0).map { AOMExtras.isOn($0) } == true }
            guard !helpers.isEmpty else { return stored }
            return MenuBarToken.allCases.filter { helpers.contains($0) || stored.contains($0) }
        }
        set {
            UserDefaults.standard.set(newValue.filter { helper(of: $0) == nil }.map(\.rawValue), forKey: key)
            AOMMenuBarStatus.changed()
        }
    }

    static func isOn(_ token: MenuBarToken) -> Bool { enabled.contains(token) }

    /// The helper a token is the switch of.
    static func helper(of token: MenuBarToken) -> AOMExtra? {
        switch token {
        case .desktop: .desktopNumber
        case .agentLimits: .agentLimits
        case .focus, .nextEvent, .dday: nil
        }
    }

    static func set(_ token: MenuBarToken, on: Bool) {
        if let helper = helper(of: token) { AOMMain.now { AOMExtras.shared.set(helper, on: on) }; return }
        var list = enabled.filter { $0 != token }
        if on { list.append(token) }
        enabled = MenuBarToken.allCases.filter { list.contains($0) }
    }

    /// The tokens that have something to say now, in priority order.
    @MainActor static func texts(now: Date = Date(), inputs: AOMMenuBarStatus.Inputs? = nil) -> [(MenuBarToken, String)] {
        enabled.compactMap { token -> (MenuBarToken, String)? in
            switch token {
            case .focus:
                let session = FocusSession.shared
                guard let run = session.run else { return nil }
                if session.awaitsNextRound { return (token, "Focus ready") }
                let minutes = max(1, Int((run.remaining(at: now) / 60).rounded(.up)))
                return (token, run.phase.isBreak ? "Break \(minutes)m" : "Focus \(minutes)m")
            case .agentLimits:
                let monitor = AgentLimitsMonitor.shared
                return monitor.limits.isEmpty && monitor.present.isEmpty ? nil : (token, AOMAgentRings.mark)
            case .desktop:
                return DesktopNumber.shared.text.map { (token, $0) }
            case .nextEvent:
                // The live meeting countdown already says it inside 30 minutes.
                if let minutes = inputs?.meetingMinutes, minutes <= MeetingAlerts.countdownMinutes, !(inputs?.meetingShownElsewhere ?? false) {
                    return nil
                }
                guard let event = MeetingAlerts.shared.upcoming else { return nil }
                return MenuBarTokenLine.nextEvent(title: event.title, start: event.start, now: now).map { (token, $0) }
            case .dday:
                return DDayPin.token(MenuBarDDays.pins, now: now).map { (token, $0) }
            }
        }
    }
}

/// 8.18 (spec U04): dates pinned from the launcher ("크리스마스까지" › Pin to
/// Menu Bar). At most five; each leaves the day after its date.
enum MenuBarDDays {
    /// As last read, until a setting changes.
    private static let known = AOMLocked<(generation: UInt64, pins: [DDayPin])?>(nil)

    static var pins: [DDayPin] {
        get {
            let generation = AOMDefaultsGeneration.current
            if let known = known.value, known.generation == generation { return known.pins }
            let pins = UserDefaults.standard.decoded([DDayPin].self, forKey: DDayPin.storageKey) ?? []
            known.value = (generation, pins)
            return pins
        }
        set {
            UserDefaults.standard.setEncoded(Array(newValue.suffix(DDayPin.limit)), forKey: DDayPin.storageKey)
            AOMDefaultsGeneration.bump()
            AOMMenuBarStatus.changed()
        }
    }

    @MainActor static func pin(name: String, day: Date) {
        let start = Calendar.current.startOfDay(for: day)
        var list = DDayPin.active(pins, now: Date()).filter { $0.day != start }
        list.append(DDayPin(name: name, day: start))
        pins = list
        if !MenuBarTokens.isOn(.dday) { MenuBarTokens.set(.dday, on: true) }
        let pinned = DDayPin(name: name, day: start)
        GestureHUD.shared.show(title: "Pinned to the Menu Bar", detail: "\(pinned.text(now: Date())) · leaves the day after")
    }

    static func remove(_ id: UUID) { pins = pins.filter { $0.id != id } }

    /// Drops the pins whose day has passed (called when the day changes).
    static func prune() {
        let active = DDayPin.active(pins, now: Date())
        if active.count != pins.count { pins = active }
    }
}
