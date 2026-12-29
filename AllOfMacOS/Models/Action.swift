import AOMCore
import Foundation

enum ActionCategory: String, CaseIterable, Identifiable, Codable {
    case workflow = "Workflow"
    case windowManagement = "Window Management"
    case keyboardActions = "Keyboard"
    case applicationControl = "Application Control"
    case systemActions = "System Actions"
    case scriptExecution = "Script Execution"
    case mediaControls = "Media Controls"
    case mouseActions = "Mouse & Trackpad"
    case screenCapture = "Screen Capture"
    case clipboard = "Clipboard"
    // Added in 1.1.4. Appended so persisted/ordered lists of categories keep their meaning.
    case spacesMissionControl = "Spaces & Mission Control"
    case controlFlow = "Control Flow"
    case utilityActions = "Utility"

    var iconName: String {
        switch self {
        case .workflow: return "list.bullet.indent"
        case .windowManagement: return "macwindow.on.rectangle"
        case .keyboardActions: return "keyboard"
        case .applicationControl: return "app.badge"
        case .systemActions: return "gearshape"
        case .scriptExecution: return "terminal"
        case .mediaControls: return "play.circle"
        case .mouseActions: return "computermouse"
        case .screenCapture: return "camera.viewfinder"
        case .clipboard: return "doc.on.clipboard"
        case .spacesMissionControl: return "rectangle.3.group"
        case .controlFlow: return "arrow.triangle.2.circlepath"
        case .utilityActions: return "wrench.and.screwdriver"
        }
    }
}

enum ActionType: String, Codable, Identifiable, CaseIterable {
    case actionGroup = "Action Group"
    case ifElse = "If / Else"
    case setVariable = "Set Variable"
    case wait = "Wait"
    case triggerNamedTrigger = "Run Named Trigger"
    case showHUD = "Show HUD"
    case showCheatSheet = "Show Cheat Sheet"

    // Window Management
    case maximizeWindow = "Maximize Window"
    case minimizeWindow = "Minimize Window"
    case snapWindowLeft = "Snap Window Left Half"
    case snapWindowRight = "Snap Window Right Half"
    case snapWindowTopLeft = "Snap Window Top Left"
    case snapWindowTopRight = "Snap Window Top Right"
    case snapWindowBottomLeft = "Snap Window Bottom Left"
    case snapWindowBottomRight = "Snap Window Bottom Right"
    case centerWindow = "Center Window"
    case moveWindowNextMonitor = "Move Window to Next Monitor"
    case moveWindowPreviousMonitor = "Move Window to Previous Monitor"
    case moveWindowNextMonitorAndMaximize = "Move to Next Monitor and Maximize"
    case restoreWindowSize = "Restore Window Size"
    case undoWindowPlacement = "Undo Last Window Placement"
    case saveWindowLayout = "Save Window Layout"
    case restoreWindowLayout = "Restore Window Layout"
    case customSnapWindow = "Snap to Custom Area"
    case snapWindowLeftThird = "Snap Window Left Third"
    case snapWindowCenterThird = "Snap Window Center Third"
    case snapWindowRightThird = "Snap Window Right Third"
    case snapWindowLeftTwoThirds = "Snap Window Left Two Thirds"
    case snapWindowRightTwoThirds = "Snap Window Right Two Thirds"
    case snapWindowTopLeftSixth = "Snap Window Top Left Sixth"
    case snapWindowTopCenterSixth = "Snap Window Top Center Sixth"
    case snapWindowTopRightSixth = "Snap Window Top Right Sixth"
    case snapWindowBottomLeftSixth = "Snap Window Bottom Left Sixth"
    case snapWindowBottomCenterSixth = "Snap Window Bottom Center Sixth"
    case snapWindowBottomRightSixth = "Snap Window Bottom Right Sixth"
    case moveWindowLeft = "Move Window Left"
    case moveWindowRight = "Move Window Right"
    case moveWindowUp = "Move Window Up"
    case moveWindowDown = "Move Window Down"
    case bringWindowToFront = "Bring Window to Front"
    case focusWindowLeft = "Focus Window Left"
    case focusWindowRight = "Focus Window Right"
    case focusWindowUp = "Focus Window Above"
    case focusWindowDown = "Focus Window Below"
    case showPinnedWindowPicker = "Choose Window to Pin"
    case selectWindowToPin = "Select Window to Pin"
    case togglePinFrontWindow = "Pin / Unpin Front Window"
    case togglePinWindowUnderCursor = "Pin / Unpin Window Under Cursor"
    case unpinAllWindows = "Unpin All Windows"
    case maximizeWindowUnderCursor = "Maximize Window Under Cursor"
    case minimizeWindowUnderCursor = "Minimize Window Under Cursor"
    case closeWindowUnderCursor = "Close Window Under Cursor"

    // Mouse & Trackpad
    case leftClick = "Left Click"
    case rightClick = "Right Click"
    case middleClick = "Middle Click"
    case doubleLeftClick = "Double Left Click"
    case commandLeftClick = "Command + Left Click"
    case moveMouseToPosition = "Move Mouse To Position"
    case saveMousePosition = "Save Current Mouse Position"
    case restoreMousePosition = "Restore Saved Mouse Position"
    case startDrag = "Start Drag"
    case stopDrag = "Stop Drag"
    case scrollUp = "Scroll Up"
    case scrollDown = "Scroll Down"
    case scrollLeft = "Scroll Left"
    case scrollRight = "Scroll Right"

    // Keyboard Actions
    case sendKeyStroke = "Send Keyboard Shortcut"
    case typeText = "Type Text"
    case matchScreenImage = "Find Screen Image / Click Match"
    case pressAccessibilityElement = "Press Accessible UI Element"
    case setAccessibilityValue = "Set Accessible UI Value"

    // Application Control
    case activateApplication = "Activate Application"
    case launchApplication = "Launch Application"
    case quitApplication = "Quit Application"
    case forceQuitApplication = "Force Quit Application"
    case hideApplication = "Hide Application"
    case toggleApplication = "Toggle Application"

    // System Actions
    case sleepComputer = "Sleep Computer"
    case toggleKeepAwake = "Toggle Keep Awake"
    case muteFrontAppAudio = "Mute Front App Audio"
    case setAppVolume = "Set App Volume"
    case toggleAppMute = "Mute/Unmute App"
    case setAppAudioOutput = "Set App Audio Output"
    case toggleMuteAllApps = "Mute/Unmute All Apps"
    case showAudioMixer = "Show Audio Mixer"
    case showWindowSwitcher = "Show Window Switcher"
    case lockScreen = "Lock Screen"
    case toggleDarkMode = "Toggle Dark Mode"
    case toggleDoNotDisturb = "Toggle Do Not Disturb"
    case volumeUp = "Volume Up"
    case volumeDown = "Volume Down"
    case brightnessUp = "Brightness Up"
    case brightnessDown = "Brightness Down"
    case setSoundOutput = "Set Sound Output"
    case muteVolume = "Mute/Unmute"

    // Script Execution
    case runAppleScript = "Run AppleScript"
    case runShellScript = "Run Shell Script"
    case openURL = "Open URL"

    // Media Controls
    case playPause = "Play/Pause"
    case nextTrack = "Next Track"
    case previousTrack = "Previous Track"

    // Clipboard
    case showClipboardHistory = "Show Clipboard History"
    case showPasteStack = "Show Paste Stack"
    case pasteNextClipboardItem = "Paste Next Clipboard Item"
    case toggleClipboardRecording = "Pause / Resume Clipboard Recording"

    // Screen Capture
    case captureAllInOne = "All-in-One Capture"
    case captureActiveWindow = "Capture Active Window"
    case captureScrollingHorizontal = "Capture Horizontal Scrolling"
    case recordFullscreen = "Record Fullscreen"
    case pauseRecording = "Pause Screen Recording"
    case resumeRecording = "Resume Screen Recording"
    case stopRecording = "Stop Screen Recording"
    case restoreRecentlyClosedOverlay = "Restore Closed Capture Overlay"
    case captureArea = "Capture Area"
    case captureFullscreen = "Capture Fullscreen"
    case captureWindow = "Capture Window"
    case captureWindowUnderCursor = "Capture Window Under Cursor"
    case recordScreen = "Record Screen"
    case capturePreviousArea = "Capture Previous Area"
    case captureScrolling = "Capture Scrolling"
    case captureText = "Capture Text (OCR)"
    case captureTextWithLineBreaks = "Capture Text With Line Breaks"
    case captureTextWithoutLineBreaks = "Capture Text Without Line Breaks"
    case captureTextPreviousArea = "Capture Text From Previous Area"
    case captureAllDisplays = "Capture All Displays"
    case captureSelfTimer = "Capture With Self-Timer"
    case annotateLastCapture = "Annotate Last Capture"
    case pinLastCapture = "Pin Last Capture"
    case copyLastCapture = "Copy Last Capture"
    case saveLastCapture = "Save Last Capture"
    case ocrLastCapture = "Copy Text From Last Capture"
    case openCaptureHistory = "Open Capture History"
    case unpinAllCaptures = "Unpin All Captures"
    case toggleCaptureOverlay = "Toggle Quick Access Overlay"

    // MARK: Added in 1.1.4 (BTT action parity). Raw values are persisted strings.

    // Window Management
    case snapWindowTopHalf = "Snap Window Top Half"
    case snapWindowBottomHalf = "Snap Window Bottom Half"
    case moveResizeWindow = "Move / Resize Window"
    case toggleFullscreenWindow = "Toggle Fullscreen"
    case zoomWindow = "Zoom Window"
    case closeWindow = "Close Window"
    case startMovingWindow = "Start Moving Window"
    case stopMovingWindow = "Stop Moving Window"
    case toggleMovingWindow = "Toggle Moving Window"
    case startResizingWindow = "Start Resizing Window"
    case stopResizingWindow = "Stop Resizing Window"
    case toggleResizingWindow = "Toggle Resizing Window"

    // Spaces & Mission Control
    case switchSpaceLeft = "Switch Space Left"
    case switchSpaceRight = "Switch Space Right"
    case switchToDesktop = "Switch to Desktop"
    case moveWindowToPreviousSpace = "Move Window to Previous Space"
    case moveWindowToNextSpace = "Move Window to Next Space"
    case moveWindowToDesktop = "Move Window to Desktop"
    case missionControl = "Mission Control"
    case appExpose = "Application Exposé"
    case showDesktop = "Show Desktop"

    // Application Control
    case hideOtherApps = "Hide Other Apps"

    // Mouse & Trackpad
    case ctrlLeftClick = "Control + Left Click"
    case optionLeftClick = "Option + Left Click"
    case shiftLeftClick = "Shift + Left Click"
    case cmdDoubleClick = "Command + Double Click"
    case customClick = "Custom Click"
    case scrollCustom = "Scroll (Custom)"
    case moveMouseRelative = "Move Mouse Relative"

    // Keyboard
    case pasteString = "Paste String"
    case pressFunctionKey = "Press Function Key"
    case modifierKeyDown = "Hold Modifier Key Down"
    case modifierKeyUp = "Release Modifier Key"
    case allModifiersUp = "Release All Modifier Keys"
    case toggleCapsLock = "Toggle Caps Lock"
    case pressPageUp = "Press Page Up"
    case pressPageDown = "Press Page Down"
    case pressHome = "Press Home"
    case pressEnd = "Press End"
    case pressArrowKey = "Press Arrow Key"
    case pressContextMenuKey = "Press Context Menu Key"

    // System Actions
    case startScreenSaver = "Start Screen Saver"
    case emptyTrash = "Empty Trash"
    case sleepDisplay = "Sleep Display"
    case logOut = "Log Out"
    case toggleHiddenFiles = "Show/Hide Hidden Files"
    case openNotificationCenter = "Open Notification Center"
    case openControlCenter = "Open Control Center"
    case setVolume = "Set Volume"
    case setBrightness = "Set Brightness"
    case toggleMuteMicrophone = "Mute/Unmute Microphone"
    case startDictation = "Start Dictation"
    case startAOMDictation = "Start AOM Dictation"
    case stopAOMDictation = "Stop AOM Dictation"
    case compressFiles = "Compress Media or PDF"

    // Utility
    case playSoundFile = "Play Sound File"
    case speakText = "Speak Text"
    case showNotification = "Show Notification"
    case copyTextToClipboard = "Copy Text to Clipboard"
    case openFileOrFolder = "Open File or Folder"
    case revealInFinder = "Reveal in Finder"

    // Script Execution
    case runAppleShortcut = "Run Apple Shortcut"
    case runJavaScript = "Run JavaScript (JXA)"
    case runSwiftScript = "Run Swift Script"
    case showFloatingMenu = "Show Floating Menu"
    case hideFloatingMenus = "Hide Floating Menus"
    case editFloatingMenus = "Edit Floating Menus & Widgets"

    // Control Flow
    case repeatLoop = "Repeat N Times"
    case breakLoop = "Break Loop"
    case cycleActions = "Cycle Through Actions"
    case toggleOnOff = "Toggle On/Off"
    case increaseVariable = "Increase Variable"
    case decreaseVariable = "Decrease Variable"
    case askForInput = "Ask For Input"
    case debounce = "Debounce"
    case stopAllSequences = "Stop All Running Sequences"
    case enableTrigger = "Enable Trigger"
    case disableTrigger = "Disable Trigger"
    case waitFor = "Wait For…"
    case disableTriggersForSeconds = "Disable Triggers For X Seconds"
    case resumeTriggers = "Resume Triggers"

    // MARK: Added in 3.1.0 (BetterTouchTool / Paste / CleanShot parity). Raw values are persisted strings.

    // Selected text
    case saveSelectedText = "Save Selected Text to Variable"
    case transformSelectedText = "Transform Selected Text"
    case searchSelectedText = "Search Web for Selected Text"
    case speakSelectedText = "Speak Selected Text"
    // Clipboard
    case pasteClipboardItem = "Paste Clipboard History Item"
    case transformClipboardText = "Transform Clipboard Text"
    case saveClipboard = "Save Clipboard Contents"
    case restoreClipboard = "Restore Clipboard Contents"
    case clearClipboard = "Clear Clipboard"
    // Menus and apps
    case chooseMenuItem = "Choose Menu Bar Item"
    case showContextMenu = "Show Context Menu"
    case activatePreviousApp = "Activate Previous App"
    case quitAppUnderCursor = "Quit App Under Cursor"
    case hideAppUnderCursor = "Hide App Under Cursor"
    // Windows
    case activateWindowByTitle = "Activate Window by Title"
    case minimizeAppWindows = "Minimize All Windows of Front App"
    case gatherWindowsToPointerDisplay = "Gather Windows to Pointer Display"
    case tileFrontWindowsSideBySide = "Tile Two Front Windows Side by Side"
    // System
    case switchInputSource = "Switch Keyboard Input Source"
    case setSoundInput = "Set Sound Input"
    case toggleDisplayMirroring = "Toggle Display Mirroring"
    case setDisplayInputSource = "Switch Display Input Source (DDC)"
    case toggleXDRBrightness = "Toggle XDR Extra Brightness"
    case ejectAllDisks = "Eject All Disks"
    case toggleDockAutoHide = "Toggle Dock Auto-Hide"
    case bluetoothDevice = "Connect / Disconnect Bluetooth Device"
    case setWiFiPower = "Turn Wi-Fi On / Off"
    case setBluetoothPower = "Turn Bluetooth On / Off"
    case setAirplaneMode = "Turn Airplane Mode On / Off"
    case dismissNotifications = "Dismiss All Notifications"
    case showEmojiPicker = "Show Emoji & Symbols"
    // 7.6 (Codex M08, M12)
    case showMenuBarStrip = "Show Menu Bar Strip"
    // Utility
    case recognizeScreenText = "Find Text on Screen (OCR)"
    case sendMIDI = "Send MIDI Message"
    case sendOSC = "Send OSC Message"
    case pickScreenColor = "Pick Color from Screen"
    case hapticFeedback = "Haptic Feedback"
    case postDistributedNotification = "Post Distributed Notification"
    // Screen capture
    case restartRecording = "Restart Screen Recording"
    // 7.22 (DeepSeek 7.21 report)
    case runScene = "Run Scene"
    case convertKeyboardLayout = "Fix Korean/English Typing"
    // 7.28 (DeepSeek roadmap-16)
    case toggleWindowDimming = "Dim Behind Front Window"
    case toggleScreenDrawing = "Draw on Screen"
    case toggleSpotlightPointer = "Spotlight Pointer"
    case toggleHighlightPointer = "Highlight Pointer"
    case toggleMagnifierPointer = "Magnifier Lens"
    // 9.5
    case togglePressedKeys = "Show Pressed Keys"
    case goToWorkspace = "Go to Workspace"
    case sendWindowToWorkspace = "Send Window to Workspace"
    case clearScreenDrawing = "Clear Screen Drawing"
    case toggleScratchpad = "Show/Hide Scratchpad"
    case newScratchNoteFromClipboard = "New Scratch Note from Clipboard"
    case showTwoFactorCodes = "Show 2FA Codes"
    case linkCurrentItem = "Link Current Item"
    case showLinkedItems = "Show Linked Items"
    case showBluetoothBatteries = "Show Bluetooth Batteries"
    case showNetworkConnections = "Show Network Connections"
    // 7.29 (DeepSeek R1, R3, R4)
    case openArchives = "Open Archives"
    case convertMedia = "Convert Media"
    case compareFiles = "Compare Files"

    var category: ActionCategory { metadata.category }

    var iconName: String { metadata.symbol }

    /// Actions that hold a nested list of steps. AppState/ActionTree consult this
    /// instead of hard-coding group and If/Else.
    var canContainChildren: Bool {
        switch self {
        case .actionGroup, .ifElse, .repeatLoop, .cycleActions, .toggleOnOff: return true
        default: return false
        }
    }
    /// Only these may also hold an Else/second list.
    var canContainElseChildren: Bool { self == .ifElse || self == .toggleOnOff }

    static func actionsForCategory(_ category: ActionCategory) -> [ActionType] {
        allCases.filter { $0.category == category }
    }

    /// The one-line explanation shown above a capture action's parameters.
    ///
    /// These live next to the enum rather than in the view so the wording stays
    /// with the behaviour it describes.
    static func describeCaptureAction(_ type: ActionType) -> String {
        switch type {
        case .captureAllInOne: return "Opens the combined capture, text, scrolling and recording selector."
        case .captureActiveWindow: return "Captures the active application window."
        case .captureScrollingHorizontal: return "Stitches a horizontally scrolling region."
        case .recordFullscreen: return "Starts recording the display under the pointer."
        case .pauseRecording: return "Pauses the current recording."
        case .resumeRecording: return "Resumes a paused recording."
        case .stopRecording: return "Finishes and saves the current recording."
        case .restoreRecentlyClosedOverlay: return "Restores the most recently closed capture overlay."
        case .restartRecording: return "Discards the current recording and starts again in the same region."
        case .captureArea: return "Dims the screen and lets you drag out a region to capture."
        case .captureFullscreen: return "Captures the display the pointer is on, with no selection step."
        case .captureWindow: return "Shows a grid of open windows to pick from."
        case .captureWindowUnderCursor: return "Captures the frontmost window under the pointer."
        case .recordScreen: return "Records a selected area of the screen to an MP4 video."
        case .capturePreviousArea: return "Re-captures the last region you dragged, without asking again."
        case .captureScrolling: return "Captures a region that scrolls, stitching the frames into one tall image."
        case .captureAllDisplays: return "Captures every connected display as a separate image."
        case .captureText, .captureTextWithLineBreaks, .captureTextWithoutLineBreaks:
            return "Reads text out of a region you select and copies it to the clipboard."
        case .captureTextPreviousArea: return "Reads text out of the last region you dragged, without asking again, and copies it."
        case .captureSelfTimer: return "Select an area or window to start the countdown, or press Esc to cancel."
        case .annotateLastCapture: return "Opens the annotate editor on the most recent capture."
        case .pinLastCapture: return "Floats the most recent capture on top of every window."
        case .copyLastCapture: return "Puts the most recent capture on the clipboard as an image."
        case .saveLastCapture: return "Writes the most recent capture to disk and reveals it in Finder."
        case .ocrLastCapture: return "Reads text out of the most recent capture and copies it."
        case .openCaptureHistory: return "Shows the captures from this session so a closed overlay can be recovered."
        case .unpinAllCaptures: return "Removes every pinned capture from the screen."
        case .toggleCaptureOverlay: return "Turns the floating capture thumbnail on or off."
        default: return type.rawValue
        }
    }
}

struct TriggerAction: Identifiable, Codable, Hashable {
    let id: UUID
    var actionType: ActionType
    var parameters: ActionParameters
    private var enabled: Bool
    var isEnabled: Bool {
        get { !isRetired && enabled }
        set { if !isRetired { enabled = newValue } }
    }

    // Keep the entire original object separate from executable parameters.
    // In particular an old label, delay or script must never become active.
    private enum CodingKeys: String, CodingKey { case id, actionType, isEnabled, parameters }
    private static let retiredNames: Set<String> = [
        "Launchpad",
    ]
    fileprivate var retiredFields: [String: SavedTriggerBinding.JSON]?
    var isRetired: Bool { retiredFields != nil }
    var storedName: String {
        if case .text(let name)? = retiredFields?["actionType"] { return name }
        return actionType.rawValue
    }
    var storedEnabled: Bool { enabled }
    var retiredParameters: SavedTriggerBinding.JSON? { retiredFields?["parameters"] }

    // A normalized database row has only four fields and a canonical UUID.
    // Preserve an exceptional original in the gesture template for recovery.
    var needsOriginalRow: Bool {
        guard let fields = retiredFields else { return false }
        return fields.count != 4 || fields["id"] != .text(id.uuidString)
    }

    func encode(to encoder: Encoder) throws {
        if let retiredFields {
            try retiredFields.encode(to: encoder)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(actionType, forKey: .actionType)
        try container.encode(enabled, forKey: .isEnabled)
        try container.encode(parameters, forKey: .parameters)
    }

    init(actionType: ActionType, parameters: ActionParameters = ActionParameters()) {
        self.id = UUID()
        self.actionType = actionType
        self.enabled = true
        self.parameters = parameters
    }

    /// 7.65: an action whose feature was removed (Start / Stop Meeting
    /// Recording) opens as a HUD that names it, so the preset around it still loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        enabled = try container.decode(Bool.self, forKey: .isEnabled)
        let raw = try container.decode(String.self, forKey: .actionType)
        if Self.retiredNames.contains(raw) {
            // The legacy fallback type is only a placeholder. Unlike earlier
            // removals, these steps cannot run or be converted to HUD messages.
            actionType = .showHUD
            parameters = ActionParameters()
            retiredFields = try [String: SavedTriggerBinding.JSON](from: decoder)
            return
        }
        parameters = try container.decode(ActionParameters.self, forKey: .parameters)
        if let type = ActionType(rawValue: raw) {
            actionType = type
        } else {
            actionType = .showHUD
            parameters.hudText = "“\(raw)” \(Self.removedSuffix)"
        }
    }

    private static let removedSuffix = "is no longer in All of MacOS"

    /// 7.65.1 (7.65 review): how many of `actions`, the blocks inside them
    /// included, were kept as a HUD because their feature was removed —
    /// an import says so instead of changing them without a word.
    static func removedCount(in actions: [TriggerAction]) -> Int {
        actions.reduce(0) { total, action in
            let removed = action.actionType == .showHUD && action.parameters.hudText?.hasSuffix(removedSuffix) == true
            return total + (removed ? 1 : 0) + removedCount(in: action.parameters.children ?? [])
                + removedCount(in: action.parameters.elseChildren ?? [])
        }
    }
}

struct ActionParameters: Codable, Hashable {
    /// MCCS VCP 0x60 display input code (0x11=HDMI 1, 0x0F=DisplayPort).
    var displayInputCode: Int?
    var windowLayoutName: String?
    var namedTriggerName: String?
    /// 7.22 Run Scene: the scene's id, with its name as a fallback when the
    /// id no longer exists (a scene re-created under the same name).
    var sceneID: String?
    var sceneName: String?
    var hudText: String?
    var minimumBatteryPercent: Int?
    var maximumBatteryPercent: Int?
    var minimumDisplayCount: Int?
    var maximumDisplayCount: Int?
    var powerSource: String? // ac or battery; nil = any
    var label: String?
    var notes: String?
    var children: [TriggerAction]?
    var elseChildren: [TriggerAction]?
    var variableName: String?
    var variableValue: String?
    var conditionKind: String? // variable, app, window, mouseX, mouseY
    var conditionOperator: String? // equals, notEquals, contains, regex, greater, less
    var conditionValue: String?
    var windowTitleRegex: String?
    var snapX: Double? // normalized within visible display area
    var snapY: Double?
    var snapWidth: Double?
    var snapHeight: Double?
    var snapDisplay: String? // current, primary, next
    var repeatCount: Int?
    var repeatIntervalMs: Int?
    var delayAfterMs: Int?
    var waitMs: Int?
    var continueOnFailure: Bool?
    /// 9.4 (U15): `levelPercent` of an app's volume is on the scale by ear. A
    /// step from before has a part of the gain, and sounds as it did.
    var volumeByEar: Bool?
    /// 9.4: once more, two seconds later; then it stops.
    var retriesOnFailure: Bool?
    var onlyAppBundleID: String?
    var windowTitleContains: String?
    var useCurrentWindow: Bool?
    var text: String?
    /// Delay between individual keystrokes. Missing values use 20 ms.
    var typingIntervalMs: Int?
    /// 8.18 (spec U05): Type Text types this login Keychain item's value
    /// instead of `text`; the preset keeps only the name.
    var keychainItem: String?
    /// 8.18: Touch ID (or the login password) before a Keychain item is typed.
    var keychainRequiresAuth: Bool?
    /// Keep Awake: minutes before the assertion auto-releases. nil = until turned off.
    var keepAwakeMinutes: Double?
    /// Keep Awake: also keep the display from idling to sleep.
    var keepDisplayOn: Bool?
    var applicationPath: String?
    var applicationName: String?
    var scriptContent: String?
    /// Captures stdout plus exit status and timeout in <name>, <name>_exitCode, <name>_timedOut.
    var scriptResultVariable: String?
    var targetApplicationBundleID: String?
    var imageTemplatePath: String?
    var imageMatchThreshold: Double?
    var imageMatchClick: Bool?
    var imageMatchVariable: String?
    var uiElementTitle: String?
    var uiElementIdentifier: String?
    var uiElementRole: String?
    var uiElementValue: String?
    var floatingMenuName: String?
    var url: String?
    var shortcutKeyCode: UInt16?
    var shortcutModifiers: UInt?
    var delayBeforeMs: Int?
    var audioOutputName: String?
    /// Normalized to the pointer display's visible frame, y from the top.
    var mouseX: Double?
    var mouseY: Double?
    /// 7.25 (recorded clicks): mouseX/Y are in this display's visible frame
    /// (CGDirectDisplayID), not the one under the pointer when it replays.
    var mouseDisplayID: UInt32?
    /// 7.25 (recorded clicks): mouseX/Y are in the front window's frame, so
    /// the click lands on the same spot wherever the window is now.
    var mouseRelativeToWindow: Bool?
    var scrollAmount: Int?
    var audioOutputUID: String?
    var volumeStepPercent: Double?
    var scriptTimeoutSeconds: Double?
    /// Seconds to wait before a capture, for the self-timer action.
    var selfTimerSeconds: Int?
    /// Whether OCR keeps the visual line structure. Absent means the global
    /// setting applies, so an old preset follows the preference rather than
    /// being frozen to whatever it was when the action was created.
    var ocrKeepsLineBreaks: Bool?

    // MARK: Added in 1.1.4. Every field is optional so older presets decode unchanged.

    /// Window actions: "focused" (default) or "underCursor".
    var windowTarget: String?
    /// Move / Resize Window. Unit is "percent" or "pixels"; percentages are of the
    /// target display's visible area. Anchor names the window/screen reference point.
    var moveResizeUnit: String?
    var moveResizeAnchor: String? // topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight
    var moveResizeX: Double?
    var moveResizeY: Double?
    var moveResizeWidth: Double?  // nil keeps the window's current width
    var moveResizeHeight: Double? // nil keeps the window's current height
    /// Move/resize-with-pointer safety timeout in seconds.
    var windowDragTimeoutSeconds: Double?
    /// 1…9 for Switch to Desktop.
    var desktopNumber: Int?

    var clickButton: Int?          // 0 left, 1 right, 2 middle, 3… other
    var clickCount: Int?           // 1…3
    var clickModifiers: UInt?      // NSEvent.ModifierFlags raw value
    var modifierKey: String?       // command, option, shift, control, fn (+ "right" prefix variants)
    var functionKeyNumber: Int?    // 1…20
    var keyRepeatCount: Int?       // 1…100
    var arrowDirection: String?    // up, down, left, right
    var scrollDirection: String?   // up, down, left, right
    var scrollUnit: String?        // lines, pixels
    var scrollDurationMs: Int?     // 0 = a single burst; otherwise spread over this time
    var mouseDeltaX: Double?
    var mouseDeltaY: Double?

    /// Destructive actions ask first unless this is explicitly false. nil means "ask".
    var requiresConfirmation: Bool?
    /// 0…100, used by Set Volume and Set Brightness (and Play Sound File volume).
    var levelPercent: Double?
    var filePath: String?
    var speechRate: Double?        // 0…1, AVSpeechUtterance scale
    var speechVoiceID: String?
    var notificationTitle: String?
    var shortcutName: String?

    var loopCount: Int?            // Repeat N Times
    var cycleResetSeconds: Double? // Cycle Through Actions: restart from step 1 after idle time
    var variableStep: Double?      // Increase / Decrease Variable
    var inputPrompt: String?       // Ask For Input
    var triggerSelector: String?   // Enable/Disable Trigger: trigger name or UUID
    /// Wait For…: appRunning, appFrontmost, fileExists, clipboardChange.
    var waitCondition: String?
    var waitTarget: String?
    var waitTimeoutMs: Int?
    var waitContinueOnTimeout: Bool?
    /// Disable Triggers For X Seconds.
    var pauseSeconds: Double?

    // MARK: Added in 3.1.0 (parity actions). Optional so older presets decode unchanged.

    /// Transform Selected / Clipboard Text: a `TextTransform` raw value.
    var textTransform: String?
    /// Choose Menu Bar Item: "File > Export > PDF…".
    var menuPath: String?
    /// Paste Clipboard History Item: 1 is the most recent item.
    var clipboardItemIndex: Int?
    /// Paste Clipboard History Item: a pinboard name; nil means the whole history.
    var pinboardName: String?
    var pastePlainText: Bool?
    /// Activate Window by Title. Separate from `windowTitleContains`, which is
    /// a run-only-when filter on the frontmost window.
    var windowTitleQuery: String?
    /// Switch Keyboard Input Source: TIS identifier or name; nil selects the next source.
    var inputSourceID: String?
    var audioInputUID: String?
    /// Bluetooth device name or address (xx-xx-xx-xx-xx-xx).
    var bluetoothDevice: String?
    /// "toggle" (default), "on" or "off": Wi-Fi, Dock auto-hide, Bluetooth connection.
    var switchMode: String?
    /// Send MIDI Message: noteOn, noteOff, controlChange or programChange.
    var midiMessage: String?
    var midiChannel: Int?   // 1…16
    var midiNumber: Int?    // note, controller or program, 0…127
    var midiValue: Int?     // velocity or controller value, 0…127
    var oscHost: String?
    var oscPort: Int?
    var oscAddress: String?
    var notificationName: String?
    /// Haptic Feedback: generic, alignment or levelChange.
    var hapticPattern: String?

    init() {}
}

/// Ordered value tree. Parentage is structural; duplicated groups get fresh IDs recursively.
enum ActionTree {
    /// 7.36 (UX-08): which list of an If/Else (or Toggle On/Off) a step is in.
    enum Branch: Equatable { case then, otherwise }

    struct Row: Identifiable {
        let action: TriggerAction
        let depth: Int
        let isElse: Bool
        /// Set for the steps of a two-list container: Then or Else.
        let branch: Branch?
        init(action: TriggerAction, depth: Int, isElse: Bool = false, branch: Branch? = nil) {
            self.action = action; self.depth = depth; self.isElse = isElse; self.branch = branch
        }
        var id: UUID { action.id }
    }
    static func rows(_ actions: [TriggerAction], depth: Int = 0, isElse: Bool = false, branch: Branch? = nil) -> [Row] {
        actions.flatMap { action -> [Row] in
            let twoLists = action.actionType.canContainElseChildren
            return [Row(action: action, depth: depth, isElse: isElse, branch: branch)]
                + rows(action.parameters.children ?? [], depth: depth + 1, branch: twoLists ? .then : nil)
                + rows(action.parameters.elseChildren ?? [], depth: depth + 1, isElse: true, branch: twoLists ? .otherwise : nil)
        }
    }

    /// List-level policy checks must cover both branches, including disabled
    /// steps. Stop at the first match without building rows or reading payloads.
    static func contains(_ type: ActionType, in actions: [TriggerAction]) -> Bool {
        for action in actions {
            if action.actionType == type { return true }
            if let children = action.parameters.children, contains(type, in: children) { return true }
            if let other = action.parameters.elseChildren, contains(type, in: other) { return true }
        }
        return false
    }

    /// The container a step is in and which of its lists, nil at the top.
    static func parent(of id: UUID, in actions: [TriggerAction]) -> (container: UUID, branch: Branch)? {
        for action in actions {
            if action.parameters.children?.contains(where: { $0.id == id }) == true { return (action.id, .then) }
            if action.parameters.elseChildren?.contains(where: { $0.id == id }) == true { return (action.id, .otherwise) }
            if let found = parent(of: id, in: action.parameters.children ?? []) { return found }
            if let found = parent(of: id, in: action.parameters.elseChildren ?? []) { return found }
        }
        return nil
    }

    /// 9.3.1: what the two lists around a step are called, and what holds them.
    /// Those of a Toggle On/Off are On and Off, as its own menu says; its steps
    /// read "Then" and "Else", and could be moved "Out of the If".
    static func listNames(around id: UUID, in actions: [TriggerAction]) -> (then: String, otherwise: String, container: String) {
        guard let place = parent(of: id, in: actions),
              rows(actions).first(where: { $0.id == place.container })?.action.actionType == .toggleOnOff else { return ("Then", "Else", "If") }
        return ("On", "Off", "Toggle")
    }

    /// 7.36 (UX-08): moves a step of an If/Else to the end of its other list
    /// (Then ↔ Else); nil when it isn't in a two-list container.
    static func movedToOtherBranch(_ actions: [TriggerAction], step id: UUID) -> [TriggerAction]? {
        guard let place = parent(of: id, in: actions),
              let moving = rows(actions).first(where: { $0.id == id })?.action else { return nil }
        var copy = actions
        let removed = edit(&copy, id: id) { list, index in list.remove(at: index) }
        let added = edit(&copy, id: place.container) { list, index in
            guard list[index].actionType.canContainElseChildren else { return }
            if place.branch == .then {
                list[index].parameters.elseChildren = (list[index].parameters.elseChildren ?? []) + [moving]
            } else {
                list[index].parameters.children = (list[index].parameters.children ?? []) + [moving]
            }
        }
        guard removed, added, copy != actions,
              rows(copy).contains(where: { $0.id == id }) else { return nil }
        return copy
    }

    /// 7.36 (UX-08): moves a step out of its container, right after it.
    static func movedOutOfContainer(_ actions: [TriggerAction], step id: UUID) -> [TriggerAction]? {
        guard let place = parent(of: id, in: actions),
              let moving = rows(actions).first(where: { $0.id == id })?.action else { return nil }
        var copy = actions
        guard edit(&copy, id: id, change: { list, index in list.remove(at: index) }),
              edit(&copy, id: place.container, change: { list, index in list.insert(moving, at: index + 1) }) else { return nil }
        return copy
    }
    static func edit(_ actions: inout [TriggerAction], id: UUID, change: (inout [TriggerAction], Int) -> Void) -> Bool {
        if let i = actions.firstIndex(where: { $0.id == id }) { change(&actions, i); return true }
        for i in actions.indices {
            if var children = actions[i].parameters.children, edit(&children, id: id, change: change) {
                actions[i].parameters.children = children; return true
            }
            if var alternate = actions[i].parameters.elseChildren, edit(&alternate, id: id, change: change) {
                actions[i].parameters.elseChildren = alternate; return true
            }
        }
        return false
    }
    static func duplicate(_ action: TriggerAction) -> TriggerAction {
        var copy = TriggerAction(actionType: action.actionType, parameters: action.parameters)
        copy.isEnabled = action.storedEnabled
        if var fields = action.retiredFields {
            fields["id"] = .text(copy.id.uuidString)
            copy.retiredFields = fields
        }
        copy.parameters.children = action.parameters.children.map { $0.map(duplicate) }
        copy.parameters.elseChildren = action.parameters.elseChildren.map { $0.map(duplicate) }
        return copy
    }

    static func problem(_ actions: [TriggerAction]) -> String? {
        var ids = Set<UUID>(); var count = 0
        func inspect(_ list: [TriggerAction], _ depth: Int, _ multiplier: Int) -> String? {
            guard depth <= 8 else { return "Groups can be nested at most 8 levels." }
            for action in list {
                guard ids.insert(action.id).inserted else { return "Action identifiers must be unique." }
                let p = action.parameters; let repeats = p.repeatCount ?? 1
                if let name = p.windowLayoutName, name.count > 128 { return "Layout names must be at most 128 characters." }
                guard (1...100).contains(repeats) else { return "Repeat count must be 1–100." }
                if let loops = p.loopCount, !(1...100).contains(loops) { return "Loop count must be 1–100." }
                let loopFactor = action.actionType == .repeatLoop ? (p.loopCount ?? 2) : 1
                // 7.27: overflow-checked, though `count` caps it (≤ 1,000 × 100 per level).
                let (cost, overflow) = multiplier.multipliedReportingOverflow(by: repeats)
                guard !overflow else { return "A sequence can contain at most 1,000 expanded steps." }
                count += cost
                guard count <= 1000 else { return "A sequence can contain at most 1,000 expanded steps." }
                for delay in [p.delayBeforeMs, p.delayAfterMs, p.repeatIntervalMs, p.waitMs].compactMap({ $0 }) {
                    guard (0...60000).contains(delay) else { return "Timing must be between 0 and 60,000 ms." }
                }
                for percent in [p.minimumBatteryPercent, p.maximumBatteryPercent].compactMap({ $0 }) {
                    guard (0...100).contains(percent) else { return "Battery percentage must be 0–100." }
                }
                for count in [p.minimumDisplayCount, p.maximumDisplayCount].compactMap({ $0 }) {
                    guard (1...32).contains(count) else { return "Display count must be 1–32." }
                }
                if (p.minimumBatteryPercent ?? 0) > (p.maximumBatteryPercent ?? 100) || (p.minimumDisplayCount ?? 1) > (p.maximumDisplayCount ?? 32) { return "Condition minimum cannot exceed maximum." }
                if let source = p.powerSource, !["ac", "battery"].contains(source) { return "Unknown power source." }
                if let timeout = p.scriptTimeoutSeconds, !timeout.isFinite || !(0.1...120).contains(timeout) { return "Script timeout must be 0.1–120 seconds." }
                if let children = p.children, !children.isEmpty {
                    guard action.actionType.canContainChildren else { return "Only groups, If/Else, loops, cycles and toggles may contain child actions." }
                    if let error = inspect(children, depth + 1, cost * loopFactor) { return error }
                }
                if let alternate = p.elseChildren, !alternate.isEmpty {
                    guard action.actionType.canContainElseChildren else { return "Only If/Else and Toggle On/Off may contain a second action list." }
                    if let error = inspect(alternate, depth + 1, cost) { return error }
                }
                if let error = ActionParameterValidation.problem(for: action) { return error }
                if [.setVariable, .increaseVariable, .decreaseVariable, .askForInput, .saveSelectedText].contains(action.actionType)
                    || action.actionType == .ifElse && (p.conditionKind ?? "variable") == "variable" {
                    // Legacy/incomplete actions can omit the name entirely; the
                    // runner and preset codec must still accept these drafts.
                    // If an explicit name was supplied, reject empty/invalid text.
                    if let rawName = p.variableName {
                        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                        // 7.27: ASCII, the rule WorkflowVariables enforces; a name
                        // like "점수" passed here and then could never be stored.
                        guard WorkflowVariables.isValid(name: name) else {
                            return "Variable names use ASCII letters, digits or underscores (at most 64)."
                        }
                    }
                }
                if action.actionType == .customSnapWindow {
                    guard WindowGeometry.normalizedRect(x: p.snapX ?? 0, y: p.snapY ?? 0, width: p.snapWidth ?? 0.5, height: p.snapHeight ?? 1) != nil,
                        ["current", "primary", "next", "pointer"].contains(p.snapDisplay ?? "current") else { return "Custom snap area must fit within display (0–100%)." }
                }
                if let pattern = p.windowTitleRegex, !pattern.isEmpty, (pattern.count > 256 || AOMRegexCache.regex(pattern) == nil) { return "Invalid window title regex." }
                if let pattern = p.windowTitleRegex, AOMRegexCache.isRisky(pattern) { return "This window title regex repeats a repeated group, which can take very long to match; simplify it." }
            }
            return nil
        }
        return inspect(actions, 0, 1)
    }

    /// 9.3.1: what the first step that would run still lacks. Its automation is
    /// kept as it is, and doesn't run.
    static func missing(_ actions: [TriggerAction]) -> String? {
        for action in actions where action.isEnabled {
            if let what = ActionParameterValidation.missing(for: action)
                ?? missing(action.parameters.children ?? []) ?? missing(action.parameters.elseChildren ?? []) { return what }
        }
        return nil
    }
}

extension TriggerAction {
    var displayName: String {
        if isRetired { return "No longer in AOM" }
        let name = parameters.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? actionType.rawValue : name
    }

    /// The same step doing something else, with that action's own options.
    /// 9.3.1: the steps inside stay where the new action can hold them: a group
    /// made into Repeat N Times lost them all.
    func changed(to type: ActionType) -> TriggerAction {
        var step = self
        step.retiredFields = nil
        step.actionType = type
        step.parameters = type.defaultParameters
        if type.canContainChildren { step.parameters.children = parameters.children }
        if type.canContainElseChildren { step.parameters.elseChildren = parameters.elseChildren }
        return step
    }
}
