import AOMCore
import AppKit

/// Everything Focus runs, created once. In unit tests and isolated UI
/// previews it uses a throwaway settings suite and its own data folder,
/// and its system seam reads but never acts (no hiding, quitting or HUDs).
@MainActor
final class FocusEnvironment {
    static let shared = FocusEnvironment()

    let isolated: Bool
    let directory: URL
    let system: FocusSystem
    let settings: FocusSettingsStore
    let lists: FocusListsStore
    let activity: FocusActivityStore
    let idleApps: FocusIdleAppsController
    let reminders: FocusReminderController
    private(set) var started = false
    /// 7.3: the module switch. Off: idle-app rules and break reminders stop.
    var moduleOn = true {
        didSet {
            guard moduleOn != oldValue else { return }
            idleApps.moduleOn = moduleOn
            reminders.moduleOn = moduleOn
            idleApps.refresh()
            reminders.refresh()
            FocusModule.publishStatus()
        }
    }

    private init() {
        isolated = PresetManager.isRunningTests || PresetManager.isUIPreview
        directory = FocusStorage.defaultDirectory
        let system: FocusSystem = FocusLiveSystem(isolated: isolated)
        self.system = system
        settings = FocusSettingsStore(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "Focus"))
        lists = FocusListsStore(directory: directory)
        activity = FocusActivityStore(directory: directory)
        // Timers and observers run in the app and in previews, never under XCTest.
        let schedules = !PresetManager.isRunningTests
        idleApps = FocusIdleAppsController(system: system, settings: settings, lists: lists, activity: activity,
                                           schedules: schedules && !PresetManager.isUIPreview)
        reminders = FocusReminderController(system: system, settings: settings, schedules: schedules && !PresetManager.isUIPreview)
        idleApps.onChange = { FocusModule.publishStatus() }
        settings.onChange = { [weak self] old, new in self?.settingsChanged(from: old, to: new) }
        lists.onChange = { [weak self] old, new in self?.listsChanged(from: old, to: new) }
    }

    /// Launch: start what the settings turn on. Nothing runs for a feature
    /// that is off.
    func start() {
        guard !started else { return }
        started = true
        idleApps.refresh()
        reminders.refresh()
        FocusModule.publishStatus()
        // Settings › Data › Reset Preferences removes the settings key and
        // posts this; Focus then runs with the defaults.
        resetObserver = NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil,
                                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings.reload() }
        }
        // Pending list and activity writes finish before AOM exits.
        terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                     object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { FocusStorage.flush() }
        }
    }

    private var resetObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?

    private func settingsChanged(from old: FocusSettings, to new: FocusSettings) {
        if old.idleAppsEnabled != new.idleAppsEnabled || old.memoryPressureEnabled != new.memoryPressureEnabled
            || old.memoryPressureMinimumIdleMinutes != new.memoryPressureMinimumIdleMinutes {
            idleApps.refresh()
        }
        if old.eyeBreaksEnabled != new.eyeBreaksEnabled || old.standBreaksEnabled != new.standBreaksEnabled
            || old.standMinutes != new.standMinutes {
            reminders.refresh()
        }
        FocusModule.publishStatus()
    }

    private func listsChanged(from old: FocusLists, to new: FocusLists) {
        if old.idleRules != new.idleRules { idleApps.refresh() }
        FocusModule.publishStatus()
    }
}

/// Focus (Quitter's idle-app rules; a memory saver for 8 GB Macs; break
/// reminders). 7.58: the session timer is gone. Per-app input sources live
/// in Settings › General (`AppInputSourcesModule`). `AOMProductivityModules`
/// calls the entry points.
@MainActor
enum FocusModule {
    static var environment: FocusEnvironment { .shared }

    /// Called once at launch (never in UI previews or unit tests).
    static func start() {
        environment.moduleOn = true
        environment.start()
    }

    /// 7.3: the module switch. Idle-app rules and break reminders stop; the
    /// lists and the activity stay.
    static func stop() {
        environment.moduleOn = false
        // 8.7: a running Focus session ends with its module.
        FocusSession.shared.stop(announce: false)
    }

    /// The status menu's Productivity item: "Quit Idle Apps Now" while there
    /// are idle-app rules.
    static func statusMenuItems() -> [NSMenuItem] {
        guard environment.idleApps.hasRules else { return [] }
        let quit = QuickAccessMenuAction.item("Quit Idle Apps Now", symbol: "memorychip") {
            MainActor.assumeIsolated { quitIdleAppsNow() }
        }
        quit.toolTip = "Quits the apps in Focus › Idle apps that aren't in use"
        return [quit]
    }

    /// Asks before quitting: names the apps and their memory. Apps with
    /// unsaved changes still ask to save; nothing is force quit.
    static func quitIdleAppsNow() {
        let env = environment
        let candidates = env.idleApps.quitNowCandidates()
        guard !candidates.isEmpty else {
            env.system.showHUD(symbol: "memorychip", title: "No Idle Apps to Quit",
                               detail: "Listed apps are in use, playing or recording audio, or not open", seconds: 2.5)
            return
        }
        guard !env.isolated else { return }
        env.system.appFootprints(for: candidates.map(\.app.pid)) { totals in
            let names = candidates.map { decision -> String in
                totals[decision.app.pid].map { "\(decision.app.name) (\(FocusByteFormat.string($0)))" } ?? decision.app.name
            }
            let total = candidates.compactMap { totals[$0.app.pid] }.reduce(0, +)
            let alert = NSAlert()
            alert.messageText = candidates.count == 1 ? "Quit \(candidates[0].app.name)?"
                : "Quit \(candidates.count) idle apps\(total > 0 ? " using \(FocusByteFormat.string(total))" : "")?"
            alert.informativeText = ListFormatter.localizedString(byJoining: names)
                + ". Apps with unsaved changes ask to save first."
            alert.addButton(withTitle: candidates.count == 1 ? "Quit App" : "Quit Apps")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.last?.keyEquivalent = "\u{1b}"
            AOMOverlayActivation.activateForOverlay()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            env.idleApps.quit(candidates)
        }
    }

    /// Shows the main window on the Focus page.
    static func openPage() {
        guard let delegate = AppDelegate.current else { return }
        delegate.appState?.selectedMainTab = .focus
        delegate.showMainWindow()
    }

    /// Writes Workspace's Focus tile: on while idle-app rules or a break
    /// reminder run.
    static func publishStatus() {
        let env = environment
        let summary = statusSummary(idleRulesOn: env.idleApps.shouldRun,
                                    remindersOn: FocusReminderKind.allCases.contains { env.reminders.isEnabled($0) })
        let status = AOMModuleStatusBoard.focus
        if status.isOn != summary.isOn { status.isOn = summary.isOn }
        if status.detail != summary.detail { status.detail = summary.detail }
    }

    struct StatusSummary: Equatable {
        var isOn: Bool
        var detail: String
    }

    static func statusSummary(idleRulesOn: Bool, remindersOn: Bool) -> StatusSummary {
        switch (idleRulesOn, remindersOn) {
        case (true, true): return StatusSummary(isOn: true, detail: "Watching idle apps · Break reminders on")
        case (true, false): return StatusSummary(isOn: true, detail: "Watching idle apps")
        case (false, true): return StatusSummary(isOn: true, detail: "Break reminders on")
        case (false, false): return StatusSummary(isOn: false, detail: "Off")
        }
    }
}
