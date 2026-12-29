import AOMCore
import SwiftUI

/// Read the existing registrations; never install another input monitor just
/// to show a preference. A mouse that sends a key is not a side-click device.
enum MouseNavigationSetup {
    /// MouseButtonMonitor reserves a physical button even for a scoped or
    /// modified trigger. Its winner and the assist's eligibility are different.
    static func clickSummary(_ triggers: [Trigger]) -> String {
        var buttons = Set<Int>()
        for trigger in triggers where trigger.isEnabled {
            switch trigger.input {
            case .mouseButton(let button): buttons.insert(Int(button.cgButtonNumber))
            case .mouse(let spec) where !spec.kind.isScroll: buttons.insert(spec.button)
            default: break
            }
        }
        switch (buttons.contains(3), buttons.contains(4)) {
        case (true, true): return "Triggers reserve both buttons. Browser choices are saved."
        case (true, false): return "A trigger reserves Back. Only Forward uses these choices."
        case (false, true): return "A trigger reserves Forward. Only Back uses these choices."
        case (false, false): return "Button 4: Back, Button 5: Forward under the pointer."
        }
    }

    /// These are configured actions, not a claim that the device is connected,
    /// that a page has history or that a navigation actually succeeded.
    static func assignment(_ matches: [Trigger]) -> String {
        guard !matches.isEmpty else { return "Unassigned" }
        let singles = matches.filter { $0.pressCount < 2 }
        guard !singles.isEmpty else { return "Double press only" }
        if singles.count < matches.count { return assignment(singles) + " (+ ×2)" }
        guard singles.count == 1 else { return "Multiple triggers" }
        let actions = singles[0].actions.filter(\.isEnabled)
        guard !actions.isEmpty else { return "No action" }
        guard actions.count == 1, let action = actions.first, action.actionType == .sendKeyStroke,
              let key = action.parameters.shortcutKeyCode,
              ShortcutMenuPress.isNavigationShortcut(key, .init(rawValue: action.parameters.shortcutModifiers ?? 0))
        else { return "Custom trigger" }
        if action.parameters.targetApplicationBundleID?.isEmpty == false { return "Fixed app" }
        return key == 33 ? "Back" : "Forward"
    }

    static func keySummary(for browser: MouseNavigationAssist.Browser, monitor: KeyboardMonitor) -> String {
        func mapping(_ keyCode: UInt16) -> String {
            let shortcut = KeyboardShortcut(keyCode: keyCode, modifiers: .control)
            return assignment(monitor.matchingShortcuts(shortcut, frontBundleID: browser.rawValue))
        }
        return "⌃←: \(mapping(123)), ⌃→: \(mapping(124))"
    }
}

struct MouseNavigationSettingsRow: View {
    @EnvironmentObject private var shell: AOMShellModel
    @ObservedObject private var suppression = TriggerSuppression.shared
    @AppStorage(MouseNavigationAssist.enabledKey) private var enabled = true
    @State private var showKeys = false
    /// What the automations do with these buttons and keys, looked at as the
    /// row appears, for Check and when a window comes to the front: they are
    /// edited in another one (9.2, re-review 15-27).
    @State private var clicks = MouseNavigationSetup.clickSummary([])
    @State private var keys: [MouseNavigationAssist.Browser: String] = [:]

    private var paused: Bool { !shell.engineOn || suppression.pause.isGloballyPaused }

    private var detail: String {
        if paused { return "Automation paused. Your choices are saved." }
        if !enabled { return "Off. Custom triggers still run separately." }
        return clicks
    }

    private func look() {
        guard let appState = AppState.current else { return }
        clicks = MouseNavigationSetup.clickSummary(appState.currentPreset.triggers)
        guard showKeys else { return }
        for browser in MouseNavigationAssist.Browser.allCases {
            keys[browser] = MouseNavigationSetup.keySummary(for: browser, monitor: appState.keyboardMonitor)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMSettingRow("Mouse Back and Forward", detail: detail, symbol: "arrow.left.arrow.right.circle",
                          showsDivider: false, onLabelTap: { enabled.toggle() }) {
                Toggle("Mouse Back and Forward", isOn: $enabled)
            }
            ForEach(MouseNavigationAssist.Browser.allCases, id: \.self) { browser in
                BrowserRow(browser: browser, pausedInApp: suppression.pause.appBundleIDs.contains(browser.rawValue))
                    .disabled(!enabled || paused)
            }
            AOMSettingRow("Buttons that send keys", detail: "UGREEN can use separate ⌃← and ⌃→ triggers.",
                          indent: true, help: "The browser menus apply only to unmodified side clicks under the pointer. Other apps keep their existing behavior. A trigger on a mouse button takes priority even if limited to one app. Buttons that send keys use keyboard triggers instead.") {
                Button(showKeys ? "Hide" : "Check") { showKeys.toggle(); look() }
                    .accessibilityLabel(showKeys ? "Hide keyboard trigger assignments" : "Check keyboard trigger assignments")
            }
            if showKeys { keyboardAssignments }
        }
        .onChange(of: enabled) { _, _ in NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
        .onAppear(perform: look)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in look() }
    }

    @ViewBuilder private var keyboardAssignments: some View {
        if !paused {
            ForEach(MouseNavigationAssist.Browser.allCases, id: \.self) { browser in
                let summary = suppression.pause.appBundleIDs.contains(browser.rawValue)
                    ? "Automation is paused in this app."
                    : keys[browser] ?? ""
                AOMSettingRow("When \(browser.name) is in front", detail: summary, indent: true) { EmptyView() }
            }
        }
        AOMSettingRow("Keyboard triggers", detail: pointerDetail, indent: true,
                      help: "This checks the current automation settings, not a live button press. A fixed app receives the shortcut instead of the window under the pointer. Without mouse key detection, a shortcut can act on the front app. Check Input Monitoring in Permissions.") {
            Button("Open Automation") {
                AOMNavigation.shared.selected = .gestures
                AppDelegate.current?.showMainWindow()
            }
        }
    }

    private var pointerDetail: String {
        if paused { return "Resume Automation to check assignments." }
        return PointerKeyOrigin.shared.isRunning
            ? "Mouse key detection is running."
            : "Mouse key detection is inactive."
    }

    private struct BrowserRow: View {
        let browser: MouseNavigationAssist.Browser
        let pausedInApp: Bool
        @AppStorage private var mode: MouseNavigationAssist.BrowserMode

        init(browser: MouseNavigationAssist.Browser, pausedInApp: Bool) {
            self.browser = browser
            self.pausedInApp = pausedInApp
            _mode = AppStorage(wrappedValue: MouseNavigationAssist.BrowserMode.native, browser.preferenceKey)
        }

        var body: some View {
            AOMSettingRow(browser.name, detail: pausedInApp ? "Paused for this app, even in the background." : nil,
                          indent: true) {
                AOMPopUp("Back and Forward in \(browser.name)", selection: $mode) {
                    Text("Native click").tag(MouseNavigationAssist.BrowserMode.native)
                    Text("Send ⌘[ / ⌘]")
                        .accessibilityLabel("Send Command Left Bracket and Command Right Bracket")
                        .tag(MouseNavigationAssist.BrowserMode.shortcuts)
                }
                .accessibilityLabel("Back and Forward in \(browser.name)")
                .help("If clicks do nothing but ⌘[ and ⌘] work, choose Send.")
            }
            .onChange(of: mode) { _, _ in NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
        }
    }
}

private extension MouseNavigationAssist.Browser {
    var name: String { self == .chrome ? "Chrome" : "Safari" }
}
