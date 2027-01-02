import AOMCore
import Foundation
import os

private let presetLog = AOMApp.log("presets")

class PresetManager {
    private static let defaultDirectory: URL = {
        let dir = AOMSupportDirectory.root
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// A throwaway directory used instead of the real one when running under a
    /// test host.
    ///
    /// Detected from the loaded XCTest host,
    /// because the decision has to hold for every path into this type —
    /// `loadPreset`, `save`, and the trackpad database all resolve their
    /// location here.
    static var isRunningTests: Bool { AOMSupportDirectory.isRunningTests }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    /// 7.54: read once in AOMCore (`AOMUIPreview`), where the Files and
    /// Folder Rules services ask too.
    static var previewDirectory: URL? { AOMUIPreview.directory }
    static var isUIPreview: Bool { AOMUIPreview.isActive }
    #else
    static let previewDirectory: URL? = nil
    @inline(__always) static var isUIPreview: Bool { false }
    #endif
    /// `--aom-preview-size 1280x800` sizes the main window of an isolated UI
    /// preview, so screens are compared at fixed sizes without driving the
    /// window through Accessibility.
    static var previewWindowSize: CGSize? {
        let args = ProcessInfo.processInfo.arguments
        guard isUIPreview, let index = args.lastIndex(of: "--aom-preview-size"), args.indices.contains(index + 1) else { return nil }
        let parts = args[index + 1].split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 >= 400 && $0 <= 4000 }) else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
    private static let isolatedDirectory: URL? = {
        if let previewDirectory { return previewDirectory }
        guard isRunningTests else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AOMTestPresets-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        return dir
    }()

    /// Read the selected location without creating a folder. The Settings
    /// browser also uses this for its final check after the Restore alert.
    static var configuredBackupDirectory: URL {
        // A test host must not write into the user's real backup folder; a run
        // of the suite would otherwise bury the genuine backups in noise and
        // push them out through the rolling limit.
        if let isolated = isolatedDirectory {
            return isolated
        }
        if let custom = UserDefaults.standard.string(forKey: "AOMBackupPath"),
           !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return defaultBackupDirectory
    }

    private static let defaultBackupDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".allofmacos_backups", isDirectory: true)

    static var backupDirectory: URL {
        let dir = configuredBackupDirectory
        if isolatedDirectory == nil {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static var backupsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "AOMBackupsEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "AOMBackupsEnabled") }
    }

    /// Maximum number of rolling backups to keep
    static var maxBackups: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: "AOMMaxBackups")
            return stored > 0 ? stored : 5
        }
        set { UserDefaults.standard.set(newValue, forKey: "AOMMaxBackups") }
    }

    /// A recognized filename is a display hint, never proof of ownership.
    /// A copied or legacy file is only read on explicit user selection.
    static func isPresetBackup(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return backupName?.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }
    private static let backupName = try? NSRegularExpression(pattern: #"^preset_backup_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}(-before-(import|restore))?(-[0-9a-fA-F]{4}|-[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})?\.json\z"#)

    /// Snapshots taken before a preset is replaced keep their own retention.
    static func isSafetySnapshot(_ url: URL) -> Bool {
        isPresetBackup(url) && url.deletingPathExtension().lastPathComponent.contains("-before-")
    }
    static let maxSafetySnapshots = 5
    private static let backupSaveLock = NSLock()

    typealias BackupInfo = (date: Date, size: Int64, url: URL)

    static func backupInfo(_ url: URL) -> BackupInfo? {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: false)
        guard isPresetBackup(fresh),
              let info = try? fresh.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .creationDateKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let size = info.fileSize, let date = info.creationDate else { return nil }
        return (date: date, size: Int64(size), url: url)
    }

    /// No enumeration of arbitrary contents of the user's chosen directory.
    static func readBackups(in directory: URL) throws -> [BackupInfo] {
        do {
            let store = try PresetBackupFolder(directory)
            return store.pairs.compactMap { backupInfo(store.url($0)) }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile && directory == defaultBackupDirectory {
            return []
        }
    }

    static func listBackups(in directory: URL = backupDirectory) -> [BackupInfo] {
        (try? readBackups(in: directory)) ?? []
    }

    private let persistenceQueue = DispatchQueue(label: "com.kyw.allofmacos.preset-io", qos: .utility)
    private let pendingLock = NSLock()
    private var pendingSave: (preset: Preset, backup: Bool)?
    private var saveGeneration = 0

    private let presetsDirectory: URL
    /// Opened by the first save, or by a launch that can't read the preset.
    private lazy var trackpadStore: TrackpadPresetStore? = {
        opensStore = true
        do { return try TrackpadPresetStore(url: presetsDirectory.appendingPathComponent("trackpad-v1.sqlite")) }
        catch { presetLog.error("Trackpad database unavailable: \(error.localizedDescription, privacy: .public)"); return nil }
    }()
    private var opensStore = false
    private var masterPresetURL: URL {
        presetsDirectory.appendingPathComponent("master_preset.json")
    }

    init(directory: URL? = nil, unsavedGrace: TimeInterval = 8) {
        self.unsavedGrace = unsavedGrace
        if let dir = directory {
            self.presetsDirectory = dir
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } else if let isolated = Self.isolatedDirectory {
            // A test host must never reach the user's real preset. Creating an
            // AppState in a test used to load the live master_preset.json and
            // then write it back, which destroyed the real configuration.
            self.presetsDirectory = isolated
            try? FileManager.default.createDirectory(at: isolated, withIntermediateDirectories: true)
        } else {
            self.presetsDirectory = Self.defaultDirectory
        }
    }

    // MARK: - Backup

    /// The settings a backup holds and a restore applies: the user's choices
    /// for how AOM behaves. Every other AOM setting is listed, with its
    /// reason, in `settingsNotBackedUp`; `AOM94SettingsKeptTests` fails for a
    /// setting of the everyday helpers in neither list.
    private static let userDefaultsKeys: [String] = {
        var keys = [
            "AOMAccentColor",
            "AOMAppearance",
            "AOMReceiptRowsHeader",
            "AOMPressDragThreshold",
            "AOMTipTapMinRestTime",
            "AOMSuppressMouseDuringDrawing",
            "launchAtLogin",
            "showMenuBarIcon",
            AOMMenuBarStatus.pinnedKey, AOMMenuBarStatus.showsLiveKey, AOMMenuBarStatus.previousKey, AOMMenuBarStatus.Pace.key,
            // 8.18: menu bar tokens and pinned D-days, the Live Strip, agent
            // alerts and the Focus plan.
            "AOMMenuBarTokens.v1", DDayPin.storageKey, "AOMLiveStrip.enabled", "AOMIsland.enabled", "AOMIsland.separateHUD", "AOMTheme9", "AOMContextManual", "AOMAgentAlerts.enabled",
            FocusSessionPlan.storageKey,
            "AOMWeatherInAOMIcon",
            AOMDefaultsKey.audioEQEnabled, "AOMAudioEQPreset", "AOMAudioEQGains", "AOMAudioUserApps",
            AOMDefaultsKey.audioMasterBoost, "AOMAudioMasterBoostLevel",
            "AOMSoundEnabled", "AOMAudioEngineEnabled",
            "AOMWindowGesturesEnabled", "AOMWindowGestureEdgeSize", "AOMWindowGestureRequireModifier",
            // Added in 3.2–3.3 and missing from backups until 3.3.1 (audit
            // 2026-10-28 F07): trackpad gesture layers, suppression rules,
            // saved window layouts and HUD opacity.
            TitleBarWindowSnap.enabledKey, TitleBarWindowSnap.hapticKey, TitleBarWindowSnap.marginKey,
            TitleBarWindowSnap.activateKey, TitleBarWindowSnap.keepPointerKey,
            // 3.3.2 title-bar snap options and the shared hold-still cancel.
            TitleBarWindowSnap.thirdsKey, TitleBarWindowSnap.previewKey, TitleBarWindowSnap.holdCancelKey,
            // 3.3.2 Swish title-bar gestures: pinches, double tap, tap and
            // hold, a swipe down on a free window, and the modifier variants.
            TitleBarWindowSnap.pinchKey, TitleBarWindowSnap.doubleTapKey, TitleBarWindowSnap.holdKey,
            TitleBarWindowSnap.downActionKey, TitleBarWindowSnap.modifiersKey, TitleBarWindowSnap.sensitivityKey,
            // 3.3.2 Swish snapping options: the grid, almost maximize, the ⌃⌥
            // hotkeys, drag to unsnap, re-snapping, the preview animation,
            // the Stage Manager offset and resizing adjacent windows.
            TitleBarWindowSnap.gridKey, TitleBarWindowSnap.almostKey, TitleBarWindowSnap.hotkeysKey,
            TitleBarWindowSnap.dragUnsnapKey, TitleBarWindowSnap.resnapKey, TitleBarWindowSnap.animationKey,
            TitleBarWindowSnap.stageManagerOffsetKey, TitleBarWindowSnap.resizeAdjacentKey,
            // 3.3.3 title-bar snap: the multi-motion pause, Super anywhere, tab
            // gestures, native tiling, the tooltip, the external display
            // timeout and the ⌃⌥ center key. The five modifier roles follow below.
            TitleBarWindowSnap.motionPauseKey, TitleBarWindowSnap.superAnywhereKey, TitleBarWindowSnap.tabGesturesKey,
            TitleBarWindowSnap.nativeTilingKey, TitleBarWindowSnap.tooltipKey, TitleBarWindowSnap.resnapDelayKey,
            TitleBarWindowSnap.hotkeyCenterKey,
            TrackpadUtilityGestures.spacesEnabledKey, TrackpadUtilityGestures.dockQuitEnabledKey,
            // 3.3.2 Swish Dock and menu-bar gestures.
            TrackpadUtilityGestures.dockGesturesKey, TrackpadUtilityGestures.menuBarGesturesKey,
            TriggerSuppression.settingsKey, "AOMWindowLayoutsV1",
            HUDPreferences.modeKey, HUDPreferences.positionKey, HUDPreferences.sizeKey, HUDPreferences.screenKey,
            HUDPreferences.valueKey, HUDPreferences.gestureKey, HUDPreferences.completedKey, HUDPreferences.lastModeKey,
            // Settings › Gestures timing, force press, the HUD and the wheel.
            "AOMGlobalSwipeMinVelocity", "AOMKeyboardLongPressMs", "AOMKeyboardQuickReleaseMaxMs",
            "AOMMouseLongPressMs", "AOMMouseQuickReleaseMaxMs", "AOMMouseMultiClickIntervalMs",
            "AOMMouseDragThresholdPx", "AOMForcePressEnabled", "AOMForcePressThreshold",
            // How far Force Touch pressure eases off before a stage can fire again.
            PressureStageTracker.hysteresisKey,
            AOMDefaultsKey.hudEnabled, "AOMReverseMouseWheel", "AOMReverseTouchScroll", "AOMScrollExceptions", "AOMHorizontalScrollMode", "AOMLinearMouse", InputRemapSettings.pointerSpeedsKey, "AOMButtonDragMiddle", "AOMButtonDragBack", "AOMButtonDragForward", ButtonDrag.exceptionsKey, "AOMSmoothMouseWheel", "AOMSmoothScrollExceptions", "AOMUGREENThumbWheel", "AOMUGREENThumbWheelVolume", "AOMUGREENThumbWheelReversed",
            // Key remapping and the Hyper key (the remaps AOM owns at runtime are not settings).
            "AOMKeyRemaps", "AOMHyperKeyEnabled", "AOMHyperKeySource", "AOMHyperKeyTapEscape",
            "AOMMissionControlButtons", "AOMMissionControlHotkeys",
            "AOMWindowPinningOptionsV1", "AOMFloatingMenusV1", "AOMWorkflowVariables", "AOMActionFavorites.v1",
            // Audio output choices.
            "AOMAudioAirPlayProcessingEnabled", "AOMAudioAirPlayStableDynamics", "AOMAudioFavorites",
            "aom.audio.protectMediaPlayback", "aom.audio.restoreOutputOnExit",
            // 3.3.3 audio: the output's Magic Boost preset (each app's is the
            // AOMAudioMagicBoostPreset_ family below), the user's EQ curves and
            // which output uses which, and the output's Audio Unit effect and its state.
            AudioBoostPreset.masterKey, AudioDeviceEQ.presetsKey, AudioDeviceEQ.assignmentsKey,
            AudioUnitEffectHost.choiceKey, AudioUnitEffectHost.stateKey,
            // Clipboard preferences (never the history itself).
            "AOMClipboardSettings.v1", "AOMClipboardQuickModifier", "AOMClipboardPlainModifier",
            "AOMClipboardPanelHeight", "AOMClipboardShowInScreenCapture", "AOMClipboardHidesContents", "AOMClipboardNetworkPreviews",
            "AOMClipboardLinkCards",  // 3.3.3: link cards, under the web-previews switch above
            "AOMClipboardCompact", "AOMClipboardGridLayout", "AOMPasteStackReversed",
            // Text capture.
            TextCaptureSettings.Key.automaticLanguages, TextCaptureSettings.Key.languages,
            TextCaptureSettings.Key.additiveClipboard, TextCaptureSettings.Key.joinsHyphenatedWords,
            TextCaptureSettings.Key.detectsLinks, TextCaptureSettings.Key.readsBarcodes,
            TextCaptureSettings.Key.playsSound, TextCaptureSettings.Key.showsResultHUD,
            TextCaptureSettings.Key.hudDuration, TextCaptureSettings.Key.speaksResult,
            TextCaptureSettings.Key.usesLanguageCorrection, TextCaptureSettings.Key.customWords,
            TextCaptureSettings.Key.engine, TextCaptureSettings.Key.fastRecognition,
            // Capture extras kept next to their views.
            "AOMPrintOverlap", "AOMPrintPageNumbers", "AOMHistoryDeleteWithoutConfirmation",
            // 9.16: choices that a new Mac had lost.
            TriggerTimingSettings.keyboardDoublePressKey, "AOMFreeTimesStart", "AOMFreeTimesEnd",
            "AOMAnnotationSmartGuides", "AOMTodayHidePreviews"
        ]
        // Capture and recording preferences (audit 2026-10-28 F07).
        keys += CaptureSettings.backedUpKeys
        // 3.3.3 Dock, menu-bar and Mission Control options, and the title-bar
        // snap's five modifier roles (keys built as "AOMTitleBarSnapModifier" + role).
        keys += TrackpadUtilityGestures.settingsKeys333
        keys += SwishSnap.ModifierRole.allCases.map(\.defaultsKey)
        // 3.4.0 modules: Screen Ruler, Click Hints, Text Actions, Focus, Files
        // (the dialog helper and the Drop Shelf), Mic Mute, System Tools
        // favorites, per-app input sources, the palette's
        // quicklinks, link router, shortcut sheet and switcher, and the
        // Workspace sections and quick actions the user chose. Keys owned by
        // main-actor types are spelled out.
        keys += ScreenRulerSettings.backedUpKeys + ClickHintsSettings.backedUpKeys
        keys += [
            TextActionsSettings.defaultsKey, "AOMMenuShelfPinnedItems", "AOMMenuShelfNotchHover", "AOMFocusSettings.v1",
            "AOMFilesDialogHelper", "AOMFilesDialogFinderWindows", "AOMFilesDialogRecentFolders",
            "AOMFilesDialogNewestFiles", FilesSettings.Key.hiddenRecents, FilesSettings.Key.recentFiles, "AOMFilesDialogClipboardPath", "AOMFilesDialogShortcuts",
            "AOMFilesFavorites", "AOMFilesExcludedApps", "AOMFilesShelfShake", "AOMFilesShelfShift",
            "AOMFilesShakeSensitivity", "AOMDiskImageTrashOnSuccess",
            "AOMMicMuteShowHUD", "AOMMicMuteMenuBarIndicator", "AOMMicMutePushToTalk", "AOMMicMutePushToTalkKey",
            "AOMMicMuteAutoMute", "AOMMicMuteAutoMuteApps",
            "AOMSystemToolsFavorites",
            AppInputSourcesSettings.enabledKey, AppInputSourcesSettings.rulesKey,
            AppInputSourcesSettings.rememberKey, AppInputSourcesSettings.fallbackKey,
            DictationSettings.shortcutKey, DictationSettings.languageKey, DictationSettings.vocabularyKey,
            DictationSettings.cleanupKey, DictationSettings.appStylesKey, ShareUpload.imageFormatKey,
            SensorHistory.menuKey, SensorHistory.alertsKey, SensorHistory.thresholdKey, SensorHistory.durationKey,
            HardwareCareModel.fanCurveKey,
            PaletteLinkRouterSettings.storageKey, PaletteQuicklinks.storageKey,
            "AOMPaletteShortcutSheetEnabled", "AOMPaletteShortcutSheetHoldSeconds", "AOMPaletteSwitcherGroupByApp",
            AOMWorkspaceLayout.hiddenKey, AOMWorkspaceLayout.knownKey, AOMWorkspaceLayout.formerHiddenKey, AOMWorkspaceLayout.quickActionsKey
        ]
        // 9.4: the everyday helpers, with what was chosen for each.
        keys += AOMExtra.allCases.filter { $0 != .builtInDisplay }.map(\.key)
        keys += [
            "AOMSnapAssist", "AOMSoundOutputOrder", "AOMSoundOutputOrderList", "AOMWholeFileNames", "AOMReopenClosed", "AOMStashWindows",
            "AOMFinderPastesPictures", "AOMAppKeys", "AOMAppKeysByName", "AOMAppKeysFixed", "AOMAppKeysModifier",
            "AOMWindowGrab.modifiers", "AOMWindowGrab.raises", "AOMWindowGrab.resizes", "AOMWindowGrab.spared",
            "AOMVolumeLimit.everyOutput", "AOMVolumeLimit.unplugPercent", "AOMVolumeLimit.unplugs", "AOMVolumeLimit.wakePercent", "AOMVolumeLimit.wakes",
            "AOMFinderCut.returnOpens",
            "AOMFinderMenu.folders", "AOMFinderMenu.items", "AOMFinderMenu.terminal", "AOMFinderMenu.types",
            "AOMLidAwake.batteryFloor", "AOMLidAwake.minutes",
            "AOMDuckMusic.apps", "AOMDuckMusic.ignored", "AOMDuckMusic.level", "AOMDuckMusic.pauses",
            "AOMInUseAlerts.camera", "AOMInUseAlerts.microphone", "AOMInUseAlerts.quiet", "AOMDesktopNumber.instant",
            "AOMAgentLimits.alerts",
            // 9.5
            Workspaces.keysKey, PresenterOverlay.keysTooKey, CopyRuleStore.defaultsKey, "AOMAppRest.apps", AppRest.wayKey, AppRest.delayKey
        ]
        // Add per-gesture swipe velocity keys
        for gesture in TrackpadGesture.allCases {
            keys.append("AOMSwipeMinVelocity_\(gesture.rawValue)")
        }
        // Global shortcut assignments and their enabled flags, so a restored
        // backup recovers the working environment the audit found missing.
        for action in CaptureShortcutAction.allCases {
            keys.append(action.userDefaultsKey)
            keys.append(action.userDefaultsKey + ".disabled")
        }
        for action in TextCaptureShortcutAction.allCases {
            keys.append(action.userDefaultsKey)
            keys.append(action.userDefaultsKey + ".disabled")
        }
        for command in ClipboardShortcuts.Command.allCases {
            let key = "AOMClipboardShortcut_" + command.rawValue
            keys.append(key)
            keys.append(key + "Disabled")
        }
        return keys
    }()

    /// AOM settings deliberately left out of backups, and why (audit
    /// 2026-10-28 F07 and its review). A restore never applies them, even
    /// from a file that holds them.
    static let settingsNotBackedUp: [String: String] = {
        var reasons: [String: String] = [
            AutomationGate.masterSwitchKey: "the live pause switch: a restore never pauses or resumes AOM",
            "AOMBackupPath": "this Mac's backup folder",
            "AOMBackupsEnabled": "the backup store's own option",
            "AOMMaxBackups": "the backup store's own option (a lower limit would prune backups)",
            backupFormatKey: "backup metadata", backupAppVersionKey: "backup metadata", backupCreatedKey: "backup metadata",
            backupUnsetKeysKey: "backup metadata", backupFamiliesKey: "backup metadata",
            AOMExtra.builtInDisplay.key: "turns a display off: only on purpose, never by a restore",
            "AOMBuiltInDisplay.disconnects": "turns a display off: only on purpose, never by a restore",
            "AOMBuiltInDisplay.owed": "runtime state", "AOMDuckMusic.owed": "runtime state", "AOMStashedWindows": "runtime state",
            "AOMAgentLimits.told": "runtime state", "AOMQuickTimers": "runtime state", SystemTriggerMonitor.seenKey: "runtime state", "AOMWorkspaces.parked": "runtime state",
            "AOMMatchBrightness.curves": "this Mac's displays",
            "AOMMCPEnabled": "AI tool access is granted on purpose, never by a restore",
            "AOMMCPTools": "AI tool access is granted on purpose, never by a restore",
            "AOMIntelligentClipboardEnabled": "reads clipboard content: turned on on purpose, never by a restore",
            DictationSettings.historyKey: "stores private transcripts on this Mac after explicit opt-in",
            ShareUpload.captureDestinationKey: "automatically sends screenshot contents to a remote destination after explicit opt-in",
            ShareUpload.clipboardEnabledKey: "automatically copies original clipboard images to this Mac after explicit opt-in",
            SensorHistory.snapshotKey: "live sensor reading on this Mac",
            "AOMIntelligentClipboardReadsScreen": "reads the screen: turned on on purpose, never by a restore",
            "AOMAudioAirPlaySafetyReason": "local AirPlay safety fuse diagnostic; must not reactivate or overwrite another Mac safety state on restore",
            "AOMKeyRemapOwnedPairs": "runtime state of the remapper",
            "AOMParkedWindowRecoveryV1": "runtime recovery journal",
            "AOMQuickAccessRecentlyClosedIDs": "runtime state",
            "AOMSessionStart": "runtime state",
            "aom.audio.appliedOutputUID": "this Mac's audio devices", "aom.audio.lastLocalOutputUID": "this Mac's audio devices",
            "aom.audio.outputChangedAt": "runtime state", "aom.audio.previousOutputUID": "this Mac's audio devices",
            "AOMLastSeenVersion": "one-time hint", "AOMSpaceShortcutHintShown": "one-time hint", "AOMHasSeenTutorial": "one-time hint",
            "AOMGestureEvents": "usage statistics", "AOMGestureStatistics_fired": "usage statistics",
            "AOMGestureStatistics_total": "usage statistics", "AOMGestureStatistics.v2": "usage statistics",
            "AOMActionRecents.v1": "usage history", "AOMAnnotationRecentColors": "usage history",
            "AOMAllInOneLastRatio": "window layout", "AOMAutomationListWidth": "window layout",
            "AOMAutomationTableWidth": "window layout", "AOMAutomationViewMode": "window layout",
            "AOMAudioWorkspaceSection": "window layout", "AOMSidebarVisible": "window layout",
            "AOMInsightsPeriod": "window layout", "AOMGroupTriggersByFolder": "window layout",
            "AOMShowLog": "window layout", "AOMShowTouchVisualizer": "window layout",
            "AOMAudioLayout": "window layout", "AOMAudioChannels": "window layout",
            "AOMAudioShowAllApps": "window layout", "AOMAnnotationBackgroundPanelOpen": "window layout",
            "AOMAnnotationBackgroundPrevious": "window layout",
            // 3.4.0
            "AOMClipboardListWidth": "window layout", "AOMClipboardItemsWidth": "window layout", "AOMFolderRulesListWidth": "window layout",
            "AOMFolderRulesInspector": "window layout", "AOMTextActionsListWidth": "window layout",
            "AOMSidebarCollapsed": "window layout", "AOMSidebarMoreOpen": "window layout", "AOMLastPage": "window layout",
            "AOMAudioMixerShowsOutputEffects": "window layout",
            "AOMSystemToolsRecent": "usage history",
            AppInputSourcesSettings.memoryKey: "usage history (the input source each app used last)",
            AppInputSourcesSettings.memoryOrderKey: "usage history (the input source each app used last)",
            "AOMFilesDownloadsRead": "runtime state (Downloads was read once, so macOS has asked already)"
        ]
        for key in CaptureSettings.machineSpecificKeys {
            reasons[key] = "describes this Mac (folders, last area, camera and microphone devices)"
        }
        return reasons
    }()

    /// Serialize publishes across both the background writer and explicit
    /// snapshots. Only a fully committed pair can replace an earlier one.
    @discardableResult
    static func saveBackup(data: Data, reason: String? = nil, directory: URL = backupDirectory,
                           settings defaults: UserDefaults = .standard, protecting: URL? = nil,
                           automatic: Bool = false, now: Date = Date()) -> URL? {
        backupSaveLock.lock()
        defer { backupSaveLock.unlock() }
        do {
            let store = try PresetBackupFolder(directory)
            let url: URL
            let settings: Data
            let current = backedUpSettings(in: defaults)
            if reason == nil, let newest = store.pairs.first(where: { !isSafetySnapshot(store.url($0)) }),
               let pair = try? store.contents(newest), pair.preset == data,
               let saved = readSettings(from: pair.settings), settingsMatch(saved, current) {
                // A before-restore snapshot may have updated the optional
                // mirror since this rolling pair was first published.
                url = store.url(newest)
                settings = pair.settings
            } else {
                let timestamp = backupClock.string(from: now)
                let suffix = reason.map { "-\($0)" } ?? ""
                let name = "preset_backup_\(timestamp)\(suffix)-\(UUID().uuidString).json"
                settings = try settingsData(current)
                let rolling = store.pairs.filter { !isSafetySnapshot(store.url($0)) }
                let replaces = automatic && isStillEditing(rolling.compactMap { backupDate($0.name) }, now: now)
                url = try store.publish(data, settings: settings, name: name, protecting: protecting,
                                        replacing: replaces ? rolling.first : nil)
            }
            do { try store.updateMirror(settings) }
            catch { presetLog.notice("The legacy settings file was left alone; the complete backup was saved.") }
            return url
        } catch {
            presetLog.error("Couldn't save a complete backup: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    /// Takes a value that went to the keychain out of every backup. Only files
    /// named as this app names its backups are read: the folder is the
    /// person's, and other JSON in it isn't the app's to change.
    static func scrubBackups(secret: String, in directory: URL) -> (cleaned: Int, failed: Int, unread: Int) {
        backupSaveLock.lock()
        defer { backupSaveLock.unlock() }
        var cleaned = 0, failed = 0, unread = 0
        let folder = directory.resolvingSymlinksInPath()
        guard let store = try? PresetBackupFolder(folder),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return (0, 0, FileManager.default.fileExists(atPath: directory.path) ? 1 : 0)
        }
        let pairs = Dictionary(store.pairs.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for file in names.map({ folder.appendingPathComponent($0) }) where isPresetBackup(file) {
            let pair = pairs[file.lastPathComponent], slot = AOMFileSlot(file)
            guard let data = pair.map({ try? store.contents($0).preset }) ?? (try? Data(contentsOf: file)) else { unread += 1; continue }
            guard let result = PresetSecretScrubber.scrub(data, secret: secret) else { continue }
            do {
                if let pair { try store.rewrite(pair, preset: result.data) } else {
                    // One from before backups were kept in pairs, or brought here by hand.
                    let staged = slot.staged()
                    defer { try? FileManager.default.removeItem(at: staged) }
                    try result.data.write(to: staged, options: .withoutOverwriting)
                    chmod(staged.path, 0o600)
                    try slot.publish(staged)
                }
                cleaned += 1
            } catch {
                failed += 1
            }
        }
        return (cleaned, failed, unread)
    }

    private static var backupClock: DateFormatter { AOMFormatters.date("yyyy-MM-dd_HH-mm-ss") }

    /// When a backup was made, by its name.
    static func backupDate(_ name: String) -> Date? { backupClock.date(from: String(name.dropFirst("preset_backup_".count).prefix(19))) }

    /// How far apart automatic backups are kept.
    static let backupSpacing: TimeInterval = 20 * 60

    /// Pure: whether the newest automatic backup (`made`, newest first) is one
    /// of an edit that goes on, and makes way for the next one. 9.2: each
    /// pause in editing made a backup of its own, and five of them pushed out
    /// those of yesterday and last week within minutes.
    static func isStillEditing(_ made: [Date], now: Date) -> Bool {
        guard made.count > 1, now >= made[0], Calendar.current.isDate(made[0], inSameDayAs: now) else { return false }
        return made[0].timeIntervalSince(made[1]) < backupSpacing
    }

    /// The settings saved with one preset backup:
    /// `preset_backup_….json` → `preset_backup_….settings.plist`.
    static func settingsURL(forBackup url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("settings.plist")
    }

    /// The backed-up settings of one moment: their values, and those unset.
    typealias CurrentSettings = (values: [String: Any], unset: [String])

    /// Whether a settings file holds exactly the settings of now: the same
    /// values and the same ones unset.
    static func settingsMatch(_ saved: SettingsSnapshot, _ current: CurrentSettings) -> Bool {
        saved.format == settingsFormat && Set(saved.families) == Set(backedUpSettingPrefixes)
            && Set(saved.unsetKeys) == Set(current.unset)
            && NSDictionary(dictionary: saved.values).isEqual(to: current.values)
    }

    static func backedUpSettings(in defaults: UserDefaults) -> CurrentSettings {
        var values: [String: Any] = [:]
        var unset: [String] = []
        for key in userDefaultsKeys where isBackedUpSetting(key) {
            if let value = defaults.object(forKey: key) { values[key] = value } else { unset.append(key) }
        }
        for key in defaults.dictionaryRepresentation().keys
        where backedUpSettingPrefixes.contains(where: { key.hasPrefix($0) }) && isBackedUpSetting(key) {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        return (values, unset.sorted())
    }

    static let settingsBackupFileName = "settings_backup.plist"
    /// Settings keyed by app or device. A settings file holds each family
    /// completely, so a restore also removes the members it does not list.
    static let backedUpSettingPrefixes = ["AOMAudioGain_", "AOMAudioMute_", "AOMAudioRoute_", "AOMAudioMagicBoost_",
                                          "AOMAudioBoostLevel_", "AOMAudioOverdrive_", "AOMAudioBalance_",
                                          "AOMAudioAppEQEnabled_", "AOMAudioAppEQGains_", "AOMAudioAppEQPreset_",
                                          "AOMAudioDeviceGain_", "AOMAudioOutputUnmute_", "AOMAudioInputUnmute_",
                                          // Each app's Magic Boost preset.
                                          "AOMAudioMagicBoostPreset_"]
    private static let backedUpKeySet = Set(userDefaultsKeys)

    /// Whether `key` belongs in a settings backup and may be restored from one.
    static func isBackedUpSetting(_ key: String) -> Bool {
        guard settingsNotBackedUp[key] == nil else { return false }
        return backedUpKeySet.contains(key) || backedUpSettingPrefixes.contains { key.hasPrefix($0) }
    }

    /// Written into every settings file so a restore can say which version
    /// made it. Not settings: a settings restore never applies them.
    static let backupFormatKey = "AOMBackupFormat"
    static let backupAppVersionKey = "AOMBackupAppVersion"
    static let backupCreatedKey = "AOMBackupCreated"
    /// Format 2: the backed-up settings that had no value at that moment, and
    /// the families held completely, so a restore is faithful: a setting
    /// changed from its default after the backup goes back to the default.
    static let backupUnsetKeysKey = "AOMBackupUnsetKeys"
    static let backupFamiliesKey = "AOMBackupFamilies"
    static let settingsFormat = 2

    static func settingsData(from defaults: UserDefaults) throws -> Data { try settingsData(backedUpSettings(in: defaults)) }

    private static func settingsData(_ current: CurrentSettings) throws -> Data {
        var dict = current.values
        let unset = current.unset
        let info = Bundle.main.infoDictionary
        dict[backupFormatKey] = settingsFormat
        dict[backupAppVersionKey] = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        dict[backupCreatedKey] = Date()
        dict[backupUnsetKeysKey] = unset.sorted()
        dict[backupFamiliesKey] = backedUpSettingPrefixes
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    /// One settings file, read into memory: a restore applies this, so it
    /// never depends on the file surviving the restore's own backup step.
    struct SettingsSnapshot {
        /// Backed-up settings in the file and their values.
        var values: [String: Any]
        /// Backed-up settings that had no value when the file was written.
        var unsetKeys: [String]
        /// Families the file holds completely.
        var families: [String]
        var format: Int
        var madeBy: String?

        /// The settings applying this to `defaults` would set or remove.
        func changes(against defaults: UserDefaults) -> [String] {
            var keys = values.compactMap { key, value in
                ((defaults.object(forKey: key) as AnyObject?)?.isEqual(value) ?? false) ? nil : key
            }
            keys += unsetKeys.filter { defaults.object(forKey: $0) != nil }
            keys += familyMembersMissing(from: defaults)
            return keys.sorted()
        }

        /// Members of a complete family set in `defaults` but not in the file.
        private func familyMembersMissing(from defaults: UserDefaults) -> [String] {
            defaults.dictionaryRepresentation().keys.filter { key in
                values[key] == nil && families.contains { key.hasPrefix($0) } && PresetManager.isBackedUpSetting(key)
                    && defaults.object(forKey: key) != nil
            }
        }

        /// Applies the file: sets its values, removes what was unset then.
        /// Returns the number of settings set and removed.
        @discardableResult
        func apply(to defaults: UserDefaults) -> (set: Int, removed: Int) {
            let missing = familyMembersMissing(from: defaults)
            for (key, value) in values { defaults.set(value, forKey: key) }
            var removed = 0
            for key in unsetKeys + missing where defaults.object(forKey: key) != nil {
                defaults.removeObject(forKey: key)
                removed += 1
            }
            return (values.count, removed)
        }
    }

    /// Reads a settings file; nil when it is missing or unreadable. Only
    /// settings AOM backs up are kept; anything else in the file (a token, a
    /// path from another machine, the pause switch) is ignored.
    static func readSettings(fromFile url: URL) -> SettingsSnapshot? {
        guard let bytes = try? BoundedFileData.read(from: url, maximumBytes: 8 << 20) else { return nil }
        return readSettings(from: bytes)
    }

    private static func readSettings(from bytes: Data) -> SettingsSnapshot? {
        guard let dict = (try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil))
                as? [String: Any] else { return nil }
        let format = dict[backupFormatKey] as? Int ?? 0
        let values = dict.filter { isBackedUpSetting($0.key) }
        // Only a known format can declare a whole family complete. An older
        // or newer file can still supply individual settings without erasing
        // unlisted ones. A value always wins over a conflicting unset marker.
        let complete = format == settingsFormat
        let unset = complete ? (dict[backupUnsetKeysKey] as? [String] ?? []).filter {
            isBackedUpSetting($0) && values[$0] == nil
        } : []
        let families = complete ? (dict[backupFamiliesKey] as? [String] ?? []).filter(backedUpSettingPrefixes.contains) : []
        return SettingsSnapshot(values: values, unsetKeys: unset, families: families, format: format,
                                madeBy: dict[backupAppVersionKey] as? String)
    }

    /// What restoring one backup would change, shown before anything is
    /// replaced (audit 2026-10-28 F07: preview the difference first).
    struct RestorePreview: Equatable {
        var currentAutomations = 0, backupAutomations = 0
        var currentAppSets = 0, backupAppSets = 0
        var currentSnapLayouts = 0, backupSnapLayouts = 0
        /// The backup carries a readable settings file of its own.
        var hasSettings = false
        /// Backed-up settings a settings restore would set or remove.
        var changedSettings = 0
        /// Readable areas of those settings ("Title-bar snap", "Capture").
        var changedAreas: [String] = []
        /// "3.3.1 (2026102802)" for backups written by 3.3.1 or later.
        var madeBy: String?
        /// The file has no recognized unset list: settings it does not hold
        /// keep their current values.
        var partialSettings = false

        var summary: String {
            var lines = ["Automations: \(currentAutomations) now → \(backupAutomations) in the backup.",
                         "App-specific sets: \(currentAppSets) → \(backupAppSets). Snap layout profiles: \(currentSnapLayouts) → \(backupSnapLayouts)."]
            if hasSettings {
                lines.append(changedSettings == 0
                    ? "Its settings match yours."
                    : "Restoring its settings changes \(changedSettings) setting\(changedSettings == 1 ? "" : "s"): \(changedAreas.joined(separator: ", ")).")
                if partialSettings { lines.append("Settings it does not hold keep their current values.") }
            } else {
                lines.append("No readable settings were found. Your settings will stay as they are.")
            }
            if let madeBy { lines.append("Made by All of MacOS \(madeBy).") }
            return lines.joined(separator: "\n")
        }
    }

    /// The alert and Apply share these values, not just a URL. A same-size
    /// edit or a replacement settings file during the alert cannot substitute
    /// other automations or settings for the ones that were reviewed.
    struct PreparedRestore {
        let url: URL
        let preset: Preset
        let settings: SettingsSnapshot?

        func preview(current: Preset, defaults: UserDefaults = .standard) -> RestorePreview {
            var preview = RestorePreview()
            preview.currentAutomations = current.triggers.count
            preview.backupAutomations = preset.triggers.count
            preview.currentAppSets = current.appTargets.filter { !$0.isGlobal }.count
            preview.backupAppSets = preset.appTargets.filter { !$0.isGlobal }.count
            preview.currentSnapLayouts = current.snapProfiles.count
            preview.backupSnapLayouts = preset.snapProfiles.count
            if let settings {
                preview.hasSettings = true
                preview.madeBy = settings.madeBy
                preview.partialSettings = settings.format != PresetManager.settingsFormat
                let changes = settings.changes(against: defaults)
                preview.changedSettings = changes.count
                preview.changedAreas = Array(Set(changes.map(PresetManager.settingArea))).sorted()
            }
            return preview
        }
    }

    static func prepareRestore(of url: URL, readSidecar: Bool = true) throws -> PreparedRestore {
        let preset = try decodePresetFile(url, isOwn: true)
        _ = try verifiedMasterData(preset)
        let sidecar = settingsURL(forBackup: url)
        var settings: SettingsSnapshot?
        if readSidecar,
           let info = try? sidecar.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
           info.isRegularFile == true, info.isSymbolicLink == false {
            settings = readSettings(fromFile: sidecar)
        }
        return PreparedRestore(url: url, preset: preset, settings: settings)
    }

    static func restorePreview(of backup: URL, current: Preset, defaults: UserDefaults = .standard) -> RestorePreview? {
        try? prepareRestore(of: backup).preview(current: current, defaults: defaults)
    }

    /// A readable name for the part of AOM a backed-up setting belongs to.
    static func settingArea(_ key: String) -> String {
        if key.hasPrefix("AOMTitleBarSnap") { return "Title-bar snap" }
        if key == TrackpadUtilityGestures.spacesEnabledKey || key == TrackpadUtilityGestures.dockQuitEnabledKey
            || key == TrackpadUtilityGestures.dockGesturesKey || key == TrackpadUtilityGestures.menuBarGesturesKey
            || TrackpadUtilityGestures.settingsKeys333.contains(key)
            || key.hasPrefix("AOMSwipeMinVelocity_") || key.hasPrefix("AOMTipTap") || key == "AOMPressDragThreshold"
            || key == "AOMSuppressMouseDuringDrawing" { return "Trackpad gestures" }
        if ["AOMGlobalSwipeMinVelocity", "AOMKeyboardLongPressMs", "AOMKeyboardQuickReleaseMaxMs", "AOMKeyboardDoublePressMs", "AOMMouseLongPressMs",
            "AOMMouseQuickReleaseMaxMs", "AOMMouseMultiClickIntervalMs", "AOMMouseDragThresholdPx", "AOMForcePressEnabled",
            "AOMForcePressThreshold", PressureStageTracker.hysteresisKey, "AOMReverseMouseWheel", "AOMUGREENThumbWheel", "AOMUGREENThumbWheelVolume"].contains(key) {
            return "Gesture timing"
        }
        if key.hasPrefix("AOMKeyRemap") || key.hasPrefix("AOMHyperKey") { return "Key remapping" }
        if key.hasPrefix("AOMWindowGesture") || key == "AOMWindowLayoutsV1" || key == "AOMWindowPinningOptionsV1"
            || key.hasPrefix("AOMMissionControl") { return "Window layouts" }
        if key == TriggerSuppression.settingsKey { return "Automation pausing" }
        if key.hasPrefix("AOMClipboardShortcut_") || CaptureShortcutAction.allCases.contains(where: { key.hasPrefix($0.userDefaultsKey) })
            || TextCaptureShortcutAction.allCases.contains(where: { key.hasPrefix($0.userDefaultsKey) }) {
            return "Shortcuts"
        }
        if key.hasPrefix("AOMClipboard") || key == "AOMPasteStackReversed" || key == CopyRuleStore.defaultsKey { return "Clipboard" }
        if key.hasPrefix("AOMTextCapture") || key.hasPrefix("AOMOCR") { return "Text capture" }
        if key.hasPrefix("AOMCapture") || key.hasPrefix("AOMAnnotation") || key.hasPrefix("AOMPinned") || key.hasPrefix("AOMPrint")
            || key == "AOMHistoryDeleteWithoutConfirmation" {
            return "Capture"
        }
        if key.hasPrefix("AOMAudio") || key.hasPrefix("aom.audio.") || key == "AOMSoundEnabled" { return "Audio" }
        if key == "AOMAppearance" || key == "AOMAccentColor" || HUDPreferences.keys.contains(key) || key == AOMDefaultsKey.hudEnabled
            || key == "showMenuBarIcon" {
            return "Appearance"
        }
        if key == "AOMFloatingMenusV1" || key == "AOMWorkflowVariables" || key == "AOMActionFavorites.v1" { return "Menus and variables" }
        return "General"
    }

    /// Startup must not silently adopt an unmarked, copied, edited or
    /// incomplete pair. Explicit restores still use the immutable preview.
    static func loadLatestBackup(in directory: URL = backupDirectory) -> Preset? {
        guard let store = try? PresetBackupFolder(directory) else { return nil }
        for pair in store.pairs {
            guard let bytes = try? store.contents(pair),
                  readSettings(from: bytes.settings) != nil,
                  let preset = try? PresetCodec.decode(bytes.preset, isOwn: true) else { continue }
            return preset
        }
        return nil
    }

    // MARK: - Load

    /// Set when launch found a master preset it could not read: where the
    /// file was kept (nil if it could not be kept). Read once by AppState.
    private static let unreadableLock = NSLock()
    nonisolated(unsafe) private static var unreadableCopy: (kept: URL?, at: Date)?
    static func takeUnreadablePresetReport() -> (kept: URL?, at: Date)? {
        unreadableLock.lock(); defer { unreadableLock.unlock() }
        let report = unreadableCopy
        unreadableCopy = nil
        return report
    }

    static func loadPreset() -> Preset? { PresetManager().loadPreset() }

    func loadPreset() -> Preset? {
        flushPendingWrites()
        return persistenceQueue.sync { readPreset() }
    }

    /// Folders whose unreadable master could not be copied aside: nothing
    /// may replace it this session (any PresetManager of that folder; launch
    /// reads through a throwaway instance).
    nonisolated(unsafe) private static var blockedFolders = Set<String>()
    private var masterWritesBlocked: Bool {
        get { Self.unreadableLock.lock(); defer { Self.unreadableLock.unlock() }
              return Self.blockedFolders.contains(presetsDirectory.standardizedFileURL.path) }
        set { Self.unreadableLock.lock(); defer { Self.unreadableLock.unlock() }
              if newValue { Self.blockedFolders.insert(presetsDirectory.standardizedFileURL.path) }
              else { Self.blockedFolders.remove(presetsDirectory.standardizedFileURL.path) } }
    }

    private func readPreset() -> Preset? {
        // 9.2: reading is reading. The trackpad database was written anew from
        // the preset just read, and launch waited for it on the main thread;
        // the save that follows a launch does that, in the background.
        if let preset = try? Self.decodePresetFile(masterPresetURL, isOwn: true) { return preset }
        // 3.4.0 audit: a master preset that exists but cannot be read (a newer
        // AOM's file, or damage) is copied aside before anything else is
        // tried. Until then it was kept only when the database had a copy;
        // the backup fallback and an empty start kept nothing, and the first
        // edit overwrote the user's automations.
        if FileManager.default.fileExists(atPath: masterPresetURL.path) {
            let preserved = presetsDirectory.appendingPathComponent("unreadable-preset-\(UUID().uuidString).json")
            do {
                try FileManager.default.copyItem(at: masterPresetURL, to: preserved)
                Self.noteUnreadable(kept: preserved)
            } catch {
                // Never overwrite input that could not be preserved.
                masterWritesBlocked = true
                Self.noteUnreadable(kept: nil)
            }
        }
        // Recover the last fully committed graph before looking at rolling JSON backups.
        if let restored = try? trackpadStore?.load() {
            if !masterWritesBlocked, let data = try? PresetCodec.encode(restored) {
                try? data.write(to: masterPresetURL, options: .atomic)
            }
            return restored
        }
        // 7.46 audit: a backup that replaces an unreadable master is written
        // back, as the committed copy is above. The unreadable file was
        // copied aside already; without this every launch copied it again.
        let fromBackup = Self.loadLatestBackup()
        if let fromBackup, !masterWritesBlocked, let data = try? PresetCodec.encode(fromBackup) {
            try? data.write(to: masterPresetURL, options: .atomic)
        }
        return fromBackup
    }

    private static func noteUnreadable(kept: URL?) {
        unreadableLock.lock(); unreadableCopy = (kept, Date()); unreadableLock.unlock()
        let outcome = kept.map { "a copy was kept as \($0.lastPathComponent)" } ?? "no copy could be made, so AOM will not overwrite it"
        presetLog.error("The preset file could not be read; \(outcome, privacy: .public)")
    }

    func flushPendingWrites() {
        pendingLock.lock()
        let pending = pendingSave
        pendingSave = nil
        saveGeneration += 1
        pendingLock.unlock()
        persistenceQueue.sync {
            if let pending { persist(pending.preset, createBackup: pending.backup) }
            if opensStore { trackpadStore?.flushPendingWrites() }
        }
    }

    /// Text editors and sliders update runtime bindings immediately, but disk
    /// encoding, SQLite and rolling backups are coalesced on a serial worker.
    func scheduleSave(_ preset: Preset) {
        let backup = Self.backupsEnabled
        pendingLock.lock()
        saveGeneration += 1
        let generation = saveGeneration
        pendingSave = (preset, backup)
        pendingLock.unlock()
        persistenceQueue.asyncAfter(deadline: .now() + 0.25) { [self] in
            pendingLock.lock()
            let pending = generation == saveGeneration ? pendingSave : nil
            if pending != nil { pendingSave = nil }
            pendingLock.unlock()
            if let pending { persist(pending.preset, createBackup: pending.backup) }
        }
    }

    // MARK: - Save

    func save(_ preset: Preset, createBackup: Bool = true) {
        flushPendingWrites()
        persistenceQueue.sync {
            persist(preset, createBackup: createBackup)
            // Its caller reads `lastPersistError` and says so.
            unsavedTold = unsaved != nil
        }
    }

    /// The same write as `save`, queued on the serial persistence worker so
    /// the caller does not wait for encoding, SQLite and the rolling backup.
    /// Order with later saves and flushes is kept by the serial queue.
    /// 3.4.44: launch used `save` on the main thread for its startup backup.
    func saveInBackground(_ preset: Preset, createBackup: Bool = true) {
        pendingLock.lock()
        let pending = pendingSave
        pendingSave = nil
        saveGeneration += 1
        pendingLock.unlock()
        // 7.27: the newer preset replaces a pending older one (it was written
        // first and then overwritten); a backup either asked for is kept.
        let backup = createBackup || (pending?.backup ?? false)
        persistenceQueue.async { [self] in
            persist(preset, createBackup: backup)
        }
    }

    /// The last save failure, cleared by the next successful save; read by
    /// callers that must not report "saved" for a write that failed.
    private let persistErrorLock = NSLock()
    private var persistError: String?
    var lastPersistError: String? {
        persistErrorLock.lock(); defer { persistErrorLock.unlock() }
        return persistError
    }

    // A compact import can fit the reader's limit but exceed it once the
    // master includes indentation and defaults omitted by an older version.
    // Check the actual master representation before replacing either copy.
    private static func verifiedMasterData(_ preset: Preset) throws -> Data {
        let data = try PresetCodec.encode(preset)
        // A half-typed pattern can be saved even though it cannot run yet.
        _ = try PresetCodec.decode(data, isOwn: true)
        return data
    }

    private func persist(_ preset: Preset, createBackup: Bool) {
        do {
            guard !masterWritesBlocked else { throw PresetWriteBlocked() }
            let data = try Self.verifiedMasterData(preset)
            try data.write(to: masterPresetURL, options: .atomic)
            trackpadStore?.saveAsync(preset, verified: data)
            if createBackup {
                Self.saveBackup(data: data, automatic: true)
            }
            persistErrorLock.lock(); persistError = nil; persistErrorLock.unlock()
            unsaved = nil
            unsavedTold = false
        } catch {
            presetLog.error("Failed to save preset: \(error.localizedDescription, privacy: .public)")
            persistErrorLock.lock(); persistError = error.localizedDescription; persistErrorLock.unlock()
            unsaved = Self.unsavedDetail(error)
            tellIfStillUnsaved()
        }
    }

    // 9.3.1: an edit is saved in the background, and one that couldn't be was
    // only noted in the log: a full disk, or a value the file refuses, and
    // every change since was gone at the next launch. The four below are used
    // on the persistence queue only.

    /// Why the preset in use isn't on the disk; nil once it is.
    private var unsaved: String?
    private var unsavedTold = false
    private var unsavedCheckWaits = false
    /// A name that is being typed anew is empty for a moment, which the file
    /// refuses too: only a save that still fails after this is told of.
    private let unsavedGrace: TimeInterval

    /// Says it once, until a save succeeds. The tests listen here.
    var unsavedReporter: (_ detail: String) -> Void = { detail in
        guard !PresetManager.isRunningTests else { return }
        GestureHUD.shared.show(title: "Automations Not Saved", detail: detail, kind: .failure)
    }

    private func tellIfStillUnsaved() {
        guard !unsavedTold, !unsavedCheckWaits else { return }
        unsavedCheckWaits = true
        persistenceQueue.asyncAfter(deadline: .now() + unsavedGrace) { [weak self] in
            guard let self else { return }
            self.unsavedCheckWaits = false
            guard let detail = self.unsaved, !self.unsavedTold else { return }
            self.unsavedTold = true
            self.unsavedReporter(detail)
        }
    }

    /// Pure: what a failed save means and what helps.
    static func unsavedDetail(_ error: Error) -> String {
        error is PresetCodec.Failure
            ? "Something in the last change can't be saved. Undo it, or the changes since are lost when AOM quits."
            : error.localizedDescription + " Changes made now are lost when AOM quits."
    }

    /// The master preset could not be read at launch and no copy of it could
    /// be made, so AOM keeps it as it is for this session (3.4.0 audit).
    struct PresetWriteBlocked: LocalizedError {
        var errorDescription: String? {
            "The automations file could not be read and no copy of it could be made, so AOM does not overwrite it. "
                + "Free some disk space and reopen AOM."
        }
    }

    /// Throws instead of printing: a failed export used to look exactly like
    /// a successful one (found with audit 2026-10-28 F07).
    func exportPreset(_ preset: Preset, to url: URL) throws {
        let data = try PresetCodec.encode(preset, envelope: true)
        _ = try PresetCodec.decode(data)
        try data.write(to: url, options: .atomic)
    }

    func importPreset(from url: URL) throws -> Preset {
        let preset = try Self.decodePresetFile(url)
        _ = try Self.verifiedMasterData(preset)
        return preset
    }

    /// The confirmation must not accept a larger file than Restore can open.
    private static func decodePresetFile(_ url: URL, isOwn: Bool = false) throws -> Preset {
        // 7.27: bounded read; a huge file is refused instead of loaded whole.
        let data = try BoundedFileData.read(from: url, maximumBytes: 8 << 20)
        return try PresetCodec.decode(data, isOwn: isOwn)
    }

    /// Keeps the preset that is about to be replaced (import or restore), and
    /// the settings of this moment, as a safety snapshot in the backup folder,
    /// whether or not rolling backups are on. `protecting` (the backup being
    /// restored) is never pruned to make room. Returns the snapshot, or nil
    /// if it could not be written.
    @discardableResult
    func snapshotBeforeReplacing(_ preset: Preset, reason: String, directory: URL = PresetManager.backupDirectory,
                                 settings defaults: UserDefaults = .standard, protecting: URL? = nil) -> URL? {
        guard let data = try? Self.verifiedMasterData(preset) else { return nil }
        return Self.saveBackup(data: data, reason: reason, directory: directory, settings: defaults, protecting: protecting)
    }
}
