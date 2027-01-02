import AOMCore
import Foundation

/// What Settings › Data & Backup › Reset Preferences clears and what it keeps (3.3.3
/// re-audit N333-07, B05). Until 3.3.3 the reset removed nine fixed keys, so
/// the title-bar snap, the Dock and menu-bar gestures and most capture,
/// recording, clipboard and audio choices survived it.
///
/// The rule is the key's prefix: every key that starts with "AOM" or "aom."
/// (and the two older settings without one) is a preference and goes back to
/// its default, unless it is kept below with its reason. A setting added later
/// is therefore reset without being listed here; only something a reset must
/// keep has to be added. Kept: what the user made, the limits that decide how
/// much clipboard and capture history stays (a default could delete items),
/// access and exclusions decided on purpose, whether AOM is paused, runtime
/// and recovery state, usage history, one-time markers and the backup store's
/// own options. Automations, presets, the clipboard history and pinboards,
/// captures and recordings live in files, which a reset never touches.
///
/// Separate from the backup list (`PresetManager`): a backup carries the
/// user's choices to another Mac, a reset brings this one back to its
/// defaults.
enum PreferenceResetRegistry {
    /// Preferences older than the "AOM" prefix. The login item itself is a
    /// macOS setting (`SMAppService`) and stays as it is.
    static let unprefixedPreferenceKeys: Set<String> = ["showMenuBarIcon", "launchAtLogin"]

    /// AOM keys a reset keeps, and why.
    static let preservedKeys: [String: String] = {
        let consent = "decided on purpose, never by a reset"
        let made = "made by the user"
        let history = "usage history"
        let runtime = "runtime state, not a preference"
        let once = "shown or run once"
        let backupStore = "the backup store's own option"
        let pairs: [(String, String)] = [
            ("AOMExtra.dockPreviews", "retired switch, kept for rollback"),
            ("AOMExtra.dockHide", "retired switch, kept for rollback"),
            ("AOMExtra.lastWindowQuit", "retired switch, kept for rollback"),
            ("AOMExtra.holdToQuit", "retired switch, kept for rollback"),
            ("AOMExtra.musicGuard", "retired switch, kept for rollback"),
            ("AOMExtra.serverWatch", "retired switch, kept for rollback"),
            (AutomationGate.masterSwitchKey, "whether AOM is paused: a reset never pauses or resumes AOM"),
            ("AOMMCPEnabled", "\(consent) (AI tool access)"),
            ("AOMMCPTools", "\(consent) (AI tool access)"),
            ("AOMIntelligentClipboardEnabled", "\(consent) (reads clipboard content)"),
            ("AOMIntelligentClipboardReadsScreen", "\(consent) (reads the screen)"),
            ("AOMAudioAirPlaySafetyReason", "\(runtime) (the last native AirPlay fallback explanation; no reset should re-enable supplemental HAL processing)"),
            // How much history stays: a default would delete older items or
            // record apps the user excluded.
            ("AOMClipboardSettings.v1", "clipboard history limits and the apps it never records"),
            ("AOMCaptureHistoryCapacity", "how many captures the history keeps"),
            (CaptureSettings.PreferenceKey.historyRetentionDays, "how long the capture history keeps captures"),
            ("AOMWindowLayoutsV1", "\(made) (saved window layouts)"),
            (WindowManager.unreadLayoutsKey, "\(made) (window layouts that couldn't be read)"),
            (SmartPinboardRuleStore.defaultsKey, "\(made) (pinboards' Smart Rules)"),
            (CopyRuleStore.defaultsKey, "\(made) (Copy Rules)"),
            (MenuBarSceneMonitor.defaultsKey, "\(made) (rules that switch menu bar presets)"),
            ("AOMFloatingMenusV1", "\(made) (floating menus)"),
            ("AOMWorkflowVariables", "\(made) (automation variables)"),
            ("AOMActionFavorites.v1", "\(made) (favorite actions)"),
            ("AOMKeyRemaps", "\(made) (key remapping rules)"),
            ("AOMAudioFavorites", "\(made) (favorites in the audio mixer)"),
            ("AOMAudioUserApps", "\(made) (apps added to the audio mixer)"),
            (AudioDeviceEQ.presetsKey, "\(made) (EQ curves saved or imported)"),
            ("AOMAnnotationStylePresets", "\(made) (annotation styles)"),
            ("AOMAnnotationBackgroundPresets", "\(made) (annotation backgrounds)"),
            ("AOMAnnotationMyColors", "\(made) (annotation colors)"),
            (TextCaptureSettings.Key.customWords, "\(made) (words taught to text recognition)"),
            // 9.3.1: nothing had been added here since 3.4, so a reset took the
            // folder backups, servers, favorites, link rules and names made
            // since with it, while its question said that what one made stays.
            ("AOMBackupSets", "\(made) (folder backups)"),
            ("AOMRemoteConnections", "\(made) (servers in Files)"),
            ("AOMFilesWorkspaces", "\(made) (saved pairs of folders)"),
            ("AOMFilesFavorites", "\(made) (favorite folders)"),
            ("AOMSystemToolsFavorites", "\(made) (favorite system tools)"),
            ("AOMSidebarFavorites", "\(made) (favorite pages)"),
            ("AOMMenuShelfPinnedItems", "\(made) (menu bar items kept in the shelf)"),
            ("AOMLauncherFavorites.v1", "\(made) (favorites in the launcher)"),
            ("AOMLauncherFolderFavorites.v1", "\(made) (favorite folders in the launcher)"),
            ("AOMLauncherAliases.v1", "\(made) (the launcher's aliases)"),
            (AOMQuickKeys.storageKey, "\(made) (the launcher's Quick Keys)"),
            ("AOMLauncherSavedSearches", "\(made) (saved searches)"),
            (PaletteLinkRouterSettings.storageKey, "\(made) (link rules)"),
            ("AOMColorShelf", "\(made) (picked colors)"),
            (AOMDesktopNames.key, "\(made) (names of desktops)"),
            (AOMDesktopNames.ownKey, "\(made) (names of desktops)"),
            (PanelCalendar.clocksKey, "\(made) (world clocks)"),
            (DDayPin.storageKey, "\(made) (D-days)"),
            (AOMMenuBarAliasStore.key, "\(made) (names and symbols given to menu bar items)"),
            (MenuBarPresets.listKey, "\(made) (menu bar presets)"),
            (DictationSettings.vocabularyKey, "\(made) (words taught to dictation)"),
            // 9.6.2: a reset took the projects with their rates, and what is never recorded.
            (TimeTracker.Key.projects, "\(made) (projects in Time Tracking)"),
            (TimeTracker.Key.categories, "\(made) (which apps are work in Time Tracking)"),
            (TimeTracker.Key.excluded, "\(consent) (the apps Time Tracking leaves out)"),
            (TimeTracker.Key.titles, "\(consent) (whether Time Tracking keeps window titles)"),
            ("AOMAICustomInstructions", "\(made) (instructions for Ask AI)"),
            (CleanupIgnoreList.defaultsKey, "what Free Up Space never lists"),
            (AOMAIRecordsMode.key, "\(consent) (what a question may read of this Mac)"),
            ("AOMQuickTimers", "timers that still have to ring"),
            (SystemTriggerMonitor.seenKey, "when a daily or weekly automation last ran"),
            ("AOMMatchBrightness.curves", "\(made) (how the displays' brightness was matched)"),
            ("AOMBuiltInDisplay.owed", "whether the built-in display has to be turned on again"),
            ("AOMDuckMusic.owed", "the volume to give back to the music"),
            ("AOMStashedWindows", "windows at the edge that have to come back"),
            // What AOM changed on this Mac and has to put back.
            ("AOMBatteryTopUpRestore", "the charge limit to put back after a full charge"),
            ("AOMCaptureDesktopIconsRestore", "whether the desktop's icons come back after a recording"),
            ("AOMPointerAccelerationRecovery", "each mouse's acceleration before AOM changed it"),
            ("AOMKeyRemapDisplacedPairs", "the key remaps AOM's own took the place of"),
            ("AOMAirplaneMode.v1", "which radios come back on"),
            ("AOMGestureEvents", history), ("AOMGestureStatistics_fired", history),
            ("AOMGestureStatistics_total", history), ("AOMGestureStatistics.v2", history),
            ("AOMActionRecents.v1", history), ("AOMAnnotationRecentColors", history), ("AOMSessionStart", history),
            // 3.4.0: the input source each app used last, and whether
            // Downloads was read once (macOS has asked already).
            ("AOMSystemToolsRecent", history),
            ("AOMPaletteKnowledge.v1", "\(history) (what is picked in the launcher)"),
            ("AOMAutomationsRanBeforeReset", history),
            (AppInputSourcesSettings.memoryKey, "\(history) (the input source each app used last)"),
            (AppInputSourcesSettings.memoryOrderKey, "\(history) (the input source each app used last)"),
            ("AOMFilesDownloadsRead", "\(runtime) (Downloads was read once)"),
            ("AOMKeyRemapOwnedPairs", "the key remaps AOM applied, so it can take them back"),
            ("AOMParkedWindowRecoveryV1", "windows to bring back after a crash"),
            ("AOMQuickAccessRecentlyClosedIDs", runtime),
            ("aom.audio.appliedOutputUID", "the audio outputs AOM restores"),
            ("aom.audio.lastLocalOutputUID", "the audio outputs AOM restores"),
            ("aom.audio.previousOutputUID", "the audio outputs AOM restores"),
            ("aom.audio.outputChangedAt", runtime),
            // `CaptureSettings.Key` is private to its file; N333PreferenceResetTests
            // holds these spellings to `CaptureSettings.machineSpecificKeys`.
            ("AOMCaptureLastArea", "\(runtime) (the last capture area)"),
            ("AOMCaptureLastAreaDisplayID", "\(runtime) (the last capture area)"),
            ("AOMLastSeenVersion", once), ("AOMSpaceShortcutHintShown", once),
            ("AOMHasSeenTutorial", "\(once) (Settings › Data & Backup › Onboarding Tour shows it again)"),
            ("AOMBackupPath", backupStore), ("AOMBackupsEnabled", backupStore), ("AOMMaxBackups", backupStore),
            (PresetManager.backupFormatKey, "backup metadata"), (PresetManager.backupAppVersionKey, "backup metadata"),
            (PresetManager.backupCreatedKey, "backup metadata"), (PresetManager.backupUnsetKeysKey, "backup metadata"),
            (PresetManager.backupFamiliesKey, "backup metadata")
        ]
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }()

    /// Families of AOM keys (one per app, device or hint) a reset keeps, and why.
    static let preservedPrefixes: [String: String] = [
        "AOMServerWatch.": "retired settings, kept for rollback",
        "AOMMusicGuard.": "retired settings, kept for rollback",
        "AOMHoldToQuit.": "retired settings, kept for rollback",
        "AOMLastWindowQuit.": "retired settings, kept for rollback",
        "AOMDockHide.": "retired settings, kept for rollback",
        "AOMDockPreviews.": "retired settings, kept for rollback",
        "AOMShortcutConflictDismissed_": "dismissed hints",
        "AOMAudioOutputUnmute_": "the volume AOM brings back when it unmutes an output without a mute switch",
        "AOMAudioInputUnmute_": "the volume AOM brings back when it unmutes a microphone without a mute switch"
    ]

    /// Whether `key` is one of AOM's settings at all.
    static func isAOMKey(_ key: String) -> Bool {
        key.hasPrefix("AOM") || key.hasPrefix("aom.") || unprefixedPreferenceKeys.contains(key)
    }

    /// Why a reset keeps `key`, or nil when it resets it (or it is not AOM's).
    static func preservationReason(for key: String) -> String? {
        if let reason = preservedKeys[key] { return reason }
        return preservedPrefixes.first { key.hasPrefix($0.key) }?.value
    }

    static func resets(_ key: String) -> Bool {
        isAOMKey(key) && preservationReason(for: key) == nil
    }

    /// The AOM preferences `defaults` holds that a reset clears.
    static func keysToReset(in defaults: UserDefaults) -> [String] {
        defaults.dictionaryRepresentation().keys.filter(resets).sorted()
    }

    /// Removes every preference (`keysToReset`) from `defaults`, so each goes
    /// back to its default; returns the keys removed. Kept keys are untouched.
    @discardableResult
    static func reset(_ defaults: UserDefaults) -> [String] {
        let keys = keysToReset(in: defaults)
        for key in keys { defaults.removeObject(forKey: key) }
        return keys
    }
}
