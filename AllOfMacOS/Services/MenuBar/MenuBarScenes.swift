import AppKit
import AOMCore
import Combine

/// 8.15 (feature spec E18, Bartender's triggers): apply a saved menu bar
/// preset when the Mac's situation changes — on battery, low battery, an
/// external display, an app in front, or a time of day. The first rule that
/// matches wins. A rule acts only when the winner changes, so a preset the
/// person picks by hand stays until the situation changes again. No location
/// or network names are read (a Wi-Fi rule would need Location Services).
struct MenuBarScene: Codable, Equatable, Identifiable {
    enum Trigger: Codable, Equatable, Hashable {
        case onBattery
        case onPowerAdapter
        case batteryAtMost(Int)
        case externalDisplay
        case app(bundleID: String, name: String)
        /// Calendar weekdays (1 = Sunday); empty is every day. Minutes from
        /// midnight; a window past midnight belongs to the day it starts.
        case schedule(days: [Int], start: Int, end: Int)
    }

    var id = UUID()
    var presetName: String
    var trigger: Trigger
    var isEnabled = true
}

struct MenuBarSceneContext: Equatable {
    var onBattery: Bool?
    var batteryPercent: Int?
    var externalDisplays: Int
    var frontBundleID: String?
    /// 1 = Sunday … 7 = Saturday.
    var weekday: Int
    var minute: Int
}

enum MenuBarSceneEngine {
    /// The first enabled rule whose preset still exists and whose trigger holds.
    static func winner(_ scenes: [MenuBarScene], context: MenuBarSceneContext, presets: Set<String>) -> MenuBarScene? {
        scenes.first { $0.isEnabled && presets.contains($0.presetName) && matches($0.trigger, context) }
    }

    static func matches(_ trigger: MenuBarScene.Trigger, _ context: MenuBarSceneContext) -> Bool {
        switch trigger {
        case .onBattery: return context.onBattery == true
        case .onPowerAdapter: return context.onBattery == false
        case .batteryAtMost(let percent):
            guard let level = context.batteryPercent, context.onBattery == true else { return false }
            return level <= percent
        case .externalDisplay: return context.externalDisplays > 0
        case .app(let bundleID, _):
            return context.frontBundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
        case .schedule(let days, let start, let end):
            let start = min(max(start, 0), 1439), end = min(max(end, 0), 1439)
            let onDay: (Int) -> Bool = { days.isEmpty || days.contains($0) }
            if start == end { return onDay(context.weekday) }
            if start < end { return onDay(context.weekday) && context.minute >= start && context.minute < end }
            let yesterday = context.weekday == 1 ? 7 : context.weekday - 1
            return (onDay(context.weekday) && context.minute >= start) || (onDay(yesterday) && context.minute < end)
        }
    }

    /// "On battery", "Xcode is in front", "Weekdays 9:00–18:00".
    static func describe(_ trigger: MenuBarScene.Trigger) -> String {
        switch trigger {
        case .onBattery: return "On battery"
        case .onPowerAdapter: return "On power adapter"
        case .batteryAtMost(let percent): return "Battery at \(percent)% or less"
        case .externalDisplay: return "An external display is connected"
        case .app(_, let name): return "\(name) is in front"
        case .schedule(let days, let start, let end):
            let time = start == end ? "all day" : "\(clock(start))–\(clock(end))"
            return "\(dayList(days)) \(time)"
        }
    }

    static func clock(_ minute: Int) -> String {
        var parts = DateComponents()
        parts.hour = minute / 60
        parts.minute = minute % 60
        guard let date = Calendar.current.date(from: parts) else { return "\(minute / 60):\(minute % 60)" }
        return date.aomTime
    }

    static func dayList(_ days: [Int]) -> String {
        let set = Set(days)
        if set.isEmpty || set.count == 7 { return "Every day" }
        if set == [2, 3, 4, 5, 6] { return "Weekdays" }
        if set == [1, 7] { return "Weekends" }
        let symbols = Calendar.current.shortWeekdaySymbols
        return set.sorted().compactMap { symbols.indices.contains($0 - 1) ? symbols[$0 - 1] : nil }.joined(separator: ", ")
    }
}

/// Watches power, displays, the front app and the clock while any rule is on.
@MainActor
final class MenuBarSceneMonitor: ObservableObject {
    static let shared = MenuBarSceneMonitor()
    static let defaultsKey = "AOMMenuBar.scenes"

    @Published private(set) var scenes: [MenuBarScene]
    /// The rule now in charge, for the editor ("Applied by …").
    @Published private(set) var activeSceneID: UUID?
    private let defaults: UserDefaults
    private var powerToken: UUID?
    private var watched: Set<Need> = []
    private var screenUse: AnyCancellable?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private var lastWinner: UUID??
    /// The preset a rule applied, so only that one is taken off again. 9.2:
    /// kept across launches; AOM forgot it, and the preset stayed for good
    /// when it was opened again while the rule held.
    private var appliedByScene: String? {
        get { defaults.string(forKey: Self.appliedKey) }
        set { defaults.set(newValue, forKey: Self.appliedKey) }
    }
    static let appliedKey = "AOMMenuBar.scenes.applied"
    static let previousKey = "AOMMenuBar.scenes.previousPreset"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        scenes = Self.read(defaults) ?? []
    }

    private static func read(_ defaults: UserDefaults) -> [MenuBarScene]? {
        guard let object = defaults.object(forKey: defaultsKey) else { return [] }
        guard let data = object as? Data else { return nil }
        return try? JSONDecoder().decode([MenuBarScene].self, from: data)
    }

    /// False when what is stored can't be read: it is left as it is.
    @discardableResult
    func setScenes(_ next: [MenuBarScene]) -> Bool {
        guard Self.read(defaults) == scenes, let data = try? JSONEncoder().encode(next) else { return false }
        defaults.set(data, forKey: Self.defaultsKey)
        scenes = next
        lastWinner = nil
        guard !PresetManager.isRunningTests, AOMModuleSwitches.shared.isOn(.menuBarHider) else { return true }
        start()
        return true
    }

    /// Called at launch and after every edit: listens only while a rule is on.
    func start() {
        let wanted = scenes.contains { $0.isEnabled }
        guard wanted else {
            stop()
            if Self.read(defaults) == scenes { takeBack() }
            return
        }
        if screenUse == nil {
            screenUse = AOMScreenUse.shared.$isInUse.sink { [weak self] inUse in
                self?.screenChanged(inUse)
            }
        } else { screenChanged(AOMScreenUse.shared.isInUse) }
    }

    private func screenChanged(_ inUse: Bool) {
        // Keep lastWinner while away: a manual choice still overrides the
        // same rule on return. Never apply a preset for the login window.
        guard inUse else { stopWatching(); return }
        let needs = Self.needs(of: scenes)
        if needs != watched {
            stopWatching()
            watch(needs)
        }
        schedule()
    }

    /// 9.2: what the enabled rules ask about. Only that is watched and read:
    /// one rule about the time had the battery and the displays read with
    /// every change of the app in front.
    enum Need: Hashable { case power, displays, app, clock }

    static func needs(of scenes: [MenuBarScene]) -> Set<Need> {
        Set(scenes.filter(\.isEnabled).map { scene in
            switch scene.trigger {
            case .onBattery, .onPowerAdapter, .batteryAtMost: return .power
            case .externalDisplay: return .displays
            case .app: return .app
            case .schedule: return .clock
            }
        })
    }

    private func watch(_ needs: Set<Need>) {
        watched = needs
        if needs.contains(.power) {
            // The level too: macOS says so with each percent.
            powerToken = AOMPowerSourceMonitor.shared.add { [weak self] in
                MainActor.assumeIsolated { self?.schedule() }
            }
        }
        func on(_ center: NotificationCenter, _ name: Notification.Name) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            })
        }
        if needs.contains(.displays) { on(.default, NSApplication.didChangeScreenParametersNotification) }
        if needs.contains(.app) { on(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification) }
        if needs.contains(.clock) {
            // A timer stands still while the Mac sleeps, and doesn't know of
            // another time zone.
            on(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
            on(.default, .NSSystemClockDidChange)
            on(.default, .NSSystemTimeZoneDidChange)
        }
    }

    /// Pure: minutes until the next time a schedule can begin or end.
    static func minutesToNextEdge(_ scenes: [MenuBarScene], minute: Int) -> Int? {
        let edges = scenes.filter(\.isEnabled).flatMap { scene -> [Int] in
            guard case .schedule(_, let start, let end) = scene.trigger else { return [] }
            // All day changes with the day.
            return start == end ? [0] : [min(max(start, 0), 1439), min(max(end, 0), 1439)]
        }
        return edges.map { ($0 - minute + 1440 - 1) % 1440 + 1 }.min()
    }

    /// One timer for the next edge; a rule about the time had one tick a minute.
    private func armClock(now: Date = Date()) {
        timer?.invalidate()
        timer = nil
        guard let next = LocalScheduleClock.nextCheck(after: now, minutesToEdge: { Self.minutesToNextEdge(scenes, minute: $0) }) else { return }
        let clock = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        clock.tolerance = 5
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    func stop() {
        screenUse = nil
        stopWatching()
        activeSceneID = nil
        lastWinner = nil
    }

    private func stopWatching() {
        pending?.cancel(); pending = nil
        watched = []
        AOMPowerSourceMonitor.shared.remove(powerToken)
        powerToken = nil
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        timer?.invalidate(); timer = nil
    }

    /// Keep lastWinner: the same rule must not immediately undo a manual edit.
    func manualChoice() {
        if activeSceneID != nil { activeSceneID = nil }
        if appliedByScene != nil { appliedByScene = nil }
        defaults.removeObject(forKey: Self.previousKey)
    }

    private func takeBack() {
        guard let mine = appliedByScene else { return }
        if MenuBarPresets.applied == mine {
            if let object = defaults.object(forKey: Self.previousKey) {
                guard let data = object as? Data,
                      let previous = try? JSONDecoder().decode(MenuBarPresets.Preset.self, from: data),
                      let presets = MenuBarPresets.read(.standard) else { return }
                if presets.contains(where: { $0.name == previous.name }) {
                    MenuBarPresets.install(previous)
                    manualChoice()
                    return
                }
            }
            guard MenuBarPresets.removeFromLayout() else { return }
        }
        manualChoice()
    }

    /// Bursts (a dock with two displays, app switching) settle first.
    private func schedule() {
        guard !watched.isEmpty else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.evaluate() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Only what `needs` asks for is read; the rest stays unknown.
    static func currentContext(now: Date = Date(), needs: Set<Need>) -> MenuBarSceneContext {
        let power = needs.contains(.power) ? SystemConditions.current() : nil
        let parts = Calendar.current.dateComponents([.weekday, .hour, .minute], from: now)
        let external = !needs.contains(.displays) ? 0 : NSScreen.screens.filter { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return true }
            return CGDisplayIsBuiltin(id) == 0
        }.count
        return MenuBarSceneContext(onBattery: power?.powerSource.map { $0 == "battery" },
                                   batteryPercent: power?.batteryPercent,
                                   externalDisplays: external,
                                   frontBundleID: needs.contains(.app) ? NSWorkspace.shared.frontmostApplication?.bundleIdentifier : nil,
                                   weekday: parts.weekday ?? 1,
                                   minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    func evaluate() {
        if watched.contains(.clock) { armClock() }
        guard let saved = MenuBarPresets.read(.standard) else { return }
        let presets = Set(saved.map(\.name))
        let winner = MenuBarSceneEngine.winner(scenes, context: Self.currentContext(needs: Self.needs(of: scenes)), presets: presets)
        follow(winner, presets: saved)
    }

    func follow(_ winner: MenuBarScene?, presets: [MenuBarPresets.Preset]) {
        guard lastWinner != .some(winner?.id) else { return }
        lastWinner = .some(winner?.id)
        guard let winner else { takeBack(); return }
        guard let preset = presets.first(where: { $0.name == winner.presetName }) else { return }
        let current = MenuBarPresets.applied
        if appliedByScene != current { manualChoice() }
        // Matching an already selected preset isn't a write. Across successive
        // rule changes keep the person's actual layout, not a second rule's.
        if current != preset.name {
            if appliedByScene == nil {
                if let current {
                    let previous = MenuBarPresets.Preset(name: current, sections: MenuBarSectionStore.all)
                    guard let data = try? JSONEncoder().encode(previous) else { return }
                    defaults.set(data, forKey: Self.previousKey)
                } else { defaults.removeObject(forKey: Self.previousKey) }
            }
            MenuBarPresets.install(preset)
            appliedByScene = preset.name
        }
        activeSceneID = appliedByScene == preset.name ? winner.id : nil
    }
}
