import AOMCore
import AppKit
import ApplicationServices
import SwiftUI

/// The Menu Bar page's panes, in Bartender 7's sidebar order.
enum MenuBarSettingsTab: String, CaseIterable, Identifiable {
    case general, layout, items, bar, hotkeys, advanced, weather, aomMenu
    static let key = "AOMMenuBarSettingsTab"
    static let quickPanes: [Self] = [.layout, .items, .aomMenu, .hotkeys, .general]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "General"
        case .layout: return "Menu Bar Items"
        case .items: return "Item Settings"
        case .bar: return "Bar"
        case .hotkeys: return "Hotkeys"
        case .advanced: return "Advanced"
        case .weather: return "Weather"
        case .aomMenu: return "AOM Menu"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .layout: return "menubar.rectangle"
        case .items: return "list.bullet.rectangle"
        case .bar: return "menubar.dock.rectangle"
        case .hotkeys: return "keyboard"
        case .advanced: return "slider.horizontal.3"
        case .weather: return "cloud.sun"
        case .aomMenu: return "slider.horizontal.below.rectangle"
        }
    }
}

/// 7.34 (docs/AOM-7.33-Redesign-Spec-KO.md §13, Bartender, Ice): the Menu Bar
/// page is the menu bar's map — the real order across the full width, the
/// three sections under it, and the selected icon's moves beside them. The
/// other panes (General, Item Settings, Bar, Hotkeys, Advanced, Weather, AOM
/// Menu) open from the Settings menu and return with ‹ Menu Bar Layout.
struct MenuBarControlPage: View {
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @ObservedObject private var layout = MenuBarLayoutModel.shared
    @AppStorage(MenuBarSettingsTab.key) private var tabRaw = MenuBarSettingsTab.layout.rawValue
    @State private var setup = false
    /// 7.18: the first visit shows a banner, not a sheet over the page.
    @AppStorage(MenuBarPrefs.setupKey) private var setupDone = false
    @State private var bannerDismissed = false

    private var tab: MenuBarSettingsTab { MenuBarSettingsTab(rawValue: tabRaw) ?? .layout }

    @ViewBuilder
    private var pane: some View {
        switch tab {
        case .general: MenuBarGeneralPane()
        case .layout:
            AOMSection(padding: 16) { MenuBarLayoutEditor() }
        case .items:
            AOMSection("Menu Bar Items", detail: "What each app's icons do", padding: 14) { MenuBarItemSettingsList() }
        case .bar: MenuBarBarPane()
        case .hotkeys: MenuBarHotkeysPane()
        case .advanced: MenuBarAdvancedPane()
        case .weather: MenuBarWeatherPane()
        case .aomMenu: MenuBarAOMMenuPane()
        }
    }

    var body: some View {
        AOMPage {
            // 7.15 (M01): a state, not the page's name again.
            AOMPageHeader(headline, subtitle: summary, active: modules.isOn(.menuBarHider) || layout.isSample) {
                if showsReadAgain { readAgainButton }
                Button { setup = true } label: { Label("Setup Guide", systemImage: "questionmark.circle") }
                    .controlSize(.small)
            }
            if !setupDone && !bannerDismissed && !PresetManager.isUIPreview {
                AOMNotice(.info, "Set up the menu bar", detail: "A short guide shows Shown, Hidden and Always Hidden and how to move icons.") {
                    Button("Set Up…") { setup = true }.controlSize(.small)
                    AOMIconButton("xmark", label: "Not Now") { bannerDismissed = true }
                }
            }
            HStack(spacing: AOMSpace.x2) {
                AOMScopeBar(items: MenuBarSettingsTab.quickPanes.map {
                    AOMScopeItem(id: $0.rawValue, title: $0 == .layout ? "Layout" : $0.title, symbol: $0.symbol)
                }, selection: $tabRaw, accessibilityLabel: "Menu bar section")
                settingsMenu
                if tab != .layout {
                    Button { tabRaw = MenuBarSettingsTab.layout.rawValue } label: {
                        Label("Menu Bar Layout", systemImage: "chevron.left")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    .help("Return to Layout (Esc)")
                }
            }
            pane
        }
        .aomPage("Menu Bar")
        .sheet(isPresented: $setup) { MenuBarSetupGuide { setup = false } }
        .onReceive(NotificationCenter.default.publisher(for: .aomMenuBarSetup)) { _ in setup = true }
        .onAppear {
            if let raw = MenuBarPreviewFlags.tab { tabRaw = raw }
            if MenuBarPreviewFlags.setup { setup = true }
        }
        .aomPageLifecycle(minimumInterval: 20, onActivate: {
            if AXIsProcessTrusted() { layout.refresh(quietly: true) }
        })
    }

    /// 7.41 (UI/UX review M1): General asked for a refresh to check every item
    /// while Refresh lived only on the map. The retry now sits beside the
    /// sentence that asks for it: on every pane but the map (which has its
    /// own), and on the map too while the last scan is incomplete. The
    /// layout and the selection stay as they are while it reads.
    private var showsReadAgain: Bool {
        MenuBarReadAgain.shows(hidingOn: modules.isOn(.menuBarHider), isSample: layout.isSample,
                               canRead: AXIsProcessTrusted(), onMap: tab == .layout,
                               lastScanComplete: layout.lastScanComplete)
    }

    private var readAgainButton: some View {
        Button { layout.refresh() } label: {
            if layout.busy {
                Label("Reading…", systemImage: "arrow.clockwise")
            } else {
                Label("Read Icons Again", systemImage: "arrow.clockwise")
            }
        }
        .controlSize(.small)
        .disabled(layout.busy)
        .help("Retries reading menu bar icons without moving them")
    }

    /// The panes that are not the map, each back at its own destination.
    private var settingsMenu: some View {
        Menu {
            ForEach(MenuBarSettingsTab.allCases.filter { $0 != .layout }) { pane in
                Button { tabRaw = pane.rawValue } label: { Label(pane.title, systemImage: pane.symbol) }
            }
        } label: {
            if MenuBarSettingsTab.quickPanes.contains(tab) {
                Label("Settings", systemImage: "gearshape")
            } else {
                Label(tab.title, systemImage: tab.symbol)
            }
        }
        .fixedSize()
        .controlSize(.small)
        .help("General, item settings, the Bar, hotkeys, weather and AOM's menu")
    }

    /// One line under the title: is hiding on, and how many apps are where.
    /// 7.16 (GPT V07): off, no Accessibility, not read yet and "nothing
    /// hidden" are different states; apps are counted once across lanes and
    /// items without an owner aren't counted as an app.
    private var headline: String {
        MenuBarHeadline.text(hidingOn: modules.isOn(.menuBarHider) || layout.isSample,
                             canRead: layout.isSample || AXIsProcessTrusted(),
                             readOnce: layout.isSample || layout.lastRefresh != nil,
                             complete: layout.isSample || layout.lastScanComplete,
                             hiddenOwners: ((layout.lanes[.hidden] ?? []) + (layout.lanes[.alwaysHidden] ?? [])).map(\.item.ownerBundleID))
    }

    private var summary: String {
        guard modules.isOn(.menuBarHider) || layout.isSample else { return "Hiding is off. Turn it on in General, or follow the Setup Guide." }
        guard layout.isSample || AXIsProcessTrusted() else { return "Allow Accessibility to read menu bar items." }
        guard layout.isSample || layout.lastRefresh != nil else { return "Waiting for the first menu bar scan." }
        guard layout.isSample || layout.lastScanComplete else {
            return layout.scanNotice ?? "Some icons may be missing. Read Icons Again retries the scan."
        }
        let lanes = layout.lanes
        let hidden = (lanes[.hidden] ?? []).count, always = (lanes[.alwaysHidden] ?? []).count
        if hidden + always == 0 { return "Nothing was hidden in the last scan. Drag icons to Hidden in Menu Bar Items." }
        return "\(hidden) item\(hidden == 1 ? "" : "s") hidden and \(always) always hidden. Click ❮ in the menu bar to show them."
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
        AppDelegate.current?.appState?.selectedMainTab = .menuBar
        AppDelegate.current?.showMainWindow()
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
