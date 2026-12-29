import AOMCore
import AppKit
import SwiftUI

// AOM 7.3: module switches (DeepSeek design v2 §5, Codex 7.2.3 report p. 7).
//
// 7.2 started nine modules at launch and none could be stopped. A module
// that does background work can now be turned off without a restart: its
// observers, event monitors, timers and panels stop, and every way in — the
// status menu, the launcher, hotkeys, Workspace and automations — goes
// through the same check and says that the module is off, with Settings one
// click away. The launcher (PaletteModule: the ⌥Space panel, Ask AI,
// snippets, Kill Apps) is essential and has no switch. Turning a module
// back on starts it where it was; the saved options inside it are kept.

/// A module that can be turned off.
enum AOMModuleSwitch: String, CaseIterable, Identifiable, Codable {
    case files, folderRules, textActions, focus, micMute, inputSources, screenRuler, clickHints
    /// 7.4, off until turned on.
    case menuBarHider, memoryWatch, meetingAlerts, weather

    /// Off until turned on: they add menu bar items, ask for Calendar or
    /// post alerts, so nothing changes for anyone who doesn't choose them.
    static let optIn: Set<AOMModuleSwitch> = [.menuBarHider, .memoryWatch, .meetingAlerts, .weather]
    var isOptIn: Bool { Self.optIn.contains(self) }

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, detail: String, symbol: String) {
        switch self {
        case .files: return ("Files", "Open and Save dialog helper, Drop Shelf, shake to open", "tray.and.arrow.down")
        case .folderRules: return ("Folder Rules", "Watches folders and runs their rules", "folder.badge.gearshape")
        case .textActions: return ("Text Actions", "The bar over selected text", "text.cursor")
        case .focus: return ("Focus", "Idle-app rules, memory saver, break reminders", "timer")
        case .micMute: return ("Mic Mute", "Mute hotkey, push-to-talk, auto-mute, menu bar dot", "mic.slash")
        case .inputSources: return ("Input Sources", "Per-app input sources and the 한/A badge", "keyboard.badge.ellipsis")
        case .screenRuler: return ("Screen Ruler", "Measure on screen", "ruler")
        case .clickHints: return ("Click Hints", "Click by typing letters over buttons", "cursorarrow.click.badge.clock")
        case .menuBarHider: return ("Menu Bar Hider", "Hides icons you put in Hidden; the hide arrow shows them", "chevron.left.2")
        case .memoryWatch: return ("Memory Watch", "Alerts on memory pressure or heavy swap, with the apps using most", "memorychip")
        case .meetingAlerts:
            return (
                "Meeting Alerts",
                "Countdown in the menu bar and a full-screen alert as a meeting starts",
                "calendar.badge.clock"
            )
        case .weather:
            return (
                "Menu Bar Weather",
                "A city's temperature in the menu bar, details a click away; no location permission",
                "cloud.sun"
            )
        }
    }

    var detail: String { aomTitleMetadata.detail }

    var symbol: String { aomTitleMetadata.symbol }

    /// Holds background work (observers, timers, event monitors) while on.
    var runsInBackground: Bool { self != .screenRuler && self != .clickHints }
}

@MainActor
final class AOMModuleSwitches: ObservableObject {
    static let shared = AOMModuleSwitches()
    static let key = "AOMModules.v1"

    /// The modules turned off (none by default).
    @Published private(set) var off: Set<AOMModuleSwitch>
    /// 7.4: the opt-in modules turned on.
    @Published private(set) var optedIn: Set<AOMModuleSwitch>
    static let optInKey = "AOMModules.optIn.v1"
    /// How many times each module started and stopped (Settings shows them in debug builds).
    @Published private(set) var counters: [AOMModuleSwitch: (starts: Int, stops: Int)] = [:]
    private var running: Set<AOMModuleSwitch> = []
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.key) ?? []
        off = Set(stored.compactMap(AOMModuleSwitch.init(rawValue:))).subtracting(AOMModuleSwitch.optIn)
        optedIn = Set((defaults.stringArray(forKey: Self.optInKey) ?? []).compactMap(AOMModuleSwitch.init(rawValue:)))
            .intersection(AOMModuleSwitch.optIn)
    }

    func isOn(_ module: AOMModuleSwitch) -> Bool { module.isOptIn ? optedIn.contains(module) : !off.contains(module) }

    var isRunningForTests: Set<AOMModuleSwitch> { running }

    /// Launch: starts every module that is on (the launcher always).
    func startAll() {
        for module in AOMModuleSwitch.allCases where isOn(module) { start(module) }
        if !PresetManager.isRunningTests { PaletteModule.start() }
    }

    /// Turns a module on or off now.
    func set(_ module: AOMModuleSwitch, on: Bool) {
        if module.isOptIn {
            if on { optedIn.insert(module) } else { optedIn.remove(module) }
            defaults.set(optedIn.map(\.rawValue).sorted(), forKey: Self.optInKey)
        } else {
            if on { off.remove(module) } else { off.insert(module) }
            defaults.set(off.map(\.rawValue).sorted(), forKey: Self.key)
        }
        if on { start(module) } else { stop(module) }
    }

    private func start(_ module: AOMModuleSwitch) {
        guard !running.contains(module) else { return }
        running.insert(module)
        counters[module, default: (0, 0)].starts += 1
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        switch module {
        case .files: FilesModule.start()
        case .folderRules: FolderRulesModule.start()
        case .textActions: TextActionsModule.start()
        case .focus: FocusModule.start()
        case .micMute: MicMuteModule.start()
        case .inputSources: AppInputSourcesModule.start()
        case .screenRuler: ScreenRulerModule.start()
        case .clickHints: ClickHintsModule.start()
        case .menuBarHider: MenuBarHider.shared.start(); MenuBarSceneMonitor.shared.start()
        case .memoryWatch: MemoryWatch.shared.start()
        case .meetingAlerts: MeetingAlerts.shared.start()
        case .weather: MenuBarWeather.shared.start()
        }
    }

    private func stop(_ module: AOMModuleSwitch) {
        guard running.contains(module) else { return }
        running.remove(module)
        counters[module, default: (0, 0)].stops += 1
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        switch module {
        case .files: FilesModule.stop()
        case .folderRules: FolderRulesModule.stop()
        case .textActions: TextActionsModule.stop()
        case .focus: FocusModule.stop()
        case .micMute: MicMuteModule.stop()
        case .inputSources: AppInputSourcesModule.stop()
        case .screenRuler, .clickHints: break
        case .menuBarHider: MenuBarHider.shared.stop(); MenuBarSceneMonitor.shared.stop()
        case .memoryWatch: MemoryWatch.shared.stop()
        case .meetingAlerts: MeetingAlerts.shared.stop()
        case .weather: MenuBarWeather.shared.stop()
        }
    }

    /// The shared check every entry point asks. Off: a HUD says so with the
    /// way back, and the caller does nothing.
    func allows(_ module: AOMModuleSwitch) -> Bool {
        guard !isOn(module) else { return true }
        GestureHUD.shared.show(title: "\(module.title) Is Off", detail: "Turn it on in Settings › Modules.")
        return false
    }
}

extension AOMModuleSwitch {
    /// Pure: the module a launcher row belongs to (nil: none). Pages
    /// ("go.<tab>") and the module's own tools and rows. Asked of some
    /// thousand rows whenever a module is off, so most are told from their
    /// first letter (9.2).
    static func owner(ofPaletteItem id: String) -> AOMModuleSwitch? {
        switch id.utf8.first {
        case UInt8(ascii: "g"): return pageOwners[id]
        case UInt8(ascii: "r"): return id.hasPrefix("rules.") || id.hasPrefix("ruleitem.") ? .folderRules : nil
        case UInt8(ascii: "f"): return id.hasPrefix("files.tool.") ? .files : id.hasPrefix("focus.") ? .focus : nil
        default: return nil
        }
    }
    private static let pageOwners: [String: AOMModuleSwitch] = [
        "go.\(AOMMainTab.folderRules.rawValue)": .folderRules, "go.\(AOMMainTab.files.rawValue)": .files,
        "go.\(AOMMainTab.textActions.rawValue)": .textActions, "go.\(AOMMainTab.focus.rawValue)": .focus
    ]

    /// A page row stays (its settings and data are still there); a tool or row of the module goes.
    static func isPage(_ id: String) -> Bool { id.hasPrefix("go.") }
}

extension AOMModuleSwitches {
    /// 7.3 (review): the launcher shows a module that is off the same way
    /// every other entry point does. Its tools and rows leave the search;
    /// its page stays, marked Off; searching finds "Turn On <module>".
    @MainActor
    static func gated<Item>(_ items: [(id: String, item: Item)], isSearching: Bool, switches: AOMModuleSwitches = .shared,
                            mark: (inout Item) -> Void = { _ in }, turnOnRow: (AOMModuleSwitch) -> Item) -> [Item] {
        gatedRows(items, isSearching: isSearching, switches: switches, id: { $0.id }, value: { $0.item },
                  mark: mark, turnOnRow: turnOnRow)
    }

    /// Use the catalog in place. An empty launcher with no disabled
    /// modules can share its array all the way to ranking.
    static func gatedCatalog<Item: Identifiable>(_ items: [Item], isSearching: Bool, switches: AOMModuleSwitches = .shared,
                                                 mark: (inout Item) -> Void,
                                                 turnOnRow: (AOMModuleSwitch) -> Item) -> [Item] where Item.ID == String {
        if !isSearching && switches.off.isEmpty { return items }
        return gatedRows(items, isSearching: isSearching, switches: switches, id: { $0.id }, value: { $0 },
                         mark: mark, turnOnRow: turnOnRow)
    }

    private static func gatedRows<Row, Item>(_ items: [Row], isSearching: Bool, switches: AOMModuleSwitches,
                                             id: (Row) -> String, value: (Row) -> Item, mark: (inout Item) -> Void,
                                             turnOnRow: (AOMModuleSwitch) -> Item) -> [Item] {
        guard !switches.off.isEmpty || isSearching else { return items.map(value) }
        var out: [Item] = []
        out.reserveCapacity(items.count + switches.off.count)
        for entry in items {
            let key = id(entry)
            guard let module = AOMModuleSwitch.owner(ofPaletteItem: key), !switches.isOn(module) else {
                out.append(value(entry))
                continue
            }
            if AOMModuleSwitch.isPage(key) {
                var item = value(entry)
                mark(&item)
                out.append(item)
            }
        }
        if isSearching { out += AOMModuleSwitch.allCases.filter { !switches.isOn($0) }.map(turnOnRow) }
        return out
    }
}
