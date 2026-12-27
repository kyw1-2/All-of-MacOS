import Foundation

/// 7.29 (audit §4.1, Model layer): what the action picker and the editor
/// show for an action — its category, its SF Symbol and its one-line
/// description — in one exhaustive switch, so a new action is described in
/// one place and the compiler names any it forgets. The form an action edits
/// with stays in the View layer (`ActionParameterForms.formKind`), and which
/// runner performs it stays in the Service layer (`ActionExecutor` and the
/// `handled` sets), as the layers are meant to split into modules (§5).
struct ActionMetadata: Equatable {
    let category: ActionCategory
    let symbol: String
    let description: String
}

extension ActionType {
    var metadata: ActionMetadata {
        switch self {
        case .actionGroup: return ActionMetadata(category: .workflow, symbol: "folder",
                                     description: "Runs a list of actions in order, as one step.")
        case .ifElse: return ActionMetadata(category: .workflow, symbol: "arrow.triangle.branch",
                                     description: "Runs one list of actions when a condition holds, another when it does not.")
        case .setVariable: return ActionMetadata(category: .workflow, symbol: "textformat.123",
                                     description: "Stores a text value in a named variable for later conditions.")
        case .wait: return ActionMetadata(category: .workflow, symbol: "hourglass",
                                     description: "Pauses the sequence for a number of milliseconds.")
        case .triggerNamedTrigger: return ActionMetadata(category: .workflow, symbol: "arrow.triangle.branch",
                                     description: "Runs the actions of a trigger that has a matching Named Trigger name.")
        case .showHUD: return ActionMetadata(category: .workflow, symbol: "text.bubble",
                                     description: "Shows a short message on screen.")
        case .showCheatSheet: return ActionMetadata(category: .workflow, symbol: "list.bullet.rectangle",
                                     description: "Shows or hides the list of triggers that apply right now.")
        case .maximizeWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.left.and.arrow.down.right",
                                     description: "Fills the visible area of the window's display.")
        case .minimizeWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.down.right.and.arrow.up.left",
                                     description: "Minimizes the focused window to the Dock.")
        case .snapWindowLeft: return ActionMetadata(category: .windowManagement, symbol: "rectangle.lefthalf.filled",
                                     description: "Snaps the window to the left half of the display.")
        case .snapWindowRight: return ActionMetadata(category: .windowManagement, symbol: "rectangle.righthalf.filled",
                                     description: "Snaps the window to the right half of the display.")
        case .snapWindowTopLeft: return ActionMetadata(category: .windowManagement, symbol: "rectangle.inset.topleft.filled",
                                     description: "Snaps the window to the top-left quarter.")
        case .snapWindowTopRight: return ActionMetadata(category: .windowManagement, symbol: "rectangle.inset.topright.filled",
                                     description: "Snaps the window to the top-right quarter.")
        case .snapWindowBottomLeft: return ActionMetadata(category: .windowManagement, symbol: "rectangle.inset.bottomleft.filled",
                                     description: "Snaps the window to the bottom-left quarter.")
        case .snapWindowBottomRight: return ActionMetadata(category: .windowManagement, symbol: "rectangle.inset.bottomright.filled",
                                     description: "Snaps the window to the bottom-right quarter.")
        case .centerWindow: return ActionMetadata(category: .windowManagement, symbol: "rectangle.center.inset.filled",
                                     description: "Centers the window on its display without resizing it.")
        case .moveWindowNextMonitor: return ActionMetadata(category: .windowManagement, symbol: "display.2",
                                     description: "Moves the window to the next display.")
        case .moveWindowPreviousMonitor: return ActionMetadata(category: .windowManagement, symbol: "display.2",
                                     description: "Moves the window to the previous display.")
        case .moveWindowNextMonitorAndMaximize: return ActionMetadata(category: .windowManagement, symbol: "display.2",
                                     description: "Moves the window to the next display and maximizes it there.")
        case .restoreWindowSize: return ActionMetadata(category: .windowManagement, symbol: "arrow.uturn.backward",
                                     description: "Puts the window back to the size and position it had before AOM moved it.")
        case .undoWindowPlacement: return ActionMetadata(category: .windowManagement, symbol: "arrow.uturn.backward.circle",
                                     description: "Reverts the last window placement AOM made.")
        case .saveWindowLayout: return ActionMetadata(category: .windowManagement, symbol: "square.and.arrow.down",
                                     description: "Saves where every open window is, under a name.")
        case .restoreWindowLayout: return ActionMetadata(category: .windowManagement, symbol: "rectangle.3.group",
                                     description: "Puts windows back where a saved layout had them.")
        case .customSnapWindow: return ActionMetadata(category: .windowManagement, symbol: "rectangle.dashed.badge.record",
                                     description: "Snaps the window to an area you define as percentages of the display.")
        case .snapWindowLeftThird: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x1",
                                     description: "Snaps the window to the left third of the display.")
        case .snapWindowCenterThird: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x1",
                                     description: "Snaps the window to the center third of the display.")
        case .snapWindowRightThird: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x1",
                                     description: "Snaps the window to the right third of the display.")
        case .snapWindowLeftTwoThirds: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x1",
                                     description: "Snaps the window to the left two thirds of the display.")
        case .snapWindowRightTwoThirds: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x1",
                                     description: "Snaps the window to the right two thirds of the display.")
        case .snapWindowTopLeftSixth: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x3",
                                     description: "Snaps the window to the top-left sixth (3×2 grid).")
        case .snapWindowTopCenterSixth: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x3",
                                     description: "Snaps the window to the top-center sixth (3×2 grid).")
        case .snapWindowTopRightSixth: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x3",
                                     description: "Snaps the window to the top-right sixth (3×2 grid).")
        case .snapWindowBottomLeftSixth: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x3",
                                     description: "Snaps the window to the bottom-left sixth (3×2 grid).")
        case .snapWindowBottomCenterSixth: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x3",
                                     description: "Snaps the window to the bottom-center sixth (3×2 grid).")
        case .snapWindowBottomRightSixth: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.3x3",
                                     description: "Snaps the window to the bottom-right sixth (3×2 grid).")
        case .moveWindowLeft: return ActionMetadata(category: .windowManagement, symbol: "arrow.left.square",
                                     description: "Nudges the window left by a tenth of the display.")
        case .moveWindowRight: return ActionMetadata(category: .windowManagement, symbol: "arrow.right.square",
                                     description: "Nudges the window right by a tenth of the display.")
        case .moveWindowUp: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.square",
                                     description: "Nudges the window up by a tenth of the display.")
        case .moveWindowDown: return ActionMetadata(category: .windowManagement, symbol: "arrow.down.square",
                                     description: "Nudges the window down by a tenth of the display.")
        case .bringWindowToFront: return ActionMetadata(category: .windowManagement, symbol: "macwindow.on.rectangle",
                                     description: "Raises the window above other windows of the same app.")
        case .focusWindowLeft: return ActionMetadata(category: .windowManagement, symbol: "arrow.left.to.line",
                                     description: "Types into the window on the left; no window moves.")
        case .focusWindowRight: return ActionMetadata(category: .windowManagement, symbol: "arrow.right.to.line",
                                     description: "Types into the window on the right; no window moves.")
        case .focusWindowUp: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.to.line",
                                     description: "Types into the window above; no window moves.")
        case .focusWindowDown: return ActionMetadata(category: .windowManagement, symbol: "arrow.down.to.line",
                                     description: "Types into the window below; no window moves.")
        case .showPinnedWindowPicker: return ActionMetadata(category: .windowManagement, symbol: "pin",
                                     description: "Choose a live window to keep above other windows.")
        case .selectWindowToPin: return ActionMetadata(category: .windowManagement, symbol: "pin",
                                     description: "Pins or unpins the window you point at and click.")
        case .togglePinFrontWindow: return ActionMetadata(category: .windowManagement, symbol: "pin",
                                     description: "Keep the front window on top, or remove its pin.")
        case .togglePinWindowUnderCursor: return ActionMetadata(category: .windowManagement, symbol: "pin",
                                     description: "Keep the window under the pointer on top, or remove its pin.")
        case .unpinAllWindows: return ActionMetadata(category: .windowManagement, symbol: "pin.slash",
                                     description: "Remove all live window pins without closing their source windows.")
        case .maximizeWindowUnderCursor: return ActionMetadata(category: .windowManagement, symbol: "cursorarrow.rays",
                                     description: "Maximizes the window under the pointer, not the focused one.")
        case .minimizeWindowUnderCursor: return ActionMetadata(category: .windowManagement, symbol: "cursorarrow.rays",
                                     description: "Minimizes the window under the pointer.")
        case .closeWindowUnderCursor: return ActionMetadata(category: .windowManagement, symbol: "cursorarrow.rays",
                                     description: "Closes the window under the pointer.")
        case .leftClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click",
                                     description: "Clicks the left button at the pointer.")
        case .rightClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click.2",
                                     description: "Right-clicks at the pointer.")
        case .middleClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click.2",
                                     description: "Middle-clicks at the pointer.")
        case .doubleLeftClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click",
                                     description: "Double-clicks the left button at the pointer.")
        case .commandLeftClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click.2",
                                     description: "Left-clicks with ⌘ held.")
        case .moveMouseToPosition: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.motionlines",
                                     description: "Moves the pointer to a position on its display.")
        case .saveMousePosition: return ActionMetadata(category: .mouseActions, symbol: "square.and.arrow.down",
                                     description: "Remembers where the pointer is.")
        case .restoreMousePosition: return ActionMetadata(category: .mouseActions, symbol: "square.and.arrow.up",
                                     description: "Moves the pointer back to the remembered position.")
        case .startDrag: return ActionMetadata(category: .mouseActions, symbol: "hand.draw",
                                     description: "Presses and holds the left button.")
        case .stopDrag: return ActionMetadata(category: .mouseActions, symbol: "hand.draw",
                                     description: "Releases the left button.")
        case .scrollUp: return ActionMetadata(category: .mouseActions, symbol: "scroll",
                                     description: "Scrolls up by a number of lines.")
        case .scrollDown: return ActionMetadata(category: .mouseActions, symbol: "scroll",
                                     description: "Scrolls down by a number of lines.")
        case .scrollLeft: return ActionMetadata(category: .mouseActions, symbol: "scroll",
                                     description: "Scrolls left by a number of lines.")
        case .scrollRight: return ActionMetadata(category: .mouseActions, symbol: "scroll",
                                     description: "Scrolls right by a number of lines.")
        case .sendKeyStroke: return ActionMetadata(category: .keyboardActions, symbol: "command",
                                     description: "Sends a recorded keyboard shortcut.")
        case .typeText: return ActionMetadata(category: .keyboardActions, symbol: "text.cursor",
                                     description: "Types text into the focused app.")
        case .matchScreenImage: return ActionMetadata(category: .keyboardActions, symbol: "viewfinder",
                                     description: "Finds a local image template on the pointer display and optionally clicks its center.")
        case .pressAccessibilityElement: return ActionMetadata(category: .keyboardActions, symbol: "hand.point.up.braille",
                                     description: "Finds a UI element by exact title or accessibility identifier, and presses it.")
        case .setAccessibilityValue: return ActionMetadata(category: .keyboardActions, symbol: "hand.point.up.braille",
                                     description: "Sets the value of a UI element identified by title or accessibility identifier.")
        case .activateApplication: return ActionMetadata(category: .applicationControl, symbol: "app.badge",
                                     description: "Brings an app to the front, launching it if needed.")
        case .launchApplication: return ActionMetadata(category: .applicationControl, symbol: "app",
                                     description: "Opens an app.")
        case .quitApplication: return ActionMetadata(category: .applicationControl, symbol: "xmark.app",
                                     description: "Asks an app to quit.")
        case .forceQuitApplication: return ActionMetadata(category: .applicationControl, symbol: "xmark.octagon",
                                     description: "Kills an app immediately (the frontmost one when none is named).")
        case .hideApplication: return ActionMetadata(category: .applicationControl, symbol: "eye.slash",
                                     description: "Hides an app.")
        case .toggleApplication: return ActionMetadata(category: .applicationControl, symbol: "app.badge.checkmark",
                                     description: "Hides the app if it is visible, shows it otherwise.")
        case .sleepComputer: return ActionMetadata(category: .systemActions, symbol: "moon",
                                     description: "Puts the Mac to sleep.")
        case .toggleKeepAwake: return ActionMetadata(category: .systemActions, symbol: "flask",
                                     description: "Keeps the Mac awake until it is toggled off or the optional minutes run out.")
        case .muteFrontAppAudio: return ActionMetadata(category: .systemActions, symbol: "speaker.minus",
                                     description: "Toggles a per-app mute on the frontmost app's audio.")
        case .setAppVolume: return ActionMetadata(category: .systemActions, symbol: "speaker.wave.2",
                                     description: "Sets one app’s volume from 0–200%, preserving its mute setting.")
        case .toggleAppMute: return ActionMetadata(category: .systemActions, symbol: "speaker.minus",
                                     description: "Mutes or unmutes the selected app, or the frontmost app.")
        case .setAppAudioOutput: return ActionMetadata(category: .systemActions, symbol: "hifispeaker",
                                     description: "Routes one application to a selected audio output.")
        case .toggleMuteAllApps: return ActionMetadata(category: .systemActions, symbol: "speaker.minus",
                                     description: "Mutes every application, then restores the previous mute states.")
        case .showAudioMixer: return ActionMetadata(category: .systemActions, symbol: "slider.horizontal.3",
                                     description: "Opens the per-app audio mixer panel.")
        case .showWindowSwitcher: return ActionMetadata(category: .windowManagement, symbol: "rectangle.stack",
                                     description: "Opens a thumbnail switcher for every open window.")
        case .lockScreen: return ActionMetadata(category: .systemActions, symbol: "lock",
                                     description: "Locks the screen.")
        case .toggleDarkMode: return ActionMetadata(category: .systemActions, symbol: "circle.lefthalf.filled",
                                     description: "Switches macOS between light and dark appearance.")
        case .toggleDoNotDisturb: return ActionMetadata(category: .systemActions, symbol: "moon.circle",
                                     description: "Runs your “Toggle Focus” shortcut, which holds one Set Focus action.")
        case .volumeUp: return ActionMetadata(category: .systemActions, symbol: "speaker.plus",
                                     description: "Raises the output volume.")
        case .volumeDown: return ActionMetadata(category: .systemActions, symbol: "speaker.minus",
                                     description: "Lowers the output volume.")
        case .brightnessUp: return ActionMetadata(category: .systemActions, symbol: "sun.max",
                                     description: "Raises the display brightness.")
        case .brightnessDown: return ActionMetadata(category: .systemActions, symbol: "sun.min",
                                     description: "Lowers the display brightness.")
        case .setSoundOutput: return ActionMetadata(category: .systemActions, symbol: "hifispeaker",
                                     description: "Switches the sound output device.")
        case .muteVolume: return ActionMetadata(category: .systemActions, symbol: "speaker.slash",
                                     description: "Mutes or unmutes the output.")
        case .runAppleScript: return ActionMetadata(category: .scriptExecution, symbol: "applescript",
                                     description: "Runs an AppleScript in AOM's sandboxed script helper.")
        case .runShellScript: return ActionMetadata(category: .scriptExecution, symbol: "terminal",
                                     description: "Runs a shell script in AOM's sandboxed script helper.")
        case .openURL: return ActionMetadata(category: .scriptExecution, symbol: "link",
                                     description: "Opens a web address or other URL.")
        case .playPause: return ActionMetadata(category: .mediaControls, symbol: "playpause",
                                     description: "Plays or pauses the current media.")
        case .nextTrack: return ActionMetadata(category: .mediaControls, symbol: "forward.end",
                                     description: "Skips to the next track.")
        case .previousTrack: return ActionMetadata(category: .mediaControls, symbol: "backward.end",
                                     description: "Goes back to the previous track.")
        case .showClipboardHistory: return ActionMetadata(category: .clipboard, symbol: "doc.on.clipboard",
                                     description: "Opens the clipboard history.")
        case .showPasteStack: return ActionMetadata(category: .clipboard, symbol: "square.stack",
                                     description: "Opens the paste stack.")
        case .pasteNextClipboardItem: return ActionMetadata(category: .clipboard, symbol: "text.insert",
                                     description: "Pastes the next item of the paste stack.")
        case .toggleClipboardRecording: return ActionMetadata(category: .clipboard, symbol: "pause.circle",
                                     description: "Pauses or resumes clipboard recording.")
        case .captureAllInOne: return ActionMetadata(category: .screenCapture, symbol: "rectangle.dashed",
                                     description: ActionType.describeCaptureAction(self))
        case .captureActiveWindow: return ActionMetadata(category: .screenCapture, symbol: "macwindow",
                                     description: ActionType.describeCaptureAction(self))
        case .captureScrollingHorizontal: return ActionMetadata(category: .screenCapture, symbol: "arrow.left.and.right",
                                     description: ActionType.describeCaptureAction(self))
        case .recordFullscreen: return ActionMetadata(category: .screenCapture, symbol: "record.circle",
                                     description: ActionType.describeCaptureAction(self))
        case .pauseRecording: return ActionMetadata(category: .screenCapture, symbol: "pause.circle",
                                     description: ActionType.describeCaptureAction(self))
        case .resumeRecording: return ActionMetadata(category: .screenCapture, symbol: "play.circle",
                                     description: ActionType.describeCaptureAction(self))
        case .stopRecording: return ActionMetadata(category: .screenCapture, symbol: "stop.circle",
                                     description: ActionType.describeCaptureAction(self))
        case .restoreRecentlyClosedOverlay: return ActionMetadata(category: .screenCapture, symbol: "arrow.uturn.backward",
                                     description: ActionType.describeCaptureAction(self))
        case .captureArea: return ActionMetadata(category: .screenCapture, symbol: "viewfinder",
                                     description: ActionType.describeCaptureAction(self))
        case .captureFullscreen: return ActionMetadata(category: .screenCapture, symbol: "rectangle.inset.filled",
                                     description: ActionType.describeCaptureAction(self))
        case .captureWindow: return ActionMetadata(category: .screenCapture, symbol: "macwindow",
                                     description: ActionType.describeCaptureAction(self))
        case .captureWindowUnderCursor: return ActionMetadata(category: .screenCapture, symbol: "macwindow.badge.plus",
                                     description: ActionType.describeCaptureAction(self))
        case .recordScreen: return ActionMetadata(category: .screenCapture, symbol: "record.circle",
                                     description: ActionType.describeCaptureAction(self))
        case .capturePreviousArea: return ActionMetadata(category: .screenCapture, symbol: "arrow.counterclockwise.square",
                                     description: ActionType.describeCaptureAction(self))
        case .captureScrolling: return ActionMetadata(category: .screenCapture, symbol: "scroll",
                                     description: ActionType.describeCaptureAction(self))
        case .captureText: return ActionMetadata(category: .screenCapture, symbol: "text.viewfinder",
                                     description: ActionType.describeCaptureAction(self))
        case .captureTextWithLineBreaks: return ActionMetadata(category: .screenCapture, symbol: "text.viewfinder",
                                     description: ActionType.describeCaptureAction(self))
        case .captureTextWithoutLineBreaks: return ActionMetadata(category: .screenCapture, symbol: "text.viewfinder",
                                     description: ActionType.describeCaptureAction(self))
        case .captureTextPreviousArea: return ActionMetadata(category: .screenCapture, symbol: "text.viewfinder",
                                     description: ActionType.describeCaptureAction(self))
        case .captureAllDisplays: return ActionMetadata(category: .screenCapture, symbol: "display.2",
                                     description: ActionType.describeCaptureAction(self))
        case .captureSelfTimer: return ActionMetadata(category: .screenCapture, symbol: "timer",
                                     description: ActionType.describeCaptureAction(self))
        case .annotateLastCapture: return ActionMetadata(category: .screenCapture, symbol: "pencil.tip.crop.circle",
                                     description: ActionType.describeCaptureAction(self))
        case .pinLastCapture: return ActionMetadata(category: .screenCapture, symbol: "pin",
                                     description: ActionType.describeCaptureAction(self))
        case .copyLastCapture: return ActionMetadata(category: .screenCapture, symbol: "doc.on.doc",
                                     description: ActionType.describeCaptureAction(self))
        case .saveLastCapture: return ActionMetadata(category: .screenCapture, symbol: "square.and.arrow.down",
                                     description: ActionType.describeCaptureAction(self))
        case .ocrLastCapture: return ActionMetadata(category: .screenCapture, symbol: "text.viewfinder",
                                     description: ActionType.describeCaptureAction(self))
        case .openCaptureHistory: return ActionMetadata(category: .screenCapture, symbol: "clock.arrow.circlepath",
                                     description: ActionType.describeCaptureAction(self))
        case .unpinAllCaptures: return ActionMetadata(category: .screenCapture, symbol: "pin.slash",
                                     description: ActionType.describeCaptureAction(self))
        case .toggleCaptureOverlay: return ActionMetadata(category: .screenCapture, symbol: "rectangle.on.rectangle",
                                     description: ActionType.describeCaptureAction(self))
        case .snapWindowTopHalf: return ActionMetadata(category: .windowManagement, symbol: "rectangle.tophalf.filled",
                                     description: "Snaps the window to the top half of the display.")
        case .snapWindowBottomHalf: return ActionMetadata(category: .windowManagement, symbol: "rectangle.bottomhalf.filled",
                                     description: "Snaps the window to the bottom half of the display.")
        case .moveResizeWindow: return ActionMetadata(category: .windowManagement, symbol: "rectangle.dashed",
                                     description: "Moves and resizes a window to an exact size and position, in percent or pixels.")
        case .toggleFullscreenWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.left.and.arrow.down.right.square",
                                     description: "Enters or leaves native full screen for the window.")
        case .zoomWindow: return ActionMetadata(category: .windowManagement, symbol: "plus.magnifyingglass",
                                     description: "Presses the window's green Zoom button.")
        case .closeWindow: return ActionMetadata(category: .windowManagement, symbol: "xmark.rectangle",
                                     description: "Presses the window's red Close button.")
        case .startMovingWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.and.down.and.arrow.left.and.right",
                                     description: "The window under the pointer follows the pointer until you stop or click.")
        case .stopMovingWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.and.down.and.arrow.left.and.right",
                                     description: "Ends a move started with Start Moving Window.")
        case .toggleMovingWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.and.down.and.arrow.left.and.right",
                                     description: "Starts moving the window under the pointer, or stops if already moving.")
        case .startResizingWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",
                                     description: "The window under the pointer is resized by pointer movement until you stop or click.")
        case .stopResizingWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",
                                     description: "Ends a resize started with Start Resizing Window.")
        case .toggleResizingWindow: return ActionMetadata(category: .windowManagement, symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",
                                     description: "Starts resizing the window under the pointer, or stops if already resizing.")
        case .switchSpaceLeft: return ActionMetadata(category: .spacesMissionControl, symbol: "arrow.left.to.line",
                                     description: "Switches to the Space on the left (needs the ⌃← system shortcut enabled).")
        case .switchSpaceRight: return ActionMetadata(category: .spacesMissionControl, symbol: "arrow.right.to.line",
                                     description: "Switches to the Space on the right (needs the ⌃→ system shortcut enabled).")
        case .switchToDesktop: return ActionMetadata(category: .spacesMissionControl, symbol: "desktopcomputer",
                                     description: "Switches to Desktop 1–9 (needs the ⌃1…⌃9 system shortcuts enabled).")
        case .moveWindowToPreviousSpace: return ActionMetadata(category: .spacesMissionControl, symbol: "arrow.left.square.fill",
                                     description: "Carries the focused window to the Space on the left.")
        case .moveWindowToNextSpace: return ActionMetadata(category: .spacesMissionControl, symbol: "arrow.right.square.fill",
                                     description: "Carries the focused window to the Space on the right.")
        case .moveWindowToDesktop: return ActionMetadata(category: .spacesMissionControl, symbol: "rectangle.portrait.and.arrow.forward",
                                     description: "Carries the focused window to Desktop 1–9 (needs the ⌃1…⌃9 shortcuts).")
        case .missionControl: return ActionMetadata(category: .spacesMissionControl, symbol: "rectangle.3.group",
                                     description: "Opens Mission Control.")
        case .appExpose: return ActionMetadata(category: .spacesMissionControl, symbol: "square.grid.3x3",
                                     description: "Shows all windows of the frontmost app (needs the ⌃↓ system shortcut enabled).")
        case .launchpad: return ActionMetadata(category: .spacesMissionControl, symbol: "square.grid.2x2",
                                     description: "Opens Launchpad (Apps on recent macOS).")
        case .showDesktop: return ActionMetadata(category: .spacesMissionControl, symbol: "menubar.dock.rectangle",
                                     description: "Slides windows aside to reveal the desktop (uses the system Show Desktop key).")
        case .hideOtherApps: return ActionMetadata(category: .applicationControl, symbol: "eye.slash.circle",
                                     description: "Hides every app except the frontmost one.")
        case .ctrlLeftClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click",
                                     description: "Left-clicks with ⌃ held (a secondary click in most apps).")
        case .optionLeftClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click",
                                     description: "Left-clicks with ⌥ held.")
        case .shiftLeftClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click",
                                     description: "Left-clicks with ⇧ held (extends a selection).")
        case .cmdDoubleClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.click.2",
                                     description: "Double-clicks with ⌘ held.")
        case .customClick: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.rays",
                                     description: "Clicks any mouse button, any number of times, with any modifiers.")
        case .scrollCustom: return ActionMetadata(category: .mouseActions, symbol: "arrow.up.and.down.text.horizontal",
                                     description: "Scrolls in any direction by lines or pixels, instantly or smoothly over time.")
        case .moveMouseRelative: return ActionMetadata(category: .mouseActions, symbol: "cursorarrow.motionlines",
                                     description: "Moves the pointer by a number of points from where it is.")
        case .pasteString: return ActionMetadata(category: .keyboardActions, symbol: "doc.on.clipboard.fill",
                                     description: "Pastes a string via the clipboard, then puts your previous clipboard back.")
        case .pressFunctionKey: return ActionMetadata(category: .keyboardActions, symbol: "fn",
                                     description: "Presses F1–F20.")
        case .modifierKeyDown: return ActionMetadata(category: .keyboardActions, symbol: "arrow.down.to.line",
                                     description: "Holds a modifier key (⌘ ⌥ ⇧ ⌃ fn) down until released.")
        case .modifierKeyUp: return ActionMetadata(category: .keyboardActions, symbol: "arrow.up.to.line",
                                     description: "Releases a modifier key held by Hold Modifier Key Down.")
        case .allModifiersUp: return ActionMetadata(category: .keyboardActions, symbol: "keyboard.chevron.compact.down",
                                     description: "Releases every modifier key AOM is holding.")
        case .toggleCapsLock: return ActionMetadata(category: .keyboardActions, symbol: "capslock",
                                     description: "Turns Caps Lock on or off.")
        case .pressPageUp: return ActionMetadata(category: .keyboardActions, symbol: "arrow.up.doc",
                                     description: "Presses Page Up.")
        case .pressPageDown: return ActionMetadata(category: .keyboardActions, symbol: "arrow.down.doc",
                                     description: "Presses Page Down.")
        case .pressHome: return ActionMetadata(category: .keyboardActions, symbol: "arrow.up.to.line",
                                     description: "Presses Home.")
        case .pressEnd: return ActionMetadata(category: .keyboardActions, symbol: "arrow.down.to.line",
                                     description: "Presses End.")
        case .pressArrowKey: return ActionMetadata(category: .keyboardActions, symbol: "arrow.up.arrow.down",
                                     description: "Presses an arrow key one or more times.")
        case .pressContextMenuKey: return ActionMetadata(category: .keyboardActions, symbol: "contextualmenu.and.cursorarrow",
                                     description: "Presses the Context Menu key.")
        case .startScreenSaver: return ActionMetadata(category: .systemActions, symbol: "display",
                                     description: "Starts the screen saver.")
        case .emptyTrash: return ActionMetadata(category: .systemActions, symbol: "trash",
                                     description: "Permanently deletes everything in the Trash (asks first by default).")
        case .sleepDisplay: return ActionMetadata(category: .systemActions, symbol: "display.trianglebadge.exclamationmark",
                                     description: "Turns the displays off without sleeping the Mac.")
        case .logOut: return ActionMetadata(category: .systemActions, symbol: "rectangle.portrait.and.arrow.right",
                                     description: "Logs the current user out (asks first by default).")
        case .toggleHiddenFiles: return ActionMetadata(category: .systemActions, symbol: "eye.trianglebadge.exclamationmark",
                                     description: "Shows or hides hidden files in Finder.")
        case .openNotificationCenter: return ActionMetadata(category: .systemActions, symbol: "bell",
                                     description: "Opens Notification Center from the menu bar clock.")
        case .openControlCenter: return ActionMetadata(category: .systemActions, symbol: "switch.2",
                                     description: "Opens Control Center from the menu bar.")
        case .setVolume: return ActionMetadata(category: .systemActions, symbol: "speaker.wave.2",
                                     description: "Sets the output volume to an exact percentage.")
        case .setBrightness: return ActionMetadata(category: .systemActions, symbol: "sun.max.fill",
                                     description: "Sets the display brightness to an exact percentage.")
        case .toggleMuteMicrophone: return ActionMetadata(category: .systemActions, symbol: "mic.slash",
                                     description: "Mutes or unmutes the default microphone.")
        case .startDictation: return ActionMetadata(category: .systemActions, symbol: "mic",
                                     description: "Starts macOS Dictation.")
        case .startAOMDictation: return ActionMetadata(category: .systemActions, symbol: "mic",
                                     description: "Starts on-device speech recognition in the focused app.")
        case .stopAOMDictation: return ActionMetadata(category: .systemActions, symbol: "mic.slash",
                                     description: "Ends AOM dictation and inserts the transcript.")
        case .compressFiles: return ActionMetadata(category: .utilityActions, symbol: "doc.zipper",
                                     description: "Saves a smaller copy of the selected image, PDF, or short video.")
        case .playSoundFile: return ActionMetadata(category: .utilityActions, symbol: "music.note",
                                     description: "Plays an audio file.")
        case .speakText: return ActionMetadata(category: .utilityActions, symbol: "waveform",
                                     description: "Reads text aloud with the system voice.")
        case .showNotification: return ActionMetadata(category: .utilityActions, symbol: "bell.badge",
                                     description: "Posts a notification, or an on-screen message if notifications are off.")
        case .copyTextToClipboard: return ActionMetadata(category: .utilityActions, symbol: "doc.on.doc.fill",
                                     description: "Puts text on the clipboard.")
        case .openFileOrFolder: return ActionMetadata(category: .utilityActions, symbol: "folder",
                                     description: "Opens a file or folder with its default app.")
        case .revealInFinder: return ActionMetadata(category: .utilityActions, symbol: "magnifyingglass.circle",
                                     description: "Shows a file or folder in Finder.")
        case .runAppleShortcut: return ActionMetadata(category: .scriptExecution, symbol: "square.stack.3d.up",
                                     description: "Runs a shortcut from the Shortcuts app by name.")
        case .runJavaScript: return ActionMetadata(category: .scriptExecution, symbol: "curlybraces",
                                     description: "Runs JavaScript for Automation (JXA) in AOM's sandboxed script helper.")
        case .runSwiftScript: return ActionMetadata(category: .scriptExecution, symbol: "swift",
                                     description: "Runs Swift through xcrun (requires Apple command line tools) and can capture its output.")
        case .showFloatingMenu: return ActionMetadata(category: .utilityActions, symbol: "rectangle.grid.2x2",
                                     description: "Opens a saved native menu with action buttons, clocks, and variable widgets.")
        case .hideFloatingMenus: return ActionMetadata(category: .utilityActions, symbol: "rectangle.grid.2x2",
                                     description: "Closes all floating menus.")
        case .editFloatingMenus: return ActionMetadata(category: .utilityActions, symbol: "rectangle.grid.2x2",
                                     description: "Opens the menu and widget editor, with native JSON import and export.")
        case .repeatLoop: return ActionMetadata(category: .controlFlow, symbol: "repeat",
                                     description: "Runs the actions inside it N times.")
        case .breakLoop: return ActionMetadata(category: .controlFlow, symbol: "xmark.circle",
                                     description: "Leaves the nearest Repeat N Times loop.")
        case .cycleActions: return ActionMetadata(category: .controlFlow, symbol: "arrow.triangle.2.circlepath",
                                     description: "Each run executes the next inner action, wrapping around at the end.")
        case .toggleOnOff: return ActionMetadata(category: .controlFlow, symbol: "togglepower",
                                     description: "Alternates between two lists of actions on every run.")
        case .increaseVariable: return ActionMetadata(category: .controlFlow, symbol: "plus.circle",
                                     description: "Adds a number to a variable (starts from 0 if it is empty).")
        case .decreaseVariable: return ActionMetadata(category: .controlFlow, symbol: "minus.circle",
                                     description: "Subtracts a number from a variable (starts from 0 if it is empty).")
        case .askForInput: return ActionMetadata(category: .controlFlow, symbol: "questionmark.bubble",
                                     description: "Asks you to type a value and stores it in a variable.")
        case .debounce: return ActionMetadata(category: .controlFlow, symbol: "timer",
                                     description: "Waits, and only the last run within that time continues.")
        case .stopAllSequences: return ActionMetadata(category: .controlFlow, symbol: "stop.circle",
                                     description: "Cancels every action sequence that is running, with what it reads aloud or plays.")
        case .enableTrigger: return ActionMetadata(category: .controlFlow, symbol: "checkmark.circle",
                                     description: "Turns a configured trigger on, found by name or UUID.")
        case .disableTrigger: return ActionMetadata(category: .controlFlow, symbol: "nosign",
                                     description: "Turns a configured trigger off, found by name or UUID.")
        case .waitFor: return ActionMetadata(category: .controlFlow, symbol: "hourglass.bottomhalf.filled",
                                     description: "Pauses until an app, file, clipboard or window condition is met, up to a timeout.")
        case .disableTriggersForSeconds: return ActionMetadata(category: .controlFlow, symbol: "pause.circle",
                                     description: "Turns every trigger off for a while, then back on by itself.")
        case .resumeTriggers: return ActionMetadata(category: .controlFlow, symbol: "play.circle",
                                     description: "Ends a pause started by Disable Triggers For X Seconds.")
        case .saveSelectedText: return ActionMetadata(category: .utilityActions, symbol: "text.badge.plus",
                                     description: "Stores the text selected in the front app in a variable, for later steps and {{var:name}}.")
        case .transformSelectedText: return ActionMetadata(category: .utilityActions, symbol: "textformat",
                                     description: "Applies a text transform to the selection and pastes the result back.")
        case .searchSelectedText: return ActionMetadata(category: .utilityActions, symbol: "magnifyingglass",
                                     description: "Opens a web search for the selected text.")
        case .speakSelectedText: return ActionMetadata(category: .utilityActions, symbol: "text.bubble",
                                     description: "Reads the selected text aloud.")
        case .pasteClipboardItem: return ActionMetadata(category: .clipboard, symbol: "list.number",
                                     description: "Pastes item N of the clipboard history or of a pinboard, like Paste's ⌘1–9.")
        case .transformClipboardText: return ActionMetadata(category: .clipboard, symbol: "textformat",
                                     description: "Rewrites the text on the clipboard in place, for example to plain text or lower case.")
        case .saveClipboard: return ActionMetadata(category: .clipboard, symbol: "tray.and.arrow.down",
                                     description: "Keeps every clipboard format until Restore Clipboard Contents runs.")
        case .restoreClipboard: return ActionMetadata(category: .clipboard, symbol: "tray.and.arrow.up",
                                     description: "Puts back the clipboard saved by Save Clipboard Contents.")
        case .clearClipboard: return ActionMetadata(category: .clipboard, symbol: "clear",
                                     description: "Empties the clipboard.")
        case .chooseMenuItem: return ActionMetadata(category: .keyboardActions, symbol: "filemenu.and.selection",
                                     description: "Chooses a menu bar item by path, such as File > Export, in the front or a named app.")
        case .showContextMenu: return ActionMetadata(category: .keyboardActions, symbol: "contextualmenu.and.cursorarrow",
                                     description: "Opens the context menu of the element under the pointer.")
        case .activatePreviousApp: return ActionMetadata(category: .applicationControl, symbol: "arrow.uturn.left.circle",
                                     description: "Switches back to the app you used before the current one.")
        case .quitAppUnderCursor: return ActionMetadata(category: .applicationControl, symbol: "xmark.app",
                                     description: "Quits the app that owns the window under the pointer.")
        case .hideAppUnderCursor: return ActionMetadata(category: .applicationControl, symbol: "eye.slash",
                                     description: "Hides the app that owns the window under the pointer.")
        case .activateWindowByTitle: return ActionMetadata(category: .windowManagement, symbol: "macwindow.badge.plus",
                                     description: "Brings forward the first window whose title contains the text, unminimizing it if needed.")
        case .minimizeAppWindows: return ActionMetadata(category: .windowManagement, symbol: "dock.arrow.down.rectangle",
                                     description: "Minimizes every window of the frontmost app.")
        case .gatherWindowsToPointerDisplay: return ActionMetadata(category: .windowManagement, symbol: "rectangle.2.swap",
                                     description: "Moves every window from other displays onto the display under the pointer.")
        case .tileFrontWindowsSideBySide: return ActionMetadata(category: .windowManagement, symbol: "rectangle.split.2x1",
                                     description: "Puts the two frontmost windows side by side on the front window's display.")
        case .switchInputSource: return ActionMetadata(category: .systemActions, symbol: "globe",
                                     description: "Selects a keyboard input source, or the next enabled one.")
        case .setSoundInput: return ActionMetadata(category: .systemActions, symbol: "mic.badge.plus",
                                     description: "Switches the default sound input device.")
        case .toggleDisplayMirroring: return ActionMetadata(category: .systemActions, symbol: "rectangle.on.rectangle",
                                     description: "Mirrors every display to the main display, or turns mirroring off.")
        case .setDisplayInputSource: return ActionMetadata(category: .systemActions, symbol: "display.2",
                                     description: "Switches the selected monitor input over DDC/CI.")
        case .toggleXDRBrightness: return ActionMetadata(category: .systemActions, symbol: "sun.max.trianglebadge.exclamationmark",
                                     description: "Controls Liquid Retina XDR brightness on supported hardware only.")
        case .ejectAllDisks: return ActionMetadata(category: .systemActions, symbol: "eject",
                                     description: "Ejects external drives, disk images and network volumes.")
        case .toggleDockAutoHide: return ActionMetadata(category: .systemActions, symbol: "dock.rectangle",
                                     description: "Turns Dock hiding on or off.")
        case .bluetoothDevice: return ActionMetadata(category: .systemActions, symbol: "antenna.radiowaves.left.and.right",
                                     description: "Connects or disconnects a paired Bluetooth device.")
        case .setWiFiPower: return ActionMetadata(category: .systemActions, symbol: "wifi",
                                     description: "Turns Wi-Fi on or off.")
        case .setBluetoothPower: return ActionMetadata(category: .systemActions, symbol: "dot.radiowaves.left.and.right",
                                     description: "Turns Bluetooth on or off.")
        case .setAirplaneMode: return ActionMetadata(category: .systemActions, symbol: "airplane",
                                     description: "Turns Wi-Fi and Bluetooth off together, then back to how they were.")
        case .dismissNotifications: return ActionMetadata(category: .systemActions, symbol: "bell.slash",
                                     description: "Closes every notification banner and alert on screen.")
        case .showEmojiPicker: return ActionMetadata(category: .systemActions, symbol: "face.smiling",
                                     description: "Opens the Emoji & Symbols viewer in the front app.")
        case .showMenuBarStrip: return ActionMetadata(category: .systemActions, symbol: "menubar.rectangle",
                                     description: "Shows every menu bar icon in one row on this display, hidden ones first.")
        case .recognizeScreenText: return ActionMetadata(category: .utilityActions, symbol: "text.magnifyingglass",
                                     description: "Reads text on the pointer's display and clicks a phrase or stores all of it.")
        case .sendMIDI: return ActionMetadata(category: .utilityActions, symbol: "pianokeys",
                                     description: "Sends a note, controller or program change from AOM's virtual MIDI source.")
        case .sendOSC: return ActionMetadata(category: .utilityActions, symbol: "network",
                                     description: "Sends an Open Sound Control message over UDP.")
        case .pickScreenColor: return ActionMetadata(category: .utilityActions, symbol: "eyedropper",
                                     description: "Shows the system color sampler and copies the chosen color as hex.")
        case .hapticFeedback: return ActionMetadata(category: .utilityActions, symbol: "hand.tap",
                                     description: "Plays a Force Touch trackpad haptic while a finger rests on the trackpad.")
        case .postDistributedNotification: return ActionMetadata(category: .utilityActions, symbol: "dot.radiowaves.left.and.right",
                                     description: "Posts a distributed notification that other apps and scripts can observe.")
        case .restartRecording: return ActionMetadata(category: .screenCapture, symbol: "arrow.counterclockwise.circle",
                                     description: "Discards the current screen recording and starts again on the same area.")
        case .runScene: return ActionMetadata(category: .workflow, symbol: "theatermasks",
                                     description: "Runs a saved scene: apps, window layout, audio, appearance and Focus.")
        case .convertKeyboardLayout: return ActionMetadata(category: .utilityActions, symbol: "character.textbox",
                                     description: "Retypes the selection or last word as if the other Korean/English source was on.")
        case .toggleWindowDimming: return ActionMetadata(category: .utilityActions, symbol: "circle.lefthalf.filled",
                                     description: "Dims everything behind the front window, or turns the dimming off.")
        case .toggleScreenDrawing: return ActionMetadata(category: .utilityActions, symbol: "pencil.tip",
                                     description: "Draws on the live screen with the pointer until you press Esc.")
        case .toggleSpotlightPointer: return ActionMetadata(category: .utilityActions, symbol: "flashlight.on.fill",
                                     description: "Darkens the screen except a circle around the pointer.")
        case .toggleHighlightPointer: return ActionMetadata(category: .utilityActions, symbol: "cursorarrow.rays",
                                     description: "Rings the pointer in yellow so viewers can follow it.")
        case .toggleMagnifierPointer: return ActionMetadata(category: .utilityActions, symbol: "plus.magnifyingglass",
                                     description: "Shows the screen under the pointer twice as large, in a lens that follows it.")
        case .togglePressedKeys: return ActionMetadata(category: .utilityActions, symbol: "keyboard",
                                     description: "Shows the keys you press at the bottom of the screen, or hides them again.")
        case .goToWorkspace: return ActionMetadata(category: .spacesMissionControl, symbol: "square.stack.3d.up",
                                     description: "Brings up the windows of AOM workspace 1–9 at once (turn it on in Settings › Windows).")
        case .sendWindowToWorkspace: return ActionMetadata(category: .spacesMissionControl, symbol: "square.stack.3d.up.fill",
                                     description: "Sends the window in front to AOM workspace 1–9 and stays here.")
        case .clearScreenDrawing: return ActionMetadata(category: .utilityActions, symbol: "eraser",
                                     description: "Removes every drawing from the screen.")
        case .toggleScratchpad: return ActionMetadata(category: .utilityActions, symbol: "note.text",
                                     description: "Slides the scratchpad in at the screen edge, or hides it.")
        case .newScratchNoteFromClipboard: return ActionMetadata(category: .utilityActions, symbol: "doc.on.clipboard",
                                     description: "Opens the scratchpad with a new note holding the clipboard text.")
        case .showTwoFactorCodes: return ActionMetadata(category: .utilityActions, symbol: "lock.shield",
                                     description: "Opens the two-factor codes after Touch ID or your password.")
        case .linkCurrentItem: return ActionMetadata(category: .utilityActions, symbol: "link.badge.plus",
                                     description: "Marks the item in front, or links it to the item marked before.")
        case .showLinkedItems: return ActionMetadata(category: .utilityActions, symbol: "link",
                                     description: "Lists what the item in front is linked to.")
        case .showBluetoothBatteries: return ActionMetadata(category: .systemActions, symbol: "battery.75percent",
                                     description: "Shows the battery levels of Bluetooth devices.")
        case .openArchives: return ActionMetadata(category: .utilityActions, symbol: "archivebox",
                                     description: "Opens 7z, RAR, tar or protected ZIP archives, or makes new ones.")
        case .convertMedia: return ActionMetadata(category: .utilityActions, symbol: "arrow.triangle.2.circlepath.doc.on.clipboard",
                                     description: "Converts videos, sounds or images to another format next to the originals.")
        case .compareFiles: return ActionMetadata(category: .utilityActions, symbol: "rectangle.split.2x1",
                                     description: "Shows what differs between two text files or two images.")
        case .showNetworkConnections: return ActionMetadata(category: .systemActions, symbol: "point.3.connected.trianglepath.dotted",
                                     description: "Lists which apps are connected to which addresses.")
        }
    }
}
