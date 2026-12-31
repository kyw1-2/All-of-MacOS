import AOMCore
import AppKit
import SwiftUI

// 9.4: the rows of the helpers in `AOMExtra`, the same wherever they stand.

/// A helper's own switch.
struct AOMExtraSwitchRow: View {
    let extra: AOMExtra
    var help: String?
    @AppStorage private var isOn: Bool
    @Environment(\.aomModules) private var modules

    /// 9.16: the rows beside it in Settings have no picture, so their titles
    /// stand on one line.
    private var symbol: String? {
        if case .settings = extra.words.place, !modules { return nil }
        return extra.symbol
    }

    init(_ extra: AOMExtra, help: String? = nil) {
        self.extra = extra
        self.help = help
        _isOn = AppStorage(wrappedValue: false, extra.key)
    }

    var body: some View {
        AOMToggleRow(extra.title, detail: extra.detail, symbol: symbol, help: help,
                     isOn: Binding(get: { isOn }, set: { new in
                         if new, extra == .builtInDisplay { BuiltInDisplayOff.shared.chosen() }
                         AOMExtras.shared.set(extra, on: new)
                     }))
    }
}

/// What belongs to a helper: dimmed while it is off.
struct AOMExtraOptions<Content: View>: View {
    @ViewBuilder var content: Content
    @AppStorage private var isOn: Bool
    @Environment(\.aomModules) private var modules

    init(_ extra: AOMExtra, @ViewBuilder content: () -> Content) {
        self.content = content()
        _isOn = AppStorage(wrappedValue: false, extra.key)
    }

    var body: some View {
        if modules {
            content.aomDependentRows(enabled: isOn)
        } else {
            VStack(alignment: .leading, spacing: 0) { content }.aomDependentRows(enabled: isOn)
        }
    }
}

/// The apps of an `AOMAppList`.
struct AOMExtraAppsRow: View {
    let title: String
    let empty: String
    let list: AOMAppList
    @State private var ids: [String] = []
    @Environment(\.aomModules) private var modules

    init(_ title: String, empty: String, list: AOMAppList) {
        (self.title, self.empty, self.list) = (title, empty, list)
        _ids = State(initialValue: list.ids())
    }

    var body: some View {
        AOMAppsField(title, empty: empty, bundleIDs: Binding(get: { ids }, set: {
            ids = $0
            UserDefaults.standard.set($0, forKey: list.key)
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        }))
        // In line with the other options of its helper.
        .padding(.leading, AOMSpace.x5)
        .padding(.trailing, modules ? AOMSpace.x4 : 0)
        .padding(.vertical, modules ? AOMSpace.x3 : 0)
        .modifier(AOMAppsGround(shown: modules))
        .aomRowInset()
        .onReceive(NotificationCenter.default.publisher(for: .aomSettingChanged)) { _ in
            let now = list.ids()
            if now != ids { ids = now }
        }
    }
}

private struct AOMAppsGround: ViewModifier {
    let shown: Bool
    func body(content: Content) -> some View { if shown { content.aomModuleGround() } else { content } }
}

/// Said under a helper that is on and can't hear keys or clicks, and why.
struct AOMExtraAccessNotice: View {
    let extras: [AOMExtra]
    @State private var reach = AOMAccessibilityReach.all
    @State private var needed = false

    init(_ extras: AOMExtra...) { self.extras = extras }

    var body: some View {
        Group {
            if needed, reach != .all {
                AOMAccessibilityNotice(reach: reach).aomRowInset()
            }
        }
        .onAppear { look() }
        .onReceive(NotificationCenter.default.publisher(for: .aomSettingChanged)) { _ in look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() {
        let on = extras.contains { AOMExtras.isOn($0) }
        if on != needed { needed = on }
        guard on, !PresetManager.isUIPreview else { return }
        let now = AOMAccessibilityReach.now()
        if now != reach { reach = now }
    }
}

/// The three states of the access, in words, with the way out.
struct AOMAccessibilityNotice: View {
    let reach: AOMAccessibilityReach

    static func words(_ reach: AOMAccessibilityReach, name: String = AOMAccessibilityReach.settingsName) -> (title: String, detail: String) {
        reach == .some
            ? ("AOM may control only some apps",
               "Keys and clicks don’t reach it then. Turn on “Control Your Entire Mac and All Apps” for All of MacOS in \(name). If the switch isn’t there, remove All of MacOS from the list and add it again.")
            : ("This needs Accessibility", "Allow All of MacOS in System Settings › Privacy & Security › \(name).")
    }

    var body: some View {
        let words = Self.words(reach)
        AOMNotice(.warning, words.title, detail: words.detail) {
            Button("Open Settings") {
                if AOMAccessibilityReach.isDivided { AOMAccessibilityReach.ask() }
                _ = AOMPermission.accessibility.openSettings()
            }
        }
    }
}

extension AOMExtra {
    /// Shows where its switch is.
    @MainActor func open() {
        switch place {
        case .settings(let category): AOMSettingsLink.open("\(category.rawValue)#\(rawValue)")
        case .page(let tab):
            if tab == .audio { UserDefaults.standard.set(true, forKey: "AOMAudioDevicesShown") }
            AppDelegate.current?.showMainWindow(on: tab)
        }
    }

    /// One switch isn't all of it: an app or a server is chosen first, or it is
    /// worth reading what it does before it does it.
    var needsSetup: Bool { [.builtInDisplay, .lidAwake, .finderMenu, .agentLimits].contains(self) }

    /// For "Ready to Turn On".
    @MainActor static func dormant(in defaults: UserDefaults = .standard) -> [DormantFeature] {
        built.filter(\.hasSwitch).map { extra in
            let isOn = AOMExtras.isOn(extra, in: defaults)
            return DormantFeature(id: "X.\(extra.rawValue)", title: extra.title, symbol: extra.symbol, state: isOn ? "On" : "Off",
                                  why: extra.detail, place: extra.path, isOn: isOn, kind: extra.needsSetup ? .open : .turnOn) {
                if extra.needsSetup { extra.open() } else { AOMExtras.shared.set(extra, on: true) }
            }
        }
    }
}

/// 9.5: which keys go to a workspace, and how many another app has.
struct WorkspaceKeysRow: View {
    @ObservedObject private var workspaces = Workspaces.shared

    var body: some View {
        AOMSettingRow("Keys", detail: workspaces.refusedKeys > 0 ? "\(workspaces.refusedKeys) of 18 belong to another app; choose others" : "With ⇧ as well, the window in front goes there and you stay",
                      indent: true) {
            HubChoicePicker(title: "Keys", selection: aomSettingString(Workspaces.keysKey, Workspaces.Keys.controlOption.rawValue),
                            options: Workspaces.Keys.allCases.map { ($0.title, $0.rawValue) })
        }
    }
}
