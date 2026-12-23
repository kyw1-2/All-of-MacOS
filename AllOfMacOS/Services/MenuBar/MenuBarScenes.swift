import AppKit
import AOMCore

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
        return date.formatted(date: .omitted, time: .shortened)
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([MenuBarScene].self, from: data) {
            scenes = saved
        } else {
            scenes = []
        }
    }

    func setScenes(_ next: [MenuBarScene]) {
        scenes = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.defaultsKey) }
        lastWinner = nil
        guard !PresetManager.isRunningTests, AOMModuleSwitches.shared.isOn(.menuBarHider) else { return }
        start()
    }

    /// Called at launch and after every edit: listens only while a rule is on.
    func start() {
        let wanted = scenes.contains { $0.isEnabled }
        guard wanted else { stop(); takeBack(); return }
        if powerToken == nil {
            powerToken = AOMPowerSourceMonitor.shared.add { [weak self] in
                MainActor.assumeIsolated { self?.schedule() }
            }
        }
        if observers.isEmpty {
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            })
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            })
        }
        let needsClock = scenes.contains { scene in
            guard scene.isEnabled else { return false }
            if case .schedule = scene.trigger { return true }
            if case .batteryAtMost = scene.trigger { return true }
            return false
        }
        if needsClock, timer == nil {
            let clock = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            }
            clock.tolerance = 10
            RunLoop.main.add(clock, forMode: .common)
            timer = clock
        } else if !needsClock {
            timer?.invalidate(); timer = nil
        }
        schedule()
    }

    func stop() {
        AOMPowerSourceMonitor.shared.remove(powerToken)
        powerToken = nil
        observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        timer?.invalidate(); timer = nil
        pending?.cancel(); pending = nil
        activeSceneID = nil
        lastWinner = nil
    }

    /// The situation that chose the preset ended, or no rule is left to say so:
    /// back to the default layout, unless the person has picked another preset
    /// since.
    private func takeBack() {
        guard let mine = appliedByScene else { return }
        if MenuBarPresets.applied == mine { MenuBarPresets.removeApplied() }
        appliedByScene = nil
    }

    /// Bursts (a dock with two displays, app switching) settle first.
    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.evaluate() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    static func currentContext(now: Date = Date()) -> MenuBarSceneContext {
        let power = SystemConditions.current()
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        let builtIn = NSScreen.screens.filter { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        }.count
        return MenuBarSceneContext(onBattery: power.powerSource.map { $0 == "battery" },
                                   batteryPercent: power.batteryPercent,
                                   externalDisplays: NSScreen.screens.count - builtIn,
                                   frontBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                                   weekday: parts.weekday ?? 1,
                                   minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    func evaluate() {
        let presets = Set(MenuBarPresets.all.map(\.name))
        let winner = MenuBarSceneEngine.winner(scenes, context: Self.currentContext(), presets: presets)
        guard lastWinner != .some(winner?.id) else { return }
        lastWinner = .some(winner?.id)
        activeSceneID = winner?.id
        if let winner {
            if MenuBarPresets.applied != winner.presetName { MenuBarPresets.apply(winner.presetName) }
            appliedByScene = winner.presetName
        } else {
            takeBack()
        }
    }
}
