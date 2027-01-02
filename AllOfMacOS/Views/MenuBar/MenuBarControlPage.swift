import AOMCore
import AppKit
import ApplicationServices
import SwiftUI

/// All work areas remain directly selectable, organized by the task they configure.
enum MenuBarSettingsTab: String, CaseIterable, Identifiable {
    case general, layout, items, bar, hotkeys, advanced, weather, aomMenu, stats, scripts
    static let key = "AOMMenuBarSettingsTab"
    static let quickPanes: [Self] = [.layout, .items, .aomMenu, .stats]
    static let otherPanes = allCases.filter { !quickPanes.contains($0) }

    struct NavigationGroup: Identifiable {
        let title: String
        let panes: [MenuBarSettingsTab]
        var id: String { title }
    }

    static let navigationGroups = [
        NavigationGroup(title: "Manage Menu Bar Icons", panes: [.layout, .items, .general, .bar, .hotkeys]),
        NavigationGroup(title: "Customize AOM", panes: [.aomMenu, .stats, .weather, .scripts, .advanced])
    ]

    var navigationTitle: String {
        switch self {
        case .layout: "Arrange Icons"
        case .items: "Apps and Icons"
        case .general: "Hiding and Reveal"
        case .bar: "Hidden Icons Bar"
        case .hotkeys: "Keyboard Shortcuts"
        case .aomMenu: "Panel and Menu"
        case .stats: "System Stats"
        case .weather: "Weather"
        case .scripts: "Scripts"
        case .advanced: "Advanced"
        }
    }

    var shortTitle: String {
        switch self {
        case .layout: return "Layout"
        case .items: return "By App"
        case .aomMenu: return "Panel and Menu"
        default: return title
        }
    }

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String) {
        switch self {
        case .general: return ("General", "gearshape")
        case .layout: return ("Menu Bar Items", "menubar.rectangle")
        case .items: return ("Item Settings", "list.bullet.rectangle")
        case .bar: return ("Bar", "menubar.dock.rectangle")
        case .hotkeys: return ("Hotkeys", "keyboard")
        case .advanced: return ("Advanced", "slider.horizontal.3")
        case .weather: return ("Weather", "cloud.sun")
        case .aomMenu: return ("AOM Menu", "slider.horizontal.below.rectangle")
        case .stats: return ("System Stats", "cpu")
        case .scripts: return ("Scripts", "terminal")
        }
    }
    var instructions: String {
        switch self {
        case .stats: "Choose a live reading beside the AOM icon. Icon hiding can stay off."
        case .scripts: "Run your scripts, and SwiftBar or xbar plugins, as menu bar items."
        case .aomMenu: "A click opens the panel. A right-click opens the command menu."
        case .weather: "Choose a location and where to show its temperature."
        case .hotkeys: "Set shortcuts to reveal icons or open a menu."
        case .bar: "Choose how hidden icons appear in the floating bar."
        case .advanced: "Adjust how AOM manages and restores menu bar icons."
        case .general, .layout, .items: "Arrange icons and choose how to reveal them."
        }
    }

    var symbol: String { aomTitleMetadata.symbol }
}

/// The map and the editable lanes describe different things. The layout
/// page keeps them together; editing the click panel has its own entry.
struct MenuBarControlPage: View {
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @ObservedObject private var layout = MenuBarLayoutModel.shared
    @ObservedObject private var native = MenuBarNativeHiding.shared
    @AppStorage(MenuBarSettingsTab.key) private var tabRaw = MenuBarSettingsTab.layout.rawValue
    @State private var setup = false
    @StateObject private var feedback = AOMToastModel()
    @AppStorage(MenuBarPrefs.setupKey) private var setupDone = false
    /// Accessibility, looked at as the page opens and when AOM comes forward,
    /// as after a visit to System Settings (9.2, re-review 05-29).
    @State private var trusted = AOMPermissionCache.accessibilityTrusted

    private var tab: MenuBarSettingsTab { MenuBarSettingsTab(rawValue: tabRaw) ?? .layout }

    @ViewBuilder
    private var pane: some View {
        switch tab {
        case .general: MenuBarGeneralPane()
        case .layout:
            MenuBarLayoutEditor(toast: feedback, trusted: trusted)
        case .items:
            AOMSection("Icons by App", padding: 14) { MenuBarItemSettingsList(trusted: trusted) }
        case .bar: MenuBarBarPane()
        case .hotkeys: MenuBarHotkeysPane()
        case .advanced: MenuBarAdvancedPane()
        case .weather: MenuBarWeatherPane()
        case .scripts: MenuBarScriptsPane()
        case .aomMenu: MenuBarAOMMenuPane()
        case .stats:
            AOMSystemStatsSettings()
            AOMSection("Hardware Sensors") {
                SensorSettingsView()
            }
            AOMSection("More Detail") {
                AOMSettingRow("System Tools", detail: "Inspect processor history, memory pressure and free disk space",
                              symbol: "chart.xyaxis.line", showsDivider: false) {
                    Button("Open System Tools") { AOMSetupRoute.systemTools.open() }
                }
            }
        }
    }

    private var usesIconLayout: Bool {
        tab == .layout || tab == .items || tab == .general
    }

    private var guideButton: some View {
        Button { setup = true } label: {
            Label(setupDone || PresetManager.isUIPreview ? "Icon Guide" : "Set Up Icons…",
                  systemImage: "questionmark.circle")
        }
        .help("Learn how to place and reveal menu bar icons")
    }

    @ViewBuilder private var pageHeader: some View {
        if usesIconLayout {
            AOMPageHeader(tab.navigationTitle, subtitle: summary ?? tab.instructions,
                          status: headline.map { AOMStatus($0, tone: headerTone) }) {
                if showsReadAgain { readAgainButton }
                if tab == .layout, !layout.isSample, !modules.isOn(.menuBarHider), trusted {
                    Button("Turn On Hiding") { modules.set(.menuBarHider, on: true) }
                        .controlSize(.regular)
                        .help("Apply Hidden and Always Hidden placements")
                }
                guideButton
            }
        } else {
            AOMPageHeader(tab.navigationTitle, subtitle: tab.instructions)
        }
    }

    private var headerTone: AOMTone {
        if layout.isSample || layout.busy || !modules.isOn(.menuBarHider) { return .neutral }
        return !trusted || (layout.lastRefresh != nil && !layout.lastScanComplete) ? .warning : .neutral
    }

    @ViewBuilder private var moveFailure: some View {
        if !layout.isSample, !native.rejectedSections.isEmpty {
            let count = MenuBarMoveRecovery.affected(layout.items, sections: native.rejectedSections)
            let title = count == 0 ? "Couldn’t apply the icon layout" :
                "Couldn’t apply the layout to \(count) icon\(count == 1 ? "" : "s")"
            AOMNotice(.warning, title, detail: "macOS didn’t accept the hide list. Your choices are still saved.") {
                Button("Retry") {
                    let hider = MenuBarHider.shared
                    guard !MenuBarTriggers.shared.settling else {
                        feedback.show("The menu bar is still moving. Try again in a moment.", tone: .info)
                        return
                    }
                    if native.rejectedSections.contains(.hidden) && !hider.isCollapsed { hider.collapse(quiet: true) }
                    else { hider.reapply() }
                }.disabled(layout.busy || !modules.isOn(.menuBarHider))
            }
        } else if !layout.isSample, let request = layout.unconfirmedMove {
            AOMNotice(.warning, "1 icon move unconfirmed", detail: "\(request.item.displayName) to \(request.section.title)") {
                Button("Retry") { layout.retryMove() }.disabled(layout.busy || layout.mirrorReadOnly)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Keep the work areas visible while a long settings pane scrolls.
            sections
                .frame(maxWidth: AOMMainTab.menuBar.archetype.maxWidth, alignment: .leading)
                .padding(.horizontal, AOMSpace.pageMargin)
                .padding(.vertical, AOMSpace.x2)
                .frame(maxWidth: .infinity)
            AOMRowDivider()
            AOMPage(spacing: AOMSpace.x4) {
                pageHeader
                moveFailure
                pane
            }
            .id(tab)
        }
        .aomPageGround()
        .background { escapeToLayout }
        .aomPage("Menu Bar")
        .aomToast(feedback)
        .aomSheet(isPresented: $setup) { MenuBarSetupGuide { setup = false } }
        .onReceive(NotificationCenter.default.publisher(for: .aomMenuBarSetup)) { _ in setup = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in trusted = AXIsProcessTrusted() }
        .onAppear {
            trusted = AXIsProcessTrusted()
            if let raw = MenuBarPreviewFlags.tab {
                tabRaw = raw
            } else if MenuBarLayoutModel.showsSample {
                tabRaw = MenuBarSettingsTab.layout.rawValue
            }
            if MenuBarPreviewFlags.setup { setup = true }
        }
        .aomPageLifecycle(minimumInterval: 20, onActivate: {
            if usesIconLayout && AXIsProcessTrusted() { layout.refresh(quietly: true) }
        })
        .onChange(of: usesIconLayout) { _, usesLayout in
            if usesLayout && AXIsProcessTrusted() { layout.refresh(quietly: true) }
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ForEach(MenuBarSettingsTab.navigationGroups) { group in
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(group.title).aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: AOMSpace.x1)], spacing: AOMSpace.x1) {
                        ForEach(group.panes) { area in
                            let chosen = area == tab
                            Button { tabRaw = area.rawValue } label: {
                                HStack(spacing: AOMSpace.x2) {
                                    Image(systemName: area.symbol)
                                        .foregroundStyle(chosen ? AOMColor.accent : AOMColor.textGuide)
                                        .accessibilityHidden(true)
                                    Text(area.navigationTitle)
                                        .font(AOMFont.callout.weight(chosen ? .semibold : .regular))
                                        .foregroundStyle(chosen ? AOMColor.text : AOMColor.textGuide)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    if chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                                }
                                .padding(.horizontal, AOMSpace.x2)
                                .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
                                .background { if chosen { AOMRowPlate(selected: true) } }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(AOMRowButtonStyle())
                            .accessibilityAddTraits(.aomSelected(chosen, base: .isButton))
                            .accessibilityHint(area.instructions)
                            .help(area.instructions)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu Bar management sections")
    }

    /// Esc goes back to Layout. 9.15: only the key; the Layout tab is in sight
    /// on every pane, and an arrow after the last control pointed at nothing.
    @ViewBuilder private var escapeToLayout: some View {
        if tab != .layout {
            Button(MenuBarSettingsTab.layout.navigationTitle) { tabRaw = MenuBarSettingsTab.layout.rawValue }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    /// 7.41 (UI/UX review M1): General asked for a refresh to check every item
    /// while Refresh lived only on the map. The retry now sits beside the
    /// sentence that asks for it: on every pane but the map (which has its
    /// own), and on the map too while the last scan is incomplete. The
    /// layout and the selection stay as they are while it reads.
    private var inlineScan: Bool {
        tab == .layout && trusted && !layout.isSample && layout.positionReview?.gaps.isEmpty == false
    }

    private var showsReadAgain: Bool {
        // 9.16.0: on Layout it stands in the line under the map that says how
        // the read went.
        if tab == .layout && trusted { return false }
        return MenuBarReadAgain.shows(hidingOn: modules.isOn(.menuBarHider) || tab == .items, isSample: layout.isSample,
                               canRead: trusted, onMap: tab == .layout,
                               lastScanComplete: layout.lastScanComplete)
    }

    private var readAgainButton: some View {
        Button { layout.refresh() } label: {
            if layout.busy {
                HStack(spacing: AOMSpace.x1) {
                    ProgressView().controlSize(.small)
                    Text("Updating…")
                }
            } else {
                Label("Read Icons Again", systemImage: "arrow.clockwise")
            }
        }
        .disabled(layout.busy)
        .help("Retries reading menu bar icons without moving them")
    }

    /// One line under the title: is hiding on, and how many apps are where.
    /// 7.16 (GPT V07): off, no Accessibility, not read yet and "nothing
    /// hidden" are different states; apps are counted once across lanes and
    /// items without an owner aren't counted as an app.
    /// 7.67 (redesign P1): none on Layout while all is well — the map's
    /// brackets and the lanes already count the icons.
    private var headline: String? {
        if inlineScan && modules.isOn(.menuBarHider) { return nil }
        if layout.busy && !layout.isSample && modules.isOn(.menuBarHider) && trusted {
            return "Updating the menu bar…"
        }
        if tab == .layout && (layout.isSample || (modules.isOn(.menuBarHider) && trusted && layout.lastScanComplete && layout.lastRefresh != nil)) {
            return nil
        }
        return MenuBarHeadline.text(hidingOn: modules.isOn(.menuBarHider) || layout.isSample,
                             canRead: layout.isSample || trusted,
                             readOnce: layout.isSample || layout.lastRefresh != nil,
                             complete: layout.isSample || layout.lastScanComplete,
                             hiddenOwners: ((layout.lanes[.hidden] ?? []) + (layout.lanes[.alwaysHidden] ?? [])).map(\.item.ownerBundleID))
    }

    private var summary: String? {
        if inlineScan && modules.isOn(.menuBarHider) { return nil }
        guard modules.isOn(.menuBarHider) || layout.isSample else {
            return "Turn on hiding to apply the Hidden and Always Hidden placements. Panel controls and status readings work independently."
        }
        guard layout.isSample || trusted else { return "Allow Accessibility to read menu bar items." }
        if layout.busy && !layout.isSample {
            return layout.lastRefresh == nil ? "Finding icons on this Mac." : "Your layout stays in view until the update finishes."
        }
        guard layout.isSample || layout.lastRefresh != nil else { return "Waiting for the first menu bar scan." }
        guard layout.isSample || layout.lastScanComplete else {
            return layout.scanNotice ?? "Some icons may be missing. Read Icons Again retries the scan."
        }
        if tab == .layout { return nil }
        let lanes = layout.lanes
        let hidden = (lanes[.hidden] ?? []).count, always = (lanes[.alwaysHidden] ?? []).count
        return MenuBarHeadline.revealHint(hidden: hidden, always: always)
    }
}

/// Preview flags for the isolated renderer: `--aom-preview-menubar-tab <pane>`
/// and `--aom-preview-menubar-setup`.
enum MenuBarPreviewFlags {
    static var tab: String? {
        guard PresetManager.isUIPreview else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--aom-preview-menubar-tab"), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    static var setup: Bool { PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-menubar-setup") }
}

/// Common entry point for status-item context menus and other in-app controls.
@MainActor
enum MenuBarNavigation {
    /// The Menu Bar page; `setup` opens its Setup guide on top.
    static func open(setup: Bool = false, tab: MenuBarSettingsTab? = nil) {
        if let tab { UserDefaults.standard.set(tab.rawValue, forKey: MenuBarSettingsTab.key) }
        AppDelegate.current?.showMainWindow(on: .menuBar)
        if setup { NotificationCenter.default.post(name: .aomMenuBarSetup, object: nil) }
    }
}

extension Notification.Name {
    static let aomMenuBarSetup = Notification.Name("AOMMenuBarOpenSetup")
}

/// 7.41 (UI/UX review M1): when the page header offers Read Icons Again.
enum MenuBarReadAgain {
    static func shows(hidingOn: Bool, isSample: Bool, canRead: Bool, onMap: Bool, lastScanComplete: Bool) -> Bool {
        guard hidingOn, !isSample, canRead else { return false }
        return !onMap || !lastScanComplete
    }
}

/// 7.16 (GPT V07): the Menu Bar page's headline, pure for the tests.
enum MenuBarHeadline {
    /// The ordinary click never reveals the Always Hidden lane.
    static func revealHint(hidden: Int, always: Int) -> String {
        switch (hidden, always) {
        case (0, 0): return "In Layout, move an icon to Hidden to keep it out of the way."
        case (_, 0): return "Click the hide arrow to reveal \(hidden) hidden icon\(hidden == 1 ? "" : "s")."
        case (0, _): return "Always Hidden: \(always). Use ⌥-click on the hide arrow or Show All."
        default: return "Click the hide arrow for \(hidden) hidden. ⌥-click or Show All also reveals \(always) always hidden."
        }
    }

    static func text(hidingOn: Bool, canRead: Bool, readOnce: Bool, complete: Bool = true, hiddenOwners: [String?]) -> String {
        guard hidingOn else { return "Menu bar hiding is off" }
        guard canRead else { return "AOM can't read the menu bar" }
        guard readOnce else { return "Reading the menu bar…" }
        guard complete else { return "Menu bar scan incomplete" }
        let apps = Set(hiddenOwners.compactMap { $0 }.filter { !$0.isEmpty }).count
        let unknown = hiddenOwners.filter { $0 == nil || $0 == "" }.count
        if unknown > 0 { return "\(apps) known app\(apps == 1 ? "" : "s") · \(unknown) unidentified hidden item\(unknown == 1 ? "" : "s")" }
        return apps == 0 ? "Nothing is hidden" : (apps == 1 ? "1 app is hidden" : "\(apps) apps are hidden")
    }
}
