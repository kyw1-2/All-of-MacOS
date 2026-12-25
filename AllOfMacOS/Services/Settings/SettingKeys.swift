import AOMCore
import Foundation

/// 9.4 (U12): what the rows with a view of their own keep. The plain rows
/// (`HubToggleRow`, `HubChoiceRow`, …) say it themselves.
@MainActor
enum SettingKeys {
    static let special: [String: [SettingStored]] = [
        // Appearance
        "appearance": [.text("AOMAppearance", "system", [("System", "system"), ("Light", "light"), ("Dark", "dark")])],
        "theme": [.init(key: AOMTheme.defaultsKey, isUsual: { object in
            (object as? Data).flatMap { try? JSONDecoder().decode(AOMTheme.self, from: $0) } == .standard
        })],
        "accentColor": [.text(AppState.accentKey, AccentColorChoice.blue.rawValue, AccentColorChoice.allCases.map { ($0.rawValue.capitalized, $0.rawValue) })],
        "translucentWindow": [.flag(AOMTranslucency.defaultsKey, AOMTranslucency.defaultOn)],
        "translucentLevel": [.any(AOMTranslucency.levelKey)],
        // General
        "launcherTheme": [.text(AOMLauncherAppearance.themeKey, AOMLauncherTheme.named(nil).id, AOMLauncherTheme.all.map { ($0.name, $0.id) })],
        "modules": [.any(AOMModuleSwitches.key)],
        "contexts": [.any("AOMContextManual")],
        "windowDim": [.flag(WindowDimmer.enabledKey), .number(WindowDimmer.intensityKey, WindowDimmer.defaultIntensity, percent: true),
                      .any(WindowDimmer.excludedKey)],
        "presenter": [.number(PresenterOverlay.fadeKey, 0, decimals: 1), .number(PresenterOverlay.spotlightRadiusKey, 140), .flag(PresenterOverlay.dimOthersKey),
                      .flag(PresenterOverlay.keysTooKey), .flag(KeystrokeOverlay.shortcutsOnlyKey)],
        "scratchpad": [.flag(ScratchpadController.edgeKey), .flag(ScratchpadController.keepOpenKey)],
        "soundOutputOrder": [.flag(EverydaySettings.soundOrderKey), .any("AOMSoundOutputOrderList")],
        "connectionAlerts": [.flag(ConnectionMap.watchKey), .flag(BluetoothBatteries.hudKey), .flag(BluetoothBatteries.lowKey)],
        "finderPictures": [.flag(EverydaySettings.finderPicturesKey)],
        "wholeFileNames": [.flag(EverydaySettings.wholeNamesKey)],
        "appRestApps": [.any(AppRest.apps.key)],
        "appRestWay": [.text(AppRest.wayKey, AppRest.Way.slow.rawValue, AppRest.Way.allCases.map { ($0.title, $0.rawValue) })],
        "appRestDelay": [.number(AppRest.delayKey, Double(AppRest.usualDelay))],
        // Menu Bar
        "showMenuBarIcon": [.flag("showMenuBarIcon", true), .text(AOMMenuBarStatus.pinnedKey, AOMMenuBarStatus.Pinned.none.rawValue), .flag(MenuBarWeather.combinedKey)],
        "menuBarBackground": [.flag(MenuBarBackdrop.enabledKey, true), .text(MenuBarBackdrop.strengthKey, "medium")],
        "panelCalendar": [.flag(PanelCalendar.enabledKey), .any(PanelCalendar.clocksKey)],
        "sensors": [.text(SensorHistory.menuKey, SensorMenuMetric.off.rawValue), .flag(SensorHistory.alertsKey),
                    .number(SensorHistory.thresholdKey, 95), .number(SensorHistory.durationKey, 300)],
        // Windows
        "stashWindows": [.flag(EverydaySettings.stashesKey)],
        "reopenClosed": [.flag(EverydaySettings.reopensKey)],
        "windowGrabKeys": [.text(WindowGrab.modifiersKey, WindowGrab.Keys.controlCommand.rawValue, WindowGrab.Keys.allCases.map { ($0.title, $0.rawValue) })],
        "windowGrabResizes": [.flag(WindowGrab.resizesKey, true)],
        "windowGrabRaises": [.flag(WindowGrab.raisesKey, true)],
        "windowGrabSpared": [.any(WindowGrab.spared.key)],
        "workspaceKeys": [.text(Workspaces.keysKey, Workspaces.Keys.controlOption.rawValue, Workspaces.Keys.allCases.map { ($0.title, $0.rawValue) })],
        "dockHideWay": [.text(DockHide.wayKey, DockHide.Way.hide.rawValue)],
        "dockHideSpared": [.any(DockHide.spared.key)],
        "dockPreviewsDelay": [.number(DockPreviews.delayKey, DockPreviews.usualDelay, decimals: 1)],
        "dockPreviewsSize": [.text(DockPreviews.sizeKey, DockPreviews.Size.medium.rawValue)],
        "dockPreviewsSkipsOne": [.flag(DockPreviews.skipsOneKey)],
        "dockPreviewsSpared": [.any(DockPreviews.spared.key)],
        "lastWindowApps": [.any(LastWindowQuit.everyKey), .any(LastWindowQuit.apps.key), .any(LastWindowQuit.spared.key)],
        "lastWindowMenuBar": [.flag(LastWindowQuit.menuBarKey, true)],
        // Typing & Input
        "dictation": [.flag(DictationSettings.cleanupKey), .flag(DictationSettings.historyKey), .text(DictationSettings.languageKey, "auto"),
                      .any(DictationSettings.shortcutKey), .any(DictationSettings.vocabularyKey), .any(DictationSettings.appStylesKey)],
        "inputSourcesAtOnce": [.flag(QuickInputSwitchSettings.enabledKey), .any(QuickInputSwitchSettings.sourceKey), .any(QuickInputSwitchSettings.holdKey)],
        "appKeys": [.flag(AppKeysSettings.enabledKey), .text("AOMAppKeysModifier", AppKeysModifier.rightCommand.rawValue,
                                                            AppKeysModifier.allCases.map { ($0.title, $0.rawValue) }),
                    .flag("AOMAppKeysByName", true), .any("AOMAppKeysFixed")],
        "inputSourcesSwitch": [.flag(AppInputSourcesSettings.enabledKey)],
        "inputSourcesBadge": [.flag(InputSourceBadgeSettings.enabledKey), .text(InputSourceBadgeSettings.positionKey, InputSourceBadgePosition.caret.rawValue)],
        "inputSourcesRules": [.any(AppInputSourcesSettings.rulesKey)],
        "inputSourcesRemember": [.any(AppInputSourcesSettings.rememberKey)],
        "inputSourcesFallback": [.any(AppInputSourcesSettings.fallbackKey)],
        "typingAutoFix": [.flag(TypingAutoFix.defaultsKey)],
        // Capture and Clipboard
        "captureUpload": [.any(ShareUpload.captureDestinationKey)],
        "compressClipboard": [.flag(ShareUpload.clipboardEnabledKey), .text(ShareUpload.imageFormatKey, CompressionEngine.ImageFormat.heic.rawValue)],
        "clipboardCompact": [.flag("AOMClipboardCompact")],
        "clipboardCapture": [.flag("AOMClipboardShowInScreenCapture", true)],
        "clipboardPreviews": [.flag("AOMClipboardNetworkPreviews")],
        "clipboardLinkCards": [.flag(ClipboardPreferences.linkCardsKey)],
        "clipboardQuickModifier": [.text("AOMClipboardQuickModifier", "command", [("⌘ Command", "command"), ("⌥ Option", "option"), ("⌃ Control", "control")])],
        "clipboardPlainModifier": [.text("AOMClipboardPlainModifier", "shift", [("⇧ Shift", "shift"), ("⌥ Option", "option"), ("⌃ Control", "control")])],
        // Automation
        "hyperKey": [.flag("AOMHyperKeyEnabled"), .number("AOMHyperKeySource", 0x39), .flag("AOMHyperKeyTapEscape", true)],
        "reverseWheel": [.flag("AOMReverseMouseWheel"), .flag("AOMReverseTouchScroll"),
                         .number("AOMHorizontalScrollMode", Double(HorizontalScrollMode.matchVertical.rawValue)), .any("AOMScrollExceptions"),
                         .flag("AOMUGREENThumbWheel", true), .flag("AOMUGREENThumbWheelVolume", true), .flag("AOMUGREENThumbWheelReversed", true)],
        "buttonDrag": ButtonDrag.buttons.map { .number($0.key, 0) } + [.any(ButtonDrag.exceptionsKey)],
        "pointerEngine": [.flag("AOMLinearMouse"), .any(InputRemapSettings.pointerSpeedsKey), .flag("AOMSmoothMouseWheel"), .any("AOMSmoothScrollExceptions")],
        "mouseNavigationAssist": [.flag(MouseNavigationAssist.enabledKey, true)],
        "holdToQuitApps": [.any(HoldToQuit.apps.key)],
        "holdToQuitWay": [.text(HoldToQuit.wayKey, HoldToQuit.Way.hold.rawValue)],
        "holdToQuitSeconds": [.number(HoldToQuit.secondsKey, HoldToQuit.usualSeconds, decimals: 1)],
        "holdToQuitCloses": [.flag(HoldToQuit.closesKey)],
        // AI
        "agentLimitsAlerts": [.flag(AgentLimitsMonitor.alertsKey, true)],
    ]

    /// Rows that keep no preference, and why nothing on them can be put back.
    static let withoutValue: [String: String] = [
        "launchAtLogin": "macOS keeps it, in Login Items",
        "shortcutsUsed": "counts; each key is changed in Shortcuts",
        "launcherFavorites": "your own list, kept by a reset too",
        "moduleSettings": "links to the tools' settings",
        "linkRules": "your own list, kept by a reset too",
        "keyRemaps": "your own list, kept by a reset too",
        "captureDetail": "opens Capture Options",
        "menuBarLayout": "opens the layout in the main window", "menuBarPanel": "opens the panel's editor in the main window",
        "menuBarWeather": "opens Weather in the main window", "menuBarHotkeys": "opens Hotkeys in the main window",
        "clipboardStorage": "opens Clipboard Storage",
        "gestures": "opens the automation inputs",
        "privacySettings": "opens System Settings",
        "backups": "opens Backups",
        "tutorial": "shows the welcome",
        "reset": "resets everything",
        "version": "information", "relaunch": "an action", "hangulNotice": "information",
        "agentLimitsNow": "a reading",
        "agentLimitsClaudeApp": "files in Claude Code's folder, with a button of their own",
        "agentLimitsStatusLine": "Claude Code's own setting",
        "terminalCommand": "a line for your shell",
    ]
}
