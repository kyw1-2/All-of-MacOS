import AOMCore
import AppKit
import SwiftUI

// 9.18 (AOM-UX-05): Settings › Modules › Right now. AOM is slow or the fan runs,
// and nothing in AOM said which of its parts works. macOS counts an app as one,
// so no part is said to take a share of it: the figure over them is the app's,
// and turning one off shows what it took.

/// What AOM has worked and holds, as Activity Monitor counts it. Pure, but for `mark`.
struct AOMOwnUse: Equatable {
    /// The processor time AOM has used up to a moment.
    struct Mark: Equatable {
        let at: TimeInterval
        let worked: TimeInterval
    }

    /// Of one core, 100 being all of it.
    var share: Double?
    var bytes: UInt64?

    static func mark() -> Mark {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> TimeInterval { TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000 }
        return Mark(at: ProcessInfo.processInfo.systemUptime, worked: seconds(usage.ru_utime) + seconds(usage.ru_stime))
    }

    /// Nil until there is some time between the two.
    static func share(from old: Mark, to new: Mark) -> Double? {
        let passed = new.at - old.at
        guard passed >= 0.5 else { return nil }
        return max(0, (new.worked - old.worked) / passed * 100)
    }

    var words: String {
        [share.map { $0 < 1 ? "Less than 1% of one core" : "\(Int($0.rounded()))% of one core" } ?? "Measuring…",
         bytes.map { "\(SystemStatus.memorySize($0)) of memory" }].compactMap { $0 }.joined(separator: " · ")
    }
}

/// One of the parts that work without being asked each time.
struct AOMWorkPart: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case keys, sound, clipboard, reading, agents, pins }
    enum State: String, Equatable {
        case working = "Working", waiting = "Waiting", off = "Off"
    }

    let kind: Kind
    let state: State
    let detail: String
    /// When it last did something.
    var last: Date?

    var id: String { kind.rawValue }
    var isOn: Bool { state != .off }

    var title: String {
        switch kind {
        case .keys: "Gestures and shortcuts"
        case .sound: "Sound of each app"
        case .clipboard: "Clipboard history"
        case .reading: "Menu bar reading"
        case .agents: "Agent limits"
        case .pins: "Pinned windows"
        }
    }

    /// "Working · 2 apps play through AOM · 3 min. ago"
    func words(now: Date) -> String {
        [state.rawValue, detail.isEmpty ? nil : detail, last.map { AOMRelativeTime.string($0, now: now) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    struct Facts: Equatable {
        var engineOn = true
        var lastGesture: Date?
        var soundOn = false
        var appsPlaying = 0
        var clipboardOn = false
        var lastCopy: Date?
        var reading: String?
        var pace = ""
        var agentsOn = false
        var agentsAsking = 0
        var lastAgent: Date?
        var pins = 0
    }

    /// Pure.
    static func all(_ facts: Facts) -> [Self] {
        var parts = [
            Self(kind: .keys, state: facts.engineOn ? .waiting : .off, detail: facts.engineOn ? "Listens for your gestures and keys" : "", last: facts.engineOn ? facts.lastGesture : nil),
            Self(kind: .sound, state: !facts.soundOn ? .off : facts.appsPlaying > 0 ? .working : .waiting,
                 detail: !facts.soundOn ? "" : facts.appsPlaying == 0 ? "No app plays through AOM" : facts.appsPlaying == 1 ? "1 app plays through AOM" : "\(facts.appsPlaying) apps play through AOM"),
            Self(kind: .clipboard, state: facts.clipboardOn ? .waiting : .off, detail: facts.clipboardOn ? "Last copy" : "", last: facts.clipboardOn ? facts.lastCopy : nil),
            Self(kind: .reading, state: facts.reading == nil ? .off : .working, detail: facts.reading.map { "\($0), \(facts.pace)" } ?? ""),
            Self(kind: .agents, state: !facts.agentsOn ? .off : facts.agentsAsking > 0 ? .working : .waiting,
                 detail: !facts.agentsOn ? "" : facts.agentsAsking > 0 ? "Asks now" : "Last answer", last: facts.agentsOn && facts.agentsAsking == 0 ? facts.lastAgent : nil),
        ]
        if facts.pins > 0 { parts.append(Self(kind: .pins, state: .working, detail: facts.pins == 1 ? "1 live picture of a window" : "\(facts.pins) live pictures of windows")) }
        return parts
    }

    @MainActor
    static func facts() -> Facts {
        let clipboard = ClipboardStore.shared, agents = AgentLimitsMonitor.shared, pinned = AOMMenuBarStatus.pinned
        var facts = Facts()
        facts.engineOn = AppDelegate.current?.appState?.globalEnabled ?? true
        facts.lastGesture = GestureLog.shared.entries.last { $0.level == .detect || $0.level == .fire }?.timestamp
        facts.soundOn = AppAudioMixerService.shared.isSupported && AppAudioMixerService.shared.soundEnabled
        if #available(macOS 14.2, *), facts.soundOn {
            facts.appsPlaying = AppAudioEngine.shared.sessions.values.filter { !$0.isResting && !$0.muteOnly }.count
        }
        facts.clipboardOn = facts.engineOn && clipboard.settings.enabled && !clipboard.paused
        facts.lastCopy = clipboard.entries.lazy.map(\.lastCopiedAt).max()
        facts.reading = pinned.isStat ? pinned.title : nil
        facts.pace = "every \(AOMMenuBarStatus.Pace.chosen.rawValue) seconds"
        facts.agentsOn = AOMExtras.isOn(.agentLimits)
        facts.agentsAsking = agents.asking.count
        facts.lastAgent = agents.limits.lazy.map(\.seen).max()
        facts.pins = WindowPinningService.shared.pins.filter { !$0.isPaused }.count
        return facts
    }

    static let sample = all(Facts(lastGesture: Date().addingTimeInterval(-40), soundOn: true, appsPlaying: 1, clipboardOn: true,
                                  lastCopy: Date().addingTimeInterval(-240), reading: "CPU usage", pace: "every 5 seconds",
                                  agentsOn: true, lastAgent: Date().addingTimeInterval(-600)))
}

/// The figure and the parts, looked at every two seconds while they are seen.
struct AOMOwnLoadRows: View {
    static let keywords = ["slow", "cpu", "processor", "memory", "load", "performance", "fan", "battery", "lag", "stutter",
                           "느림", "느려요", "버벅임", "렉", "부하", "성능", "프로세서", "메모리", "배터리", "팬", "진단"]

    @State private var use = AOMOwnUse()
    @State private var mark: AOMOwnUse.Mark?
    @State private var parts: [AOMWorkPart] = []
    @State private var now = Date()
    /// What the menu bar showed before it was turned off here.
    @State private var reading = AOMMenuBarStatus.Pinned.cpu

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMSettingRow("All of AOM", detail: use.words, symbol: "gauge.with.dots.needle.33percent", showsDivider: false) {
                Button("Activity Monitor") {
                    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
                    NSWorkspace.shared.openApplication(at: app, configuration: .init())
                }
                .controlSize(.small)
            }
            .accessibilityElement(children: .contain)
            ForEach(parts) { part in
                AOMSettingRow(part.title, detail: part.words(now: now), symbol: symbol(part.kind)) { control(part) }
            }
            AOMFootnote("Turn a part off to see what it takes", detail: "macOS counts AOM as one app, so its parts have no figures of their own. Turn one off and watch the first row.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AOMSpace.rowInset).padding(.vertical, AOMSpace.x2)
        }
        .onAppear(perform: look)
        .aomEvery(2, perform: look)
    }

    private func look() {
        now = Date()
        guard !PresetManager.isUIPreview else {
            (use, parts) = (AOMOwnUse(share: 2.4, bytes: 148_000_000), AOMWorkPart.sample)
            return
        }
        let next = AOMOwnUse.mark()
        if let mark {
            guard let share = AOMOwnUse.share(from: mark, to: next) else { return refresh() }
            use.share = share
        }
        mark = next
        use.bytes = FocusSystemProbes.footprint(of: getpid())
        refresh()
    }

    private func refresh() {
        let found = AOMWorkPart.all(AOMWorkPart.facts())
        if found != parts { parts = found }
    }

    private func symbol(_ kind: AOMWorkPart.Kind) -> String {
        switch kind {
        case .keys: "hand.draw"
        case .sound: "slider.horizontal.3"
        case .clipboard: "doc.on.clipboard"
        case .reading: "menubar.rectangle"
        case .agents: "gauge.with.dots.needle.50percent"
        case .pins: "pin"
        }
    }

    @ViewBuilder
    private func control(_ part: AOMWorkPart) -> some View {
        if part.kind == .pins {
            Button("Unpin All") { WindowPinningService.shared.unpinAll(); refresh() }.controlSize(.small)
        } else {
            Toggle(part.title, isOn: Binding(get: { part.isOn }, set: { turn(part.kind, on: $0) }))
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
                .disabled(part.kind == .sound && !AppAudioMixerService.shared.isSupported)
        }
    }

    private func turn(_ kind: AOMWorkPart.Kind, on: Bool) {
        guard !PresetManager.isUIPreview else { return }
        let state = AppDelegate.current?.appState
        switch kind {
        case .keys:
            if let state, state.globalEnabled != on { state.toggleGlobalEnabled() }
        case .sound:
            AppAudioMixerService.shared.soundEnabled = on
        case .clipboard:
            let store = ClipboardStore.shared
            if on, !store.settings.enabled || state?.globalEnabled == false { AOMSettingsLink.open(.clipboard) }
            WorkspaceHistoryState.setCollection(on, in: store, engineOn: state?.globalEnabled ?? true)
        case .reading:
            let shown = AOMMenuBarStatus.pinned
            if !on, shown.isStat { reading = shown }
            // As “Off” in Menu Bar › System Stats: what stood there before comes back.
            let before = AOMMenuBarStatus.Pinned(rawValue: UserDefaults.standard.string(forKey: AOMMenuBarStatus.previousKey) ?? "")
            AOMMenuBarStatus.setPinned(on ? reading : before.flatMap { $0.isStat ? nil : $0 } ?? .none)
        case .agents:
            UserDefaults.standard.set(on, forKey: AOMExtra.agentLimits.key)
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        case .pins: break
        }
        refresh()
    }
}
