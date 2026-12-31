import AOMCore
import AppKit
import SwiftUI

/// 8.18 (spec §5, R01–R17): features AOM already has that are off or never
/// set up, each with its state in words and one button — Turn On where one
/// switch does it, otherwise the place to set it up. Nothing turns on by
/// itself; an item that is on moves to the folded "On" list.
struct ReadyToTurnOnSection: View {
    @State private var items: [DormantFeature] = []
    @State private var showsOn = false
    /// 9.14: thirty modules under the log were a wall. Six are read, the rest are one press away.
    @State private var showsAll = false
    private static let first = 6
    /// What may have turned one on or off. 9.2: heard only while Recap is on
    /// screen, and once for a slider that is dragged. Working the list out
    /// asks for the default browser and decodes the plans and rules, and each
    /// step of a slider on any page did so once Recap had been opened.
    @StateObject private var changes = AOMPageObservation([
        NotificationCenter.default.publisher(for: .aomSettingChanged)
            .merge(with: NotificationCenter.default.publisher(for: FocusSession.didChange))
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .map { _ in () }.eraseToAnyPublisher(),
    ])

    var body: some View {
        let off = items.filter { !$0.isOn }
        let on = items.filter(\.isOn)
        AOMModuleSection("Ready to Turn On", detail: off.isEmpty ? "All on" : "\(off.count) still off",
                   help: "Features already in AOM that are off or not set up yet. Turn On flips one switch; Open goes to the place to set it up. Nothing changes until you click.") {
            ForEach(showsAll ? off : Array(off.prefix(Self.first))) { item in module(item) }
            if off.count > Self.first {
                AOMFoldButton(showsAll ? "Show Fewer" : "Show All (\(off.count))", isExpanded: $showsAll)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .aomModuleWide()
            }
            if !on.isEmpty {
                AOMFoldButton("On (\(on.count))", isExpanded: $showsOn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .aomModuleWide()
                if showsOn { ForEach(on) { item in module(item) } }
            }
        }
        .onAppear(perform: reload)
        .onReceive(changes.objectWillChange) { reload() }
        .aomObserving(changes)
    }

    /// 9.10: pressed anywhere; a small button stood at the end of a line each.
    @ViewBuilder private func module(_ item: DormantFeature) -> some View {
        let detail = "\(item.state) · \(item.why)"
        if !item.isOn || item.kind == .open {
            Button {
                item.run()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { reload() }
            } label: {
                AOMModuleFace(title: item.title, detail: detail, symbol: item.symbol, lit: item.isOn) { AOMModuleValue(item.buttonTitle, lit: item.isOn) }
            }
            .buttonStyle(AOMModuleButtonStyle(lit: item.isOn))
            .help(item.place)
            .accessibilityLabel("\(item.buttonTitle) \(item.title)")
            .accessibilityHint(detail)
        } else {
            AOMModuleFace(title: item.title, detail: detail, symbol: item.symbol, lit: true) { AOMModuleValue("On", lit: true) }
                .background { AOMModuleFill(lit: true) }
                .help(item.place)
                .accessibilityElement(children: .combine)
        }
    }

    private func reload() { items = DormantFeature.all() }
}

/// One of the spec's seventeen, read from the app now.
struct DormantFeature: Identifiable {
    enum Kind { case turnOn, start, open }

    let id: String
    let title: String
    let symbol: String
    let state: String
    let why: String
    let place: String
    let isOn: Bool
    let kind: Kind
    let run: @MainActor () -> Void

    var buttonTitle: String {
        switch kind {
        case .turnOn: "Turn On"
        case .start: "Start"
        case .open: "Open"
        }
    }

    @MainActor static func all() -> [DormantFeature] {
        var list: [DormantFeature] = []
        let defaults = UserDefaults.standard

        // R01
        let router = PaletteLinkRouter.shared
        let routerSettings = router.settings
        let routerOn = routerSettings.isEnabled && router.isDefaultBrowser
        list.append(DormantFeature(
            id: "R01", title: "Link router", symbol: "arrow.triangle.branch",
            state: routerOn ? "On" : "\(routerSettings.rules.count) rule\(routerSettings.rules.count == 1 ? "" : "s") saved, \(routerSettings.isEnabled ? "AOM isn't the default browser" : "router off")",
            why: "School portal, GitHub and localhost links to the right browser", place: "Settings › General › Links",
            isOn: routerOn, kind: .turnOn) {
                var settings = PaletteLinkRouter.shared.settings
                settings.isEnabled = true
                // 9.6.2: as in Settings: other links stay with the browser used until now.
                if let previous = PaletteLinkRouter.shared.currentBrowserBundleID,
                   settings.fallbackBrowserBundleID == PaletteLinkRouterSettings().fallbackBrowserBundleID {
                    settings.fallbackBrowserBundleID = previous
                }
                settings.save()
                if !PaletteLinkRouter.shared.isDefaultBrowser {
                    // macOS asks first, in its own dialog.
                    PaletteLinkRouter.shared.makeDefaultBrowser { _ in NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
                }
                NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
            })

        // R02
        let plan = FocusSession.plan
        let week = FocusNotes.shared.week
        // 9.3.1: "never run" was said of one that ran two weeks ago.
        let atRest = plan.summary + (FocusNotes.shared.rounds.isEmpty ? " saved, never run" : " saved, not run this week")
        list.append(DormantFeature(
            id: "R02", title: "Focus plan", symbol: "moon",
            state: FocusSession.shared.run != nil ? "Running" : week.sessions > 0 ? "\(week.sessions) round\(week.sessions == 1 ? "" : "s") this week" : atRest,
            why: "Class work and exam practice in rounds", place: "Focus page, or “focus plan” in the launcher",
            isOn: FocusSession.shared.run != nil || week.sessions > 0, kind: .start) { FocusSession.shared.startPlan() })

        // R03
        let dim = WindowDimmer.shared.isEnabled
        list.append(DormantFeature(
            id: "R03", title: "Dim behind the front window", symbol: "circle.lefthalf.filled",
            state: dim ? "On" : "Off", why: "The window you work in stands out among terminals and browsers",
            place: "Launcher › Dim Behind Front Window", isOn: dim, kind: .turnOn) { WindowDimmer.shared.setEnabled(true) })

        // R04
        let input = AppInputSourcesSettings(defaults: defaults), rules = input.rules.count
        list.append(DormantFeature(
            id: "R04", title: "Input source per app", symbol: "keyboard.badge.ellipsis",
            state: (input.isEnabled ? "" : "Off, ") + "\(rules) app rule\(rules == 1 ? "" : "s")", why: "English in Codex, Claude and editors; Korean in documents",
            place: "Settings › Typing & Input", isOn: input.isEnabled && (rules > 0 || input.remembers || input.fallback != nil), kind: .open) { AOMSettingsLink.open(AOMSettingsLink.inputSourceRules) })

        // R05, R07, R08, R16: triggers
        let triggers = AppState.current?.currentPreset.triggers ?? []
        let cheatSheet = triggers.contains { $0.isEnabled && Self.contains($0.actions) { $0.actionType == .showCheatSheet } }
        list.append(DormantFeature(
            id: "R05", title: "Unused deck keys and corners", symbol: "square.grid.3x3",
            state: "\(triggers.count) trigger\(triggers.count == 1 ? "" : "s")", why: "Put Start Focus, a scene or the cheat sheet on keys and corners not used yet",
            place: "Automation", isOn: false, kind: .open) { AppDelegate.current?.showMainWindow(on: .gestures) })
        list.append(DormantFeature(
            id: "R16", title: "Cheat sheet on a key", symbol: "list.bullet.rectangle",
            state: cheatSheet ? "On a trigger" : "No trigger shows it", why: "See every trigger on one screen",
            place: "Automation › a trigger › Show Cheat Sheet", isOn: cheatSheet, kind: .open) { AppDelegate.current?.showMainWindow(on: .gestures) })

        // R11
        let text = TextActionsPreferences.shared.settings
        let devActions: [TextActionID] = [.formatJSON, .base64, .urlCoding, .changeCase]
        let devOn = devActions.allSatisfy { text.isOn($0) }
        list.append(DormantFeature(
            id: "R11", title: "Developer text actions", symbol: "curlybraces",
            state: devOn ? "On" : "\(devActions.filter { text.isOn($0) }.count) of 4 on", why: "Format JSON, Base64, URL coding and case for logs and configs",
            place: "Text Actions", isOn: devOn, kind: .turnOn) {
                var settings = TextActionsPreferences.shared.settings
                for id in devActions { settings.setAction(id, isOn: true) }
                TextActionsPreferences.shared.settings = settings
            })

        // R12
        let scripts = MenuBarScripts.shared.scripts.count
        list.append(DormantFeature(
            id: "R12", title: "Menu bar scripts", symbol: "terminal",
            state: scripts == 0 ? "None yet" : "\(scripts) script\(scripts == 1 ? "" : "s")", why: "Proxy and server status in words in the menu bar",
            place: "Menu Bar › Settings › Scripts", isOn: scripts > 0, kind: .open) { AppDelegate.current?.showMainWindow(on: .menuBar) })

        // R13
        let dialogs = FilesSettings.shared.dialogHelper
        list.append(DormantFeature(
            id: "R13", title: "Open and Save dialog helper", symbol: "folder.badge.gearshape",
            state: dialogs ? "On" : "Off", why: "Recent and favourite folders in every upload and save dialog",
            place: "Files › Open and Save Dialogs", isOn: dialogs, kind: .turnOn) { FilesSettings.shared.dialogHelper = true })

        // R14
        let warmth = DisplayWarmthController.shared.schedule
        list.append(DormantFeature(
            id: "R14", title: "Warm screen at night", symbol: "sun.haze",
            state: warmth.enabled ? "On" : "\(warmth.nightKelvin) K from \(Self.clock(warmth.nightStartMinute)) to \(Self.clock(warmth.nightEndMinute)) saved, off",
            why: "Easier on the eyes for late work", place: "Menu bar panel › search “warm”",
            isOn: warmth.enabled, kind: .turnOn) { DisplayWarmthController.shared.setScheduleEnabled(true) })

        // R15
        let sentinel = UninstallSentinelWatcher.shared.isEnabled
        list.append(DormantFeature(
            id: "R15", title: "Uninstall Sentinel", symbol: "trash",
            state: sentinel ? "On" : "Off", why: "Offers a review of what an app left behind; deletes nothing by itself",
            place: "System Tools › Uninstall", isOn: sentinel, kind: .turnOn) { UninstallSentinelWatcher.shared.setEnabled(true) })

        // R17
        let meetings = AOMModuleSwitches.shared.isOn(.meetingAlerts)
        list.append(DormantFeature(
            id: "R17", title: "Meeting and class countdown", symbol: "calendar.badge.clock",
            state: meetings ? "On" : "Off", why: "Minutes to the next class in the menu bar and the island, Join from there",
            place: "Settings › Modules", isOn: meetings, kind: .turnOn) {
                AOMModuleSwitches.shared.set(.meetingAlerts, on: true)
                NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
            })

        // R06, R09, R10: set up where they live.
        list.append(DormantFeature(
            id: "R06", title: "Scenes for class and coding", symbol: "square.stack.3d.up",
            state: "Set up in Automation", why: "Apps, window places, sound output and Keep Awake in one step",
            place: "Automation › Scenes", isOn: false, kind: .open) { AppDelegate.current?.showMainWindow(on: .gestures) })
        list.append(DormantFeature(
            id: "R09", title: "Pinboards that sort themselves", symbol: "pin.square",
            state: "Set up in Clipboard", why: "School links, GitHub links and terminal copies into their own pinboards",
            place: "Clipboard › a pinboard › Smart Rules", isOn: false, kind: .open) { AppDelegate.current?.showMainWindow(on: .clipboard) })
        list.append(DormantFeature(
            id: "R10", title: "A locked pinboard for keys", symbol: "lock.square",
            state: "Set up in Clipboard", why: "Tokens kept out of history, search, the launcher and the MCP server",
            place: "Clipboard › a pinboard › Lock with Touch ID", isOn: false, kind: .open) { AppDelegate.current?.showMainWindow(on: .clipboard) })

        // U05: typed values still in the preset.
        let plain = triggers.reduce(0) { $0 + Self.count($1.actions) { $0.actionType == .typeText && ($0.parameters.keychainItem ?? "").isEmpty && ($0.parameters.text ?? "").count >= 8 } }
        list.append(DormantFeature(
            id: "U05", title: "Typed values in the Keychain", symbol: "key",
            state: plain == 0 ? "None in the preset" : "\(plain) Type Text step\(plain == 1 ? "" : "s") keep text in the preset",
            why: "A typed password belongs in the Keychain, not in preset backups", place: "Automation › the step › Move Text to Keychain",
            isOn: plain == 0, kind: .open) { AppDelegate.current?.showMainWindow(on: .gestures) })
        // 9.4: the helpers with a switch of their own.
        list += AOMExtra.dormant(in: defaults)
        return list
    }

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    static func contains(_ actions: [TriggerAction], where match: (TriggerAction) -> Bool) -> Bool {
        count(actions, where: match) > 0
    }

    static func count(_ actions: [TriggerAction], where match: (TriggerAction) -> Bool) -> Int {
        actions.reduce(0) { total, action in
            total + (match(action) ? 1 : 0) + count(action.parameters.children ?? [], where: match)
                + count(action.parameters.elseChildren ?? [], where: match)
        }
    }
}
