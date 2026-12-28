import AOMCore
import SwiftUI

// 9.4: the rows of the helpers that live in Settings.

extension SettingsCatalog {
    static func extraItems() -> [SettingItem] { windowGrabItems() + workspaceItems() + fileItems() + appRestItems() + dockItems() + lastWindowItems() + holdToQuitItems() + agentLimitItems() + terminalItems() }

    /// The helpers' rows of a pane that is a page of its own.
    static func helperItems(on category: SettingsCategory) -> [SettingItem] { extraItems().filter { $0.category == category } }

    private static func row(_ id: String, _ category: SettingsCategory, _ group: String, _ title: String, _ subtitle: String,
                            _ keywords: [String], @ViewBuilder _ content: () -> some View) -> SettingItem {
        SettingItem(id: id, category: category, title: title, subtitle: subtitle, keywords: keywords, content: AnyView(content()), group: group,
                    stored: SettingKeys.special[id] ?? AOMExtra(rawValue: id).map { [.flag($0.key)] } ?? [])
    }

    /// The switch of a helper, with what is wrong with its access under it.
    private static func switchRow(_ extra: AOMExtra, group: String, help: String? = nil) -> SettingItem {
        guard case .settings(let category) = extra.place else { preconditionFailure("\(extra) is on a page") }
        return row(extra.rawValue, category, group, extra.title, extra.detail, extra.keywords) {
            VStack(alignment: .leading, spacing: 0) {
                AOMExtraSwitchRow(extra, help: help)
                AOMExtraAccessNotice(extra)
            }
        }
    }

    private static func toggle(_ extra: AOMExtra, _ title: String, _ detail: String, key: String, usual: Bool) -> some View {
        AOMExtraOptions(extra) {
            AOMSettingRow(title, detail: detail, indent: true) { AOMStoredSwitch(title: title, key: key, usual: usual) }
        }
    }

    private static func windowGrabItems() -> [SettingItem] {
        let group = "Drag from Anywhere", words = AOMExtra.windowGrab.keywords
        return [
            switchRow(.windowGrab, group: group, help: "While the keys are held, a drag anywhere in a window moves it, and the right button resizes from the nearest corner. Without the keys nothing changes. Snap zones take the window as they do for a title bar."),
            row("windowGrabKeys", .windows, group, "Keys to hold", "Add ⇧ to resize with the left button", words) {
                AOMExtraOptions(.windowGrab) {
                    AOMSettingRow("Keys to hold", detail: "Add ⇧ to resize with the left button", indent: true) {
                        HubChoicePicker(title: "Keys to hold", selection: aomSettingString(WindowGrab.modifiersKey, WindowGrab.Keys.controlCommand.rawValue),
                                        options: WindowGrab.Keys.allCases.map { ($0.title, $0.rawValue) })
                    }
                }
            },
            row("windowGrabResizes", .windows, group, "Resize too", "With the right button, or ⇧", words) {
                toggle(.windowGrab, "Resize too", "With the right button, or ⇧", key: WindowGrab.resizesKey, usual: true)
            },
            row("windowGrabRaises", .windows, group, "Bring the window to the front", "Off, a window behind stays behind", words) {
                toggle(.windowGrab, "Bring the window to the front", "Off, a window behind stays behind", key: WindowGrab.raisesKey, usual: true)
            },
            row("windowGrabSpared", .windows, group, "Apps left alone", "Where these keys mean something else", words) {
                AOMExtraOptions(.windowGrab) {
                    AOMExtraAppsRow("Apps left alone", empty: "No apps left alone", list: WindowGrab.spared)
                }
            },
        ]
    }

    /// 9.5
    private static func fileItems() -> [SettingItem] {
        [switchRow(.fileNames, group: "Files", help: "The names of all files are listed once, which takes under a minute, and then kept up to date while you search. The list is a file on this Mac, takes about 30 MB there and no memory otherwise. Other disks and the files of macOS itself aren’t in it. It needs Full Disk Access. Without it, and with conditions such as kind:pdf, Spotlight looks."),
         switchRow(.downloadNotice, group: "Files", help: "When a browser or another app finishes a file in Downloads. A press opens it; the second button puts it on the Drop Shelf.")]
    }

    /// 9.5
    private static func appRestItems() -> [SettingItem] {
        let group = "Apps in the Background", words = AOMExtra.appRest.keywords
        return [
            switchRow(.appRest, group: group, help: "Slowed down, an app gets what the others leave of the processor, the disk and the network. Stopped, it does nothing at all: no messages, no downloads, and a window in view stands still until you click it. Either way it is back at once when you go to it, and it isn’t touched while it plays or records sound. AOM wakes them all when it quits, and before sleep."),
            row("appRestApps", .general, group, "Apps that rest", "Browsers, chat and design apps are the usual ones", words) {
                AOMExtraOptions(.appRest) { AOMExtraAppsRow("Apps that rest", empty: "None chosen yet", list: AppRest.apps) }
            },
            row("appRestWay", .general, group, "What they do", "Stop is for apps you don’t wait for", words) {
                AOMExtraOptions(.appRest) {
                    AOMSettingRow("What they do", detail: "Stop is for apps you don’t wait for", indent: true) {
                        HubChoicePicker(title: "What they do", selection: aomSettingString(AppRest.wayKey, AppRest.Way.slow.rawValue),
                                        options: AppRest.Way.allCases.map { ($0.title, $0.rawValue) })
                    }
                }
            },
            row("appRestDelay", .general, group, "After you leave them", "How long they go on as before", words) {
                AOMExtraOptions(.appRest) {
                    AOMSettingRow("After you leave them", detail: "How long they go on as before", indent: true) {
                        HubChoicePicker(title: "After you leave them", selection: aomSettingInt(AppRest.delayKey, AppRest.usualDelay),
                                        options: AppRest.delays.map { (AppRestNowRow.words($0), $0) })
                    }
                    AppRestNowRow()
                }
            }
        ]
    }

    /// 9.5
    private static func workspaceItems() -> [SettingItem] {
        let group = "Workspaces and Monitors", words = AOMExtra.workspaces.keywords
        return [
            switchRow(.workspaces, group: group, help: "Every window belongs to the workspace it was opened in. The windows of the others wait behind a corner of the screen, so nothing slides. Turned off, and when AOM quits, all of them are back where they were. Windows in full screen or on another desktop of macOS stay out of it."),
            row("workspaceKeys", .windows, group, "Keys", "With ⇧ as well, the window in front goes there and you stay", words) {
                AOMExtraOptions(.workspaces) { WorkspaceKeysRow() }
            },
            switchRow(.windowReturn, group: group, help: "Only a window that macOS pushed to another display is moved. One you moved yourself, or that macOS put back, stays. Undo Last Window Placement takes it back. It knows the places of this session: after an app was quit, its windows open where the app wants."),
        ]
    }

    private static func dockItems() -> [SettingItem] {
        let group = "Dock Icons", hide = AOMExtra.dockHide.keywords, previews = AOMExtra.dockPreviews.keywords
        return [
            switchRow(.dockHide, group: group, help: "Only the icon of the app in front does this. Clicking another app brings it forward as always, and an app without a window opens one."),
            row("dockHideWay", .windows, group, "What the click does", "Hide the app, minimize its windows, or go to the next one", hide) {
                AOMExtraOptions(.dockHide) {
                    AOMSettingRow("What the click does", indent: true) {
                        HubChoicePicker(title: "What the click does", selection: aomSettingString(DockHide.wayKey, DockHide.Way.hide.rawValue),
                                        options: DockHide.Way.allCases.map { ($0.title, $0.rawValue) })
                    }
                }
            },
            row("dockHideSpared", .windows, group, "Not for these apps", "Their icon does what the Dock does", hide) {
                AOMExtraOptions(.dockHide) { AOMExtraAppsRow("Not for these apps", empty: "For every app", list: DockHide.spared) }
            },
            switchRow(.dockPreviews, group: group, help: "A click on a window goes to it. The buttons on it minimize or close it. The pictures need Screen Recording; without it there are names and icons."),
            row("dockPreviewsDelay", .windows, group, "Appears after", "How long the pointer rests on the icon, in seconds", previews) {
                AOMExtraOptions(.dockPreviews) {
                    HubSliderRow(icon: "timer", tint: .teal, title: "Appears after", subtitle: "How long the pointer rests on the icon, in seconds",
                                 key: DockPreviews.delayKey, fallback: DockPreviews.usualDelay, range: DockPreviews.delays, step: 0.1, percent: false)
                }
            },
            row("dockPreviewsSize", .windows, group, "Size of the previews", "Small, medium or large", previews) {
                AOMExtraOptions(.dockPreviews) {
                    AOMSettingRow("Size of the previews", indent: true) {
                        HubChoicePicker(title: "Size of the previews", selection: aomSettingString(DockPreviews.sizeKey, DockPreviews.Size.medium.rawValue),
                                        options: DockPreviews.Size.allCases.map { ($0.title, $0.rawValue) })
                    }
                }
            },
            row("dockPreviewsSkipsOne", .windows, group, "Only with two windows or more", "One window needs no choosing", previews) {
                toggle(.dockPreviews, "Only with two windows or more", "One window needs no choosing", key: DockPreviews.skipsOneKey, usual: false)
            },
            row("dockPreviewsSpared", .windows, group, "No previews for", "Apps without a preview", previews) {
                AOMExtraOptions(.dockPreviews) { AOMExtraAppsRow("No previews for", empty: "Previews for every app", list: DockPreviews.spared) }
            },
        ]
    }

    private static func lastWindowItems() -> [SettingItem] {
        let group = "Last Window", words = AOMExtra.lastWindowQuit.keywords
        return [
            switchRow(.lastWindowQuit, group: group, help: "After the red button or ⌘W. An app that plays, records, or has a window in the Dock or on another desktop stays, and so do all while a camera is on. Unsaved work is asked about as always."),
            row("lastWindowApps", .windows, group, "Apps", "Which apps quit with their last window", words) { AOMLastWindowAppsRows() },
            row("lastWindowMenuBar", .windows, group, "Leave menu bar apps running", "Apps without a Dock icon", words) {
                toggle(.lastWindowQuit, "Leave menu bar apps running", "Apps without a Dock icon", key: LastWindowQuit.menuBarKey, usual: true)
            },
        ]
    }

    private static func agentLimitItems() -> [SettingItem] {
        let group = "Agent Limits", words = AOMExtra.agentLimits.keywords
        return [
            switchRow(.agentLimits, group: group, help: "AOM checks available commands and local usage records. The ring shows the most used limit. A broken outline means a reading is unavailable or old. Hover for details. To update Claude after replies, connect the desktop app below. AOM reads no password or token."),
            row("agentLimitsNow", .ai, group, "Used so far", "Each limit, when it begins anew, and when it runs out at this pace", words) {
                AOMExtraOptions(.agentLimits) { AgentLimitsRows() }
            },
            row("agentLimitsClaudeApp", .ai, group, "Claude’s desktop app", "Tells the percentages while you work in the app", words + ["claude desktop", "extension", "connect", "클로드 앱", "연결"]) {
                AOMExtraOptions(.agentLimits) { ClaudeAppRow() }
            },
            row("agentLimitsStatusLine", .ai, group, "Claude Code’s status line", "Tells the percentages while you work in Terminal", words + ["statusline", "상태 줄"]) {
                AOMExtraOptions(.agentLimits) { AgentStatusLineRow() }
            },
            row("agentLimitsAlerts", .ai, group, "Say when little is left", "At 70% and 90%, at the limit, and when it begins anew", words) {
                toggle(.agentLimits, "Say when little is left", "At 70% and 90%, at the limit, and when it begins anew", key: AgentLimitsMonitor.alertsKey, usual: true)
            },
        ]
    }

    private static func terminalItems() -> [SettingItem] {
        [row("terminalCommand", .ai, "Terminal", "The aom command", "aom read prints a Hangul document as Markdown", AOMExtra.hangulDocuments.keywords + ["cli", "terminal", "alias", "명령", "터미널"]) {
            AOMTerminalCommandRow()
        }]
    }

    private static func holdToQuitItems() -> [SettingItem] {
        let group = "Quitting Apps", words = AOMExtra.holdToQuit.keywords
        return [
            switchRow(.holdToQuit, group: group, help: "Only in the apps chosen here. Quitting from the app’s menu always works. Chrome has a warning of its own (Warn Before Quitting in its menu): use one of the two."),
            row("holdToQuitApps", .automation, group, "Apps", "Where ⌘Q is held back", words) {
                AOMExtraOptions(.holdToQuit) {
                    AOMExtraAppsRow("Apps", empty: "Choose an app to begin", list: HoldToQuit.apps)
                }
            },
            row("holdToQuitWay", .automation, group, "To quit", "Hold the keys, or press them twice", words) {
                AOMExtraOptions(.holdToQuit) {
                    AOMSettingRow("To quit", indent: true) {
                        HubChoicePicker(title: "To quit", selection: aomSettingString(HoldToQuit.wayKey, HoldToQuit.Way.hold.rawValue),
                                        options: HoldToQuit.Way.allCases.map { ($0.title, $0.rawValue) })
                    }
                }
            },
            row("holdToQuitSeconds", .automation, group, "Time", "How long to hold, or between the two presses", words) {
                AOMExtraOptions(.holdToQuit) {
                    HubSliderRow(icon: "timer", tint: .teal, title: "Time", subtitle: "How long to hold, or between the two presses",
                                 key: HoldToQuit.secondsKey, fallback: HoldToQuit.usualSeconds, range: HoldToQuit.seconds, step: 0.1, percent: false)
                }
            },
            row("holdToQuitCloses", .automation, group, "The same for ⌘W", "A window or tab closes only when it is meant", words) {
                toggle(.holdToQuit, "The same for ⌘W", "A window or tab closes only when it is meant", key: HoldToQuit.closesKey, usual: false)
            },
        ]
    }
}

/// A switch for one stored setting, drawn again when it changes anywhere.
struct AOMStoredSwitch: View {
    let title: String
    let key: String
    let usual: Bool
    @AppStorage private var isOn: Bool

    init(title: String, key: String, usual: Bool) {
        (self.title, self.key, self.usual) = (title, key, usual)
        _isOn = AppStorage(wrappedValue: usual, key)
    }

    var body: some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: {
            isOn = $0
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        }))
        .labelsHidden()
        .toggleStyle(AOMRowSwitchStyle())
        .accessibilityLabel(title)
    }
}

/// The same as a row or a module of its own.
struct AOMStoredToggleRow: View {
    let title: String
    let detail: String?
    let symbol: String
    @AppStorage private var isOn: Bool

    init(_ title: String, detail: String? = nil, symbol: String, key: String, usual: Bool) {
        (self.title, self.detail, self.symbol) = (title, detail, symbol)
        _isOn = AppStorage(wrappedValue: usual, key)
    }

    var body: some View {
        AOMToggleRow(title, detail: detail, symbol: symbol, isOn: Binding(get: { isOn }, set: {
            isOn = $0
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        }))
    }
}

/// The apps chosen, or every app but those left alone.
private struct AOMLastWindowAppsRows: View {
    @AppStorage(LastWindowQuit.everyKey) private var every = false

    var body: some View {
        AOMExtraOptions(.lastWindowQuit) {
            AOMSettingRow("Apps", indent: true) {
                AOMSegmented("Apps", selection: Binding(get: { every }, set: {
                    every = $0
                    NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
                })) {
                    Text("Chosen").tag(false)
                    Text("All but…").tag(true)
                }
                .labelsHidden()
                .fixedSize()
            }
            if every {
                AOMExtraAppsRow("Left alone", empty: "Every app with a Dock icon, but not Finder", list: LastWindowQuit.spared)
            } else {
                AOMExtraAppsRow("Chosen apps", empty: "Choose an app to begin", list: LastWindowQuit.apps)
            }
        }
    }
}
