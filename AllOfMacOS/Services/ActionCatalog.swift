import Foundation

/// Human-readable metadata for every action: a one-line description for the
/// action picker, a parameter hint, and the safety classification used by the
/// executor and the editor. Kept apart from the enum so the wording and the
/// validation live in one reviewable place.
extension ActionType {
    /// One line shown under the action's name in the picker and in the editor.
    var description: String { metadata.description }

    /// What the action needs configured, for the picker's detail line.
    var parameterHint: String {
        switch self {
        case .moveResizeWindow: return "Unit, anchor, X/Y, width/height, display, window"
        case .switchToDesktop, .moveWindowToDesktop: return "Desktop number 1–9"
        case .goToWorkspace, .sendWindowToWorkspace: return "Workspace number 1–9"
        case .customClick: return "Button, click count, modifiers"
        case .scrollCustom: return "Direction, amount, unit, duration"
        case .moveMouseRelative: return "Δx, Δy in points"
        case .pasteString, .typeText, .copyTextToClipboard, .speakText: return "Text"
        case .pressFunctionKey: return "F1–F20"
        case .modifierKeyDown, .modifierKeyUp: return "Modifier key"
        case .pressArrowKey: return "Direction, repeat count"
        case .setVolume, .setBrightness: return "0–100 %"
        case .playSoundFile, .openFileOrFolder, .revealInFinder: return "File path"
        case .showNotification: return "Title, message"
        case .runAppleShortcut: return "Shortcut name"
        case .runJavaScript, .runAppleScript, .runShellScript, .runSwiftScript: return "Script, timeout, output variable"
        case .showFloatingMenu: return "Saved menu name or UUID"
        case .emptyTrash, .logOut: return "Confirmation (on by default)"
        case .repeatLoop: return "Count 1–100, inner actions"
        case .cycleActions: return "Inner actions, optional reset time"
        case .toggleOnOff: return "On list, Off list"
        case .increaseVariable, .decreaseVariable: return "Variable, step"
        case .askForInput: return "Prompt, variable"
        case .debounce: return "Delay in ms (use Restart policy)"
        case .enableTrigger, .disableTrigger: return "Trigger name or UUID"
        case .waitFor: return "Condition, target, timeout"
        case .disableTriggersForSeconds: return "Seconds"
        case .startMovingWindow, .toggleMovingWindow, .startResizingWindow, .toggleResizingWindow: return "Safety timeout"
        case .ifElse: return "Condition, then / else actions"
        case .setVariable: return "Variable, value"
        case .wait: return "Milliseconds"
        case .sendKeyStroke: return "Recorded shortcut"
        case .customSnapWindow: return "Area, display"
        case .saveSelectedText, .pickScreenColor: return "Variable"
        case .transformSelectedText, .transformClipboardText: return "Transform"
        case .searchSelectedText: return "Search URL with {query}"
        case .pasteClipboardItem: return "Item number, pinboard, plain text"
        case .chooseMenuItem: return "Menu path, app"
        case .activateWindowByTitle: return "Title text, app"
        case .switchInputSource: return "Input source (or next)"
        case .setDisplayInputSource: return "Monitor input (HDMI / DP / USB-C)"
        case .setSoundInput: return "Input device"
        case .bluetoothDevice: return "Device, connect / disconnect"
        case .setWiFiPower, .toggleDockAutoHide: return "On, off or toggle"
        case .recognizeScreenText: return "Text to find, variable, click"
        case .sendMIDI: return "Message, channel, number, value"
        case .sendOSC: return "Host, port, address, arguments"
        case .hapticFeedback: return "Pattern"
        case .postDistributedNotification: return "Name, object"
        case .toggleDoNotDisturb: return "Shortcut name (optional)"
        case .runScene: return "Scene"
        default: return ""
        }
    }

    /// Actions that can lose data or end the session. They require confirmation
    /// unless `requiresConfirmation == false` is set explicitly.
    var isDestructive: Bool { self == .emptyTrash || self == .logOut || self == .forceQuitApplication }

    /// Whether this action needs an accessible focused window up front. The
    /// executor refuses to run window actions without one so a failed capture is
    /// reported rather than silently doing nothing.
    var needsFocusedWindow: Bool {
        guard category == .windowManagement else { return false }
        switch self {
        case .showPinnedWindowPicker, .selectWindowToPin, .togglePinWindowUnderCursor, .unpinAllWindows:
            return false
        case .undoWindowPlacement, .saveWindowLayout, .restoreWindowLayout,
             .startMovingWindow, .stopMovingWindow, .toggleMovingWindow,
             .startResizingWindow, .stopResizingWindow, .toggleResizingWindow:
            return false
        // These find their own windows by title, app, z-order or the pointer.
        case .maximizeWindowUnderCursor, .minimizeWindowUnderCursor, .closeWindowUnderCursor,
             .activateWindowByTitle, .minimizeAppWindows, .gatherWindowsToPointerDisplay, .tileFrontWindowsSideBySide:
            return false
        default: return true
        }
    }

    /// The macOS "symbolic hotkey" an action posts, when it relies on a system
    /// keyboard shortcut. `desktop` is only used by Switch to Desktop.
    func requiredHotKeyID(desktop: Int = 1) -> Int? {
        switch self {
        case .switchSpaceLeft, .moveWindowToPreviousSpace: return SymbolicHotKeys.spaceLeft
        case .switchSpaceRight, .moveWindowToNextSpace: return SymbolicHotKeys.spaceRight
        case .switchToDesktop, .moveWindowToDesktop: return SymbolicHotKeys.desktop(min(9, max(1, desktop)))
        case .appExpose: return SymbolicHotKeys.appWindows
        case .showDesktop: return SymbolicHotKeys.showDesktop
        default: return nil
        }
    }

    /// Parameters a freshly added step starts with, so what the editor shows is
    /// exactly what the executor will use (nothing is "defaulted" only on screen).
    var defaultParameters: ActionParameters {
        var p = ActionParameters()
        switch self {
        case .setAppVolume: p.appVolumePercent = 100
        case .setVolume: p.levelPercent = 50
        case .setBrightness: p.levelPercent = 70
        // What the form shows is what the step holds.
        case .setDisplayInputSource: p.displayInputCode = ParityActions.defaultDisplayInput
        case .moveResizeWindow:
            p.moveResizeUnit = "percent"; p.moveResizeAnchor = "center"; p.moveResizeX = 0; p.moveResizeY = 0
            p.moveResizeWidth = 60; p.moveResizeHeight = 60; p.windowTarget = "focused"
        case .zoomWindow, .closeWindow, .toggleFullscreenWindow: p.windowTarget = "focused"
        case .startMovingWindow, .toggleMovingWindow, .startResizingWindow, .toggleResizingWindow: p.windowDragTimeoutSeconds = 60
        case .switchToDesktop, .moveWindowToDesktop, .goToWorkspace, .sendWindowToWorkspace: p.desktopNumber = 1
        case .customClick: p.clickButton = 0; p.clickCount = 1
        case .scrollCustom: p.scrollDirection = "down"; p.scrollAmount = 3; p.scrollUnit = "lines"; p.scrollDurationMs = 0
        case .moveMouseRelative: p.mouseDeltaX = 50; p.mouseDeltaY = 0
        case .pressFunctionKey: p.functionKeyNumber = 1
        case .modifierKeyDown, .modifierKeyUp: p.modifierKey = "command"
        case .pressArrowKey: p.arrowDirection = "down"; p.keyRepeatCount = 1
        case .playSoundFile: p.levelPercent = 100
        case .speakText: p.speechRate = 0.5
        case .showNotification: p.notificationTitle = "AOM"
        case .repeatLoop: p.loopCount = 2
        case .increaseVariable, .decreaseVariable: p.variableName = "counter"; p.variableStep = 1
        case .askForInput: p.inputPrompt = "Enter a value"; p.variableName = "answer"
        case .debounce: p.waitMs = 500
        case .waitFor: p.waitCondition = "appRunning"; p.waitTimeoutMs = 30_000
        case .disableTriggersForSeconds: p.pauseSeconds = 5
        case .runAppleShortcut: p.scriptTimeoutSeconds = 60
        case .runJavaScript, .runSwiftScript: p.scriptTimeoutSeconds = 30
        case .matchScreenImage: p.imageMatchThreshold = 0.98; p.imageMatchClick = false
        case .setVariable: p.variableName = "state"; p.variableValue = "on"
        case .ifElse: p.variableName = "state"; p.conditionValue = "on"
        case .saveSelectedText: p.variableName = "selection"
        case .transformSelectedText, .transformClipboardText: p.textTransform = TextTransform.uppercase.rawValue
        case .searchSelectedText: p.url = TextActionSupport.defaultSearchURL
        case .pasteClipboardItem: p.clipboardItemIndex = 1
        case .recognizeScreenText: p.variableName = "screenText"; p.imageMatchClick = false
        case .pickScreenColor: p.variableName = "color"
        case .toggleDockAutoHide, .setWiFiPower, .bluetoothDevice, .setBluetoothPower, .setAirplaneMode: p.switchMode = "toggle"
        case .sendMIDI: p.midiMessage = "noteOn"; p.midiChannel = 1; p.midiNumber = 60; p.midiValue = 100
        case .sendOSC: p.oscHost = "127.0.0.1"; p.oscPort = 8000; p.oscAddress = "/aom"
        case .hapticFeedback: p.hapticPattern = "generic"
        case .postDistributedNotification: p.notificationName = "com.kyw.allofmacos.event"
        default: break
        }
        return p
    }

    /// Search text for the picker: name, category, description and hint.
    var searchText: String { [rawValue, category.rawValue, description, parameterHint].joined(separator: " ") }
}

/// Parameter checks for the actions added in 1.1.4. `ActionTree.problem`
/// calls this so the editor, the importer and the executor agree on what is valid.
enum ActionParameterValidation {
    static let anchors = ["topLeft", "top", "topRight", "left", "center", "right", "bottomLeft", "bottom", "bottomRight"]
    static let directions = ["up", "down", "left", "right"]
    static let modifierNames = ["command", "option", "shift", "control", "fn",
                                "rightCommand", "rightOption", "rightShift", "rightControl"]
    static let waitConditions = ["appRunning", "appFrontmost", "fileExists", "clipboardChange",
                                 "appQuit", "fileGone", "windowChange", "windowTitleContains"]

    static func problem(for action: TriggerAction) -> String? {
        let p = action.parameters
        if let name = p.scriptResultVariable, !name.isEmpty,
           name.count > 55 || !name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
            return "Output variable must use 1–55 ASCII letters, digits, or underscores."
        }
        func finite(_ values: [Double?]) -> Bool { values.compactMap { $0 }.allSatisfy { $0.isFinite } }
        switch action.actionType {
        case .toggleKeepAwake:
            if let minutes = p.keepAwakeMinutes, !minutes.isFinite || !(1...1440).contains(minutes) { return "Duration must be 1–1440 minutes." }
        case .setAppVolume:
            if let level = p.levelPercent, !level.isFinite || !(0...200).contains(level) { return "App volume must be 0–200%." }
        case .matchScreenImage:
            if let path = p.imageTemplatePath, !path.isEmpty, TriggerSystemPaths.normalized(path) == nil { return "Choose an absolute local template image path." }
            if let threshold = p.imageMatchThreshold, !threshold.isFinite || !(0.8...1).contains(threshold) { return "Image similarity must be 0.8–1.0." }
            if let name = p.imageMatchVariable, !name.isEmpty,
               name.count > 58 || !name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) {
                return "Image result variable must use up to 58 ASCII letters, digits, or underscores."
            }
        case .moveResizeWindow:
            guard finite([p.moveResizeX, p.moveResizeY, p.moveResizeWidth, p.moveResizeHeight]) else { return "Move / Resize values must be numbers." }
            if let unit = p.moveResizeUnit, !["percent", "pixels"].contains(unit) { return "Unit must be percent or pixels." }
            if let anchor = p.moveResizeAnchor, !anchors.contains(anchor) { return "Unknown anchor." }
            if let w = p.moveResizeWidth, w <= 0 { return "Width must be greater than zero." }
            if let h = p.moveResizeHeight, h <= 0 { return "Height must be greater than zero." }
            if (p.moveResizeUnit ?? "percent") == "percent" {
                if let w = p.moveResizeWidth, w > 100 { return "Width cannot exceed 100 %." }
                if let h = p.moveResizeHeight, h > 100 { return "Height cannot exceed 100 %." }
            }
            if let target = p.windowTarget, !["focused", "underCursor"].contains(target) { return "Window must be focused or under cursor." }
            if let display = p.snapDisplay, !["current", "primary", "next", "pointer"].contains(display) { return "Unknown display." }
        case .zoomWindow, .closeWindow, .toggleFullscreenWindow:
            if let target = p.windowTarget, !["focused", "underCursor"].contains(target) { return "Window must be focused or under cursor." }
        case .startMovingWindow, .toggleMovingWindow, .startResizingWindow, .toggleResizingWindow:
            if let t = p.windowDragTimeoutSeconds, !t.isFinite || !(1...600).contains(t) { return "Safety timeout must be 1–600 seconds." }
        case .switchToDesktop, .moveWindowToDesktop:
            if let n = p.desktopNumber, !(1...9).contains(n) { return "Desktop number must be 1–9." }
        case .goToWorkspace, .sendWindowToWorkspace:
            if let n = p.desktopNumber, !(1...9).contains(n) { return "Workspace number must be 1–9." }
        case .customClick:
            if let b = p.clickButton, !(0...31).contains(b) { return "Mouse button must be 0–31." }
            if let c = p.clickCount, !(1...3).contains(c) { return "Click count must be 1–3." }
        case .scrollCustom:
            if let d = p.scrollDirection, !directions.contains(d) { return "Unknown scroll direction." }
            if let u = p.scrollUnit, !["lines", "pixels"].contains(u) { return "Scroll unit must be lines or pixels." }
            if let a = p.scrollAmount, a == 0 || !(-10_000...10_000).contains(a) { return "Scroll amount must be 1–10,000." }
            if let ms = p.scrollDurationMs, !(0...10_000).contains(ms) { return "Scroll duration must be 0–10,000 ms." }
        case .scrollUp, .scrollDown, .scrollLeft, .scrollRight:
            if let a = p.scrollAmount, a == 0 || !(-10_000...10_000).contains(a) { return "Scroll amount must be 1–10,000." }
        case .moveMouseRelative:
            guard finite([p.mouseDeltaX, p.mouseDeltaY]) else { return "Mouse offsets must be numbers." }
            if abs(p.mouseDeltaX ?? 0) > 10_000 || abs(p.mouseDeltaY ?? 0) > 10_000 { return "Mouse offset is too large." }
        case .pressFunctionKey:
            if let n = p.functionKeyNumber, !(1...20).contains(n) { return "Function key must be F1–F20." }
        case .modifierKeyDown, .modifierKeyUp:
            if let k = p.modifierKey, !modifierNames.contains(k) { return "Unknown modifier key." }
        case .pressArrowKey:
            if let d = p.arrowDirection, !directions.contains(d) { return "Unknown arrow direction." }
            if let n = p.keyRepeatCount, !(1...100).contains(n) { return "Key repeat must be 1–100." }
        case .setVolume, .setBrightness, .playSoundFile:
            if let l = p.levelPercent, !l.isFinite || !(0...100).contains(l) { return "Level must be 0–100 %." }
        case .speakText:
            if let r = p.speechRate, !r.isFinite || !(0...1).contains(r) { return "Speech rate must be 0–1." }
        case .increaseVariable, .decreaseVariable:
            if let s = p.variableStep, !s.isFinite { return "Step must be a number." }
        case .cycleActions:
            if let r = p.cycleResetSeconds, !r.isFinite || !(0...86_400).contains(r) { return "Reset time must be 0–86,400 seconds." }
        case .waitFor:
            if let c = p.waitCondition, !waitConditions.contains(c) { return "Unknown wait condition." }
            if let t = p.waitTimeoutMs, !(0...600_000).contains(t) { return "Wait timeout must be 0–600,000 ms." }
        case .disableTriggersForSeconds:
            if let s = p.pauseSeconds, !s.isFinite || !(0.1...86_400).contains(s) { return "Pause must be 0.1–86,400 seconds." }
        case .debounce:
            if let w = p.waitMs, !(0...60_000).contains(w) { return "Debounce must be 0–60,000 ms." }
        case .runJavaScript, .runAppleShortcut, .runSwiftScript, .runShellScript, .runAppleScript:
            if let timeout = p.scriptTimeoutSeconds, !timeout.isFinite || !(0.1...120).contains(timeout) { return "Timeout must be 0.1–120 seconds." }
        case .saveSelectedText, .recognizeScreenText, .pickScreenColor:
            if let name = p.variableName, !name.isEmpty, !isVariableName(name, maximum: 58) {
                return "Variable must use up to 58 ASCII letters, digits, or underscores."
            }
            if action.actionType == .recognizeScreenText, let text = p.text, text.count > 200 { return "Search text can be at most 200 characters." }
        case .transformSelectedText, .transformClipboardText:
            if let raw = p.textTransform, TextTransform(rawValue: raw) == nil { return "Unknown text transform." }
        case .searchSelectedText:
            if let template = p.url, !template.isEmpty, !TextActionSupport.isValidSearchTemplate(template) {
                return "The search URL needs a web scheme and a {query} placeholder."
            }
        case .pasteClipboardItem:
            if let index = p.clipboardItemIndex, !(1...500).contains(index) { return "Item number must be 1–500." }
        case .chooseMenuItem:
            if let path = p.menuPath, !path.isEmpty, MenuPath.components(path).isEmpty || path.count > 300 { return "Write the menu path as Menu > Item." }
        case .activateWindowByTitle:
            if let query = p.windowTitleQuery, query.count > 256 { return "Window title text can be at most 256 characters." }
        case .toggleDockAutoHide, .setWiFiPower, .bluetoothDevice, .setBluetoothPower, .setAirplaneMode:
            if let mode = p.switchMode, !["toggle", "on", "off"].contains(mode) { return "Choose on, off or toggle." }
        case .sendMIDI:
            if let message = p.midiMessage, MIDIMessage.Kind(rawValue: message) == nil { return "Unknown MIDI message." }
            if let channel = p.midiChannel, !(1...16).contains(channel) { return "MIDI channel must be 1–16." }
            if let number = p.midiNumber, !(0...127).contains(number) { return "MIDI note, controller or program must be 0–127." }
            if let value = p.midiValue, !(0...127).contains(value) { return "MIDI value must be 0–127." }
        case .sendOSC:
            if let port = p.oscPort, !(1...65_535).contains(port) { return "OSC port must be 1–65535." }
            if let address = p.oscAddress, !address.isEmpty, !OSCMessage.isValidAddress(address) { return "OSC addresses start with / and contain no spaces." }
            if let host = p.oscHost, host.count > 253 || host.contains(where: \.isWhitespace) { return "Enter a host name or IP address." }
        case .hapticFeedback:
            if let pattern = p.hapticPattern, !["generic", "alignment", "levelChange"].contains(pattern) { return "Unknown haptic pattern." }
        case .postDistributedNotification:
            if let name = p.notificationName, name.count > 200 { return "Notification name can be at most 200 characters." }
        default: break
        }
        return nil
    }

    /// 9.3.1: what a step still lacks before it can do anything. It is added
    /// first and filled in after, so this stops a run and never an automation
    /// from being kept. `problem` said it, and with a new "Press Accessible UI
    /// Element" among the steps Add did nothing, and no automation at all was
    /// saved any more.
    static func missing(for action: TriggerAction) -> String? {
        let p = action.parameters
        switch action.actionType {
        case .matchScreenImage:
            return (p.imageTemplatePath ?? "").isEmpty ? "Choose a template image." : nil
        case .pressAccessibilityElement, .setAccessibilityValue:
            return (p.uiElementTitle ?? "").isEmpty && (p.uiElementIdentifier ?? "").isEmpty
                ? "Choose an exact UI title or accessibility identifier." : nil
        default: return nil
        }
    }

    static func isVariableName(_ name: String, maximum: Int) -> Bool {
        name.count <= maximum && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }
}
