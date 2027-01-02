import AOMCore
import AppKit
import AVFoundation
import UserNotifications

/// Asks before a destructive action. The presenter is replaceable so tests never
/// open a real alert.
enum ActionConfirmation {
    typealias Presenter = (_ title: String, _ message: String, _ confirmTitle: String, _ answer: @escaping (Bool) -> Void) -> Void
    static var presenter: Presenter = defaultPresenter
    static let defaultPresenter: Presenter = { title, message, confirmTitle, answer in
        let show = {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            alert.alertStyle = .warning
            alert.addButton(withTitle: confirmTitle)
            alert.addButton(withTitle: "Cancel")
            answer(AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn)
        }
        if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
    }

    static func wording(for type: ActionType) -> (title: String, message: String, confirm: String) {
        switch type {
        case .emptyTrash: return ("Empty the Trash?", "Everything in the Trash will be permanently deleted. This cannot be undone.", "Empty Trash")
        case .logOut: return ("Log out now?", "Apps will be asked to quit and you will be logged out.", "Log Out")
        case .forceQuitApplication: return ("Force quit?", "The app is killed immediately and unsaved work is lost.", "Force Quit")
        default: return ("Run \(type.rawValue)?", "This action cannot be undone.", "Run")
        }
    }

    static func confirm(_ type: ActionType, answer: @escaping (Bool) -> Void) {
        let words = wording(for: type)
        presenter(words.title, words.message, words.confirm, answer)
    }
}

/// Actions added for BetterTouchTool parity that are not window-geometry or
/// control-flow: spaces, input synthesis, system utilities. Each runs through
/// `ActionExecutor`, which skips this type entirely when a test hook is set.
enum ExtendedActions {
    static let handled: Set<ActionType> = [
        .switchSpaceLeft, .switchSpaceRight, .switchToDesktop, .moveWindowToPreviousSpace, .moveWindowToNextSpace, .moveWindowToDesktop,
        .missionControl, .appExpose, .showDesktop, .hideOtherApps,
        .ctrlLeftClick, .optionLeftClick, .shiftLeftClick, .cmdDoubleClick, .customClick, .scrollCustom, .moveMouseRelative,
        .pasteString, .pressFunctionKey, .modifierKeyDown, .modifierKeyUp, .allModifiersUp, .toggleCapsLock,
        .pressPageUp, .pressPageDown, .pressHome, .pressEnd, .pressArrowKey, .pressContextMenuKey,
        .startScreenSaver, .emptyTrash, .sleepDisplay, .logOut, .toggleHiddenFiles, .openNotificationCenter,
        .openControlCenter, .setVolume, .setBrightness, .toggleMuteMicrophone, .startDictation, .startAOMDictation, .stopAOMDictation, .compressFiles,
        .playSoundFile, .speakText, .showNotification, .copyTextToClipboard, .openFileOrFolder, .revealInFinder,
        .runAppleShortcut, .runJavaScript, .matchScreenImage]

    static func handles(_ type: ActionType) -> Bool { handled.contains(type) }

    private static var heldModifiers = Set<String>()
    /// Release only keys AOM pressed when stopping all workflows or quitting,
    /// or (`only`) those of a run that stopped part of the way.
    static func releaseHeldModifiers(_ only: Set<String>? = nil) {
        for name in heldModifiers.sorted() where only?.contains(name) != false {
            heldModifiers.remove(name)
            _ = SyntheticInput.modifier(name, down: false, held: heldModifiers)
        }
    }
    fileprivate static var sounds: [NSSound] = []

    private final class SoundRelease: NSObject, NSSoundDelegate {
        static let shared = SoundRelease()
        func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
            DispatchQueue.main.async { ExtendedActions.sounds.removeAll { $0 === sound } }
        }
    }
    private static let synthesizer = AVSpeechSynthesizer()
    private static var hasSpoken = false

    /// 9.3.1: Stop All ended the run, and the text of Speak Text, up to 5,000
    /// characters, or a long sound went on with no way to end it.
    static func silence() {
        sounds.forEach { $0.stop() }
        sounds = []
        if hasSpoken, synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    private static func log(_ message: String, error: Bool = true) {
        GestureLog.shared.logFromAnyThread(message, level: error ? .error : .action)
    }
    private static func onMain(_ work: @escaping () -> Void) { AOMMain.now(work) }

    static func perform(_ action: TriggerAction, scriptOwner: UUID? = nil, isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void) {
        let p = action.parameters
        switch action.actionType {
        case .matchScreenImage: ImageTemplateAutomation.perform(action, isCancelled: isCancelled, completion: completion)
        // MARK: Spaces & Mission Control
        case .switchSpaceLeft: postHotKey(SymbolicHotKeys.spaceLeft, completion)
        case .switchSpaceRight: postHotKey(SymbolicHotKeys.spaceRight, completion)
        case .switchToDesktop:
            let number = p.desktopNumber ?? 1
            guard (1...9).contains(number) else { completion(false); return }
            guard DesktopSwipe.isOn else { postHotKey(SymbolicHotKeys.desktop(number), completion); return }
            onMain {
                DesktopSwipe.go(to: number) { there in
                    if there { completion(true) } else { postHotKey(SymbolicHotKeys.desktop(number), completion) }
                }
            }
        case .moveWindowToPreviousSpace: moveWindowToSpace(next: false, isCancelled: isCancelled, completion)
        case .moveWindowToNextSpace: moveWindowToSpace(next: true, isCancelled: isCancelled, completion)
        case .moveWindowToDesktop:
            let number = p.desktopNumber ?? 1
            guard (1...9).contains(number) else { completion(false); return }
            moveWindowToSpace(hotKey: SymbolicHotKeys.desktop(number), target: nil, grab: nil, isCancelled: isCancelled, completion)
        case .missionControl: openSystemApp(["/System/Applications/Mission Control.app"], completion)
        case .appExpose: postHotKey(SymbolicHotKeys.appWindows, completion)
        case .showDesktop: postHotKey(SymbolicHotKeys.showDesktop, completion)
        case .hideOtherApps:
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let own = ProcessInfo.processInfo.processIdentifier
            var refused: [String] = []
            for app in NSWorkspace.shared.runningApplications
            where app.activationPolicy == .regular && app.processIdentifier != front && app.processIdentifier != own && !app.isHidden {
                if !app.hide() { refused.append(app.localizedName ?? "?") }
            }
            // A partial result is not reported as success (3.3.1, alongside audit F09).
            if !refused.isEmpty { log("Couldn't hide: \(refused.joined(separator: ", "))") }
            completion(refused.isEmpty)

        // MARK: Mouse
        case .ctrlLeftClick, .optionLeftClick, .shiftLeftClick, .cmdDoubleClick:
            guard let preset = ClickPlan.presetClick(action.actionType) else { completion(false); return }
            click(button: 0, count: preset.count, flags: preset.flags, completion)
        case .customClick:
            click(button: p.clickButton ?? 0, count: p.clickCount ?? 1, flags: ClickPlan.flags(from: p.clickModifiers), completion)
        case .scrollCustom: scroll(p, isCancelled: isCancelled, completion)
        case .moveMouseRelative:
            let dx = p.mouseDeltaX ?? 0, dy = p.mouseDeltaY ?? 0
            guard dx.isFinite, dy.isFinite else { completion(false); return }
            let here = CGEvent(source: nil)?.location ?? .zero
            let bounds = DisplayGeometry.unionBounds()
            let target = CGPoint(x: min(max(here.x + dx, bounds.minX), bounds.maxX - 1),
                                 y: min(max(here.y + dy, bounds.minY), bounds.maxY - 1))
            let source = CGEventSource(stateID: .hidSystemState)
            completion(SyntheticInput.post(CGEvent(mouseEventSource: source, mouseType: ClickPlan.moveNow, mouseCursorPosition: target, mouseButton: .left)))

        // MARK: Keyboard
        case .pasteString:
            pasteString(p.text ?? "", into: NSWorkspace.shared.frontmostApplication, isCancelled: isCancelled, completion)
        case .pressFunctionKey:
            guard let code = KeyCodes.functionKey(p.functionKeyNumber ?? 1) else { completion(false); return }
            completion(SyntheticInput.key(code, flags: .maskSecondaryFn))
        case .modifierKeyDown, .modifierKeyUp:
            let name = p.modifierKey ?? "command"
            guard ModifierKeys.table[name] != nil else { completion(false); return }
            let down = action.actionType == .modifierKeyDown
            if down { heldModifiers.insert(name) } else { heldModifiers.remove(name) }
            completion(SyntheticInput.modifier(name, down: down, held: heldModifiers))
        case .allModifiersUp:
            var ok = true
            for name in heldModifiers.sorted() {
                heldModifiers.remove(name)
                ok = SyntheticInput.modifier(name, down: false, held: heldModifiers) && ok
            }
            // Also release modifiers the system thinks are down but AOM did not press.
            for name in ["command", "shift", "option", "control", "fn"] { _ = SyntheticInput.modifier(name, down: false, held: []) }
            completion(ok)
        case .toggleCapsLock: completion(SyntheticInput.toggleCapsLock())
        case .pressPageUp: completion(SyntheticInput.key(KeyCodes.pageUp, flags: .maskSecondaryFn))
        case .pressPageDown: completion(SyntheticInput.key(KeyCodes.pageDown, flags: .maskSecondaryFn))
        case .pressHome: completion(SyntheticInput.key(KeyCodes.home, flags: .maskSecondaryFn))
        case .pressEnd: completion(SyntheticInput.key(KeyCodes.end, flags: .maskSecondaryFn))
        case .pressContextMenuKey: completion(SyntheticInput.key(KeyCodes.contextMenu))
        case .pressArrowKey:
            guard let code = KeyCodes.arrows[p.arrowDirection ?? "down"] else { completion(false); return }
            let count = min(100, max(1, p.keyRepeatCount ?? 1))
            var ok = true
            for _ in 0..<count { ok = SyntheticInput.key(code, flags: [.maskSecondaryFn, .maskNonCoalesced]) && ok }
            completion(ok)

        // MARK: System
        case .startScreenSaver: openSystemApp(["/System/Library/CoreServices/ScreenSaverEngine.app"], completion)
        case .sleepDisplay: runProcess("/usr/bin/pmset", ["displaysleepnow"], completion)
        case .emptyTrash:
            // Apple Events failures explained, -600 asked once more.
            AppleEventScripts.run("tell application \"Finder\" to empty trash", action: "Empty Trash", timeout: 60, completion: completion)
        case .logOut:
            AppleEventScripts.run("tell application \"loginwindow\" to «event aevtrlgo»", action: "Log Out", timeout: 15, completion: completion)
        case .toggleHiddenFiles: toggleHiddenFiles(owner: scriptOwner, completion)
        case .openNotificationCenter: completion(MenuBarExtras.press(.notificationCenter))
        case .openControlCenter: completion(MenuBarExtras.press(.controlCenter))
        case .setVolume:
            guard let level = p.levelPercent else { completion(false); return }
            AudioOutputService.shared.setVolume(percent: level, completion: completion)
        case .setBrightness:
            guard let level = p.levelPercent else { completion(false); return }
            completion(setBrightness(percent: level))
        case .toggleMuteMicrophone:
            guard let muted = AudioOutputService.toggleInputMute() else {
                log("The default microphone has no software mute switch"); completion(false); return
            }
            onMain { GestureHUD.shared.show(muted ? "Microphone muted" : "Microphone on") }
            completion(true)
        case .startDictation: startDictation(completion)
        case .startAOMDictation:
            Task { @MainActor in completion(DictationController.shared.start()) }
        case .stopAOMDictation:
            Task { @MainActor in completion(DictationController.shared.finish()) }
        case .compressFiles:
            Task { @MainActor in
                let panel = AOMFilePicker.open(multiple: true, types: CompressionEngine.packageTypes)
                guard AOMOverlayActivation.runModal(panel) == .OK, !isCancelled() else { completion(false); return }
                let results = await ShareUpload.compressFiles(panel.urls)
                completion(!results.isEmpty)
            }

        // MARK: Utility
        case .playSoundFile: playSound(p, completion)
        case .speakText: speak(p, completion)
        case .showNotification: notify(title: p.notificationTitle ?? "AOM", body: p.text ?? p.hudText ?? "", completion)
        case .copyTextToClipboard:
            let text = p.text ?? ""
            guard text.utf8.count <= 1_048_576 else { completion(false); return }
            onMain {
                completion(AOMPlainText.write(text))
            }
        case .openFileOrFolder:
            guard let url = fileURL(p.filePath) else { log("File or folder not found"); completion(false); return }
            onMain { completion(NSWorkspace.shared.open(url)) }
        case .revealInFinder:
            guard let url = fileURL(p.filePath) else { log("File or folder not found"); completion(false); return }
            onMain { NSWorkspace.shared.activateFileViewerSelecting([url]); completion(true) }

        // MARK: Scripts (same XPC helper as AppleScript / shell)
        case .runAppleShortcut:
            let name = (p.shortcutName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 256, !name.contains("\0") else { log("Choose a shortcut name"); completion(false); return }
            runScript(kind: "shell", source: "/usr/bin/shortcuts run \(ShellQuote.single(name))", timeout: p.scriptTimeoutSeconds ?? 60, owner: scriptOwner, completion)
        case .runJavaScript:
            ScriptRunnerClient.shared.run(kind: "javascript", source: p.scriptContent ?? "", timeout: p.scriptTimeoutSeconds ?? 30, owner: scriptOwner) { code, output, timedOut in
                guard !isCancelled() else { completion(false); return }
                ScriptActionResults.record(name: p.scriptResultVariable, output: output, code: code, timedOut: timedOut)
                // 9.3.1: how it ended, as for the other kinds of script.
                log(timedOut ? "Script timed out" : code == -1 && !output.isEmpty ? "Script did not run: \(output.prefix(200))"
                    : "Script completed (exit \(code))", error: code != 0 || timedOut)
                if code != 0, !timedOut { AppleEventScripts.explain(kind: "javascript", output: output) }
                completion(code == 0 && !timedOut)
            }

        default: completion(false)
        }
    }

    // MARK: - Spaces

    /// Posts the user's own Mission Control shortcut. When it is switched off the
    /// action fails and, once, tells the user where to turn it on.
    static func postHotKey(_ id: Int, table: [String: Any]? = SymbolicHotKeys.load(),
                           defaults: UserDefaults = .standard, post: (UInt16, CGEventFlags) -> Bool = { SyntheticInput.key($0, flags: $1, tap: .cghidEventTap) },
                           _ completion: @escaping (Bool) -> Void) {
        guard let key = SymbolicHotKeys.hotKey(id: id, in: table) else { completion(false); return }
        guard key.isEnabled else {
            log("System shortcut #\(id) is off. \(SymbolicHotKeys.hintText(for: id))")
            if !defaults.bool(forKey: SymbolicHotKeys.hintShownKey) {
                defaults.set(true, forKey: SymbolicHotKeys.hintShownKey)
                onMain { GestureHUD.shared.show(title: "System shortcut is off", detail: SymbolicHotKeys.hintText(for: id)) }
            }
            completion(false); return
        }
        completion(post(key.keyCode, key.flags))
    }

    /// Grabs the window by its title bar, switches Space with the system shortcut,
    /// then lets go; macOS carries a held window along.
    static func moveWindowToSpace(next: Bool, target: WindowManager.Target? = nil, grab: CGPoint? = nil,
                                  isCancelled: @escaping () -> Bool = { false }, _ completion: @escaping (Bool) -> Void) {
        moveWindowToSpace(hotKey: next ? SymbolicHotKeys.spaceRight : SymbolicHotKeys.spaceLeft,
                          target: target, grab: grab, isCancelled: isCancelled, completion)
    }

    /// The same move for a given window (the title-bar gesture's), grabbed at
    /// `grab` in global top-left coordinates (the middle of its title bar when
    /// nil). Without a target it moves the front window. The pointer goes
    /// back to where it was.
    /// 7.4: any Space shortcut — left, right or Desktop N.
    static func moveWindowToSpace(hotKey id: Int, target supplied: WindowManager.Target?, grab: CGPoint?,
                                  isCancelled: @escaping () -> Bool = { false }, _ completion: @escaping (Bool) -> Void) {
        // The move is a synthetic title-bar drag plus a Space shortcut; both
        // are dropped silently without the post-event permission.
        guard ActionPermissions.canPostEvents else { log(ActionPermissions.postEventsDenied); completion(false); return }
        guard let target = supplied ?? WindowManager.shared.captureTarget(), let frame = WindowManager.shared.frame(of: target, within: WindowManager.patience),
              frame.width > 120 else { log("No accessible window to move"); completion(false); return }
        let table = SymbolicHotKeys.load()
        guard let key = SymbolicHotKeys.hotKey(id: id, in: table), key.isEnabled else {
            postHotKey(id, table: table, completion); return
        }
        // A title-bar gesture brings its specific window forward with the
        // click. An automation must still be over its original front app.
        guard !isCancelled(), !ScreenLock.isLocked, target.isCurrent,
              supplied != nil || NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else {
            completion(false); return
        }
        let origin = CGEvent(source: nil)?.location ?? .zero
        let grab = grab ?? CGPoint(x: frame.midX, y: frame.minY + 10)
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: grab, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: grab, mouseButton: .left),
              SyntheticInput.post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: grab, mouseButton: .left),
                                  tap: .cghidEventTap) else { completion(false); return }
        let release: (Bool) -> Void = { switched in
            up.timestamp = DispatchTime.now().uptimeNanoseconds
            let released = SyntheticInput.post(up, tap: .cghidEventTap)
            guard !isCancelled(), !ScreenLock.isLocked else { completion(false); return }
            SyntheticInput.post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: origin, mouseButton: .left), tap: .cghidEventTap)
            completion(switched && released)
        }
        // post can report a permission failure even after sending the press.
        down.timestamp = DispatchTime.now().uptimeNanoseconds
        guard SyntheticInput.post(down, tap: .cghidEventTap) else { release(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            // The pressed window of a slow app may not be in front yet: it is
            // held, and goes along all the same.
            guard !isCancelled(), !ScreenLock.isLocked, target.isCurrent,
                  supplied != nil || NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
                  SyntheticInput.key(key.keyCode, flags: key.flags, tap: .cghidEventTap) else {
                release(false); return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { release(true) }
        }
    }

    private static func openSystemApp(_ paths: [String], _ completion: @escaping (Bool) -> Void) {
        guard let path = paths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            log("System app not found"); completion(false); return
        }
        let configuration = NSWorkspace.OpenConfiguration(); configuration.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration) { _, error in
            DispatchQueue.main.async { completion(error == nil) }
        }
    }

    // MARK: - Mouse

    private static func click(button: Int, count: Int, flags: CGEventFlags, _ completion: @escaping (Bool) -> Void) {
        guard let spec = ClickPlan.spec(button: button), (1...3).contains(count) else { completion(false); return }
        let source = CGEventSource(stateID: .hidSystemState)
        let point = CGEvent(source: nil)?.location ?? .zero
        var ok = true
        for index in 1...count {
            let down = CGEvent(mouseEventSource: source, mouseType: spec.downType, mouseCursorPosition: point, mouseButton: spec.button)
            let up = CGEvent(mouseEventSource: source, mouseType: spec.upType, mouseCursorPosition: point, mouseButton: spec.button)
            for event in [down, up] {
                event?.flags = flags
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(index))
                event?.setIntegerValueField(.mouseEventButtonNumber, value: spec.buttonNumber)
            }
            // Always post the release too, whatever the press reported.
            let pressed = SyntheticInput.post(down), released = SyntheticInput.post(up)
            ok = pressed && released && ok
        }
        completion(ok)
    }

    private static func scroll(_ p: ActionParameters, isCancelled: @escaping () -> Bool, _ completion: @escaping (Bool) -> Void) {
        let amount = p.scrollAmount ?? 3
        guard amount != Int.min,
              let steps = ScrollPlan.steps(direction: p.scrollDirection ?? "down", amount: abs(amount),
                                           durationMs: p.scrollDurationMs ?? 0) else { completion(false); return }
        let unit: CGScrollEventUnit = (p.scrollUnit ?? "lines") == "pixels" ? .pixel : .line
        let source = CGEventSource(stateID: .hidSystemState)
        func run(_ index: Int) {
            guard !isCancelled() else { completion(false); return }
            guard index < steps.count else { completion(true); return }
            let step = steps[index]
            let event = CGEvent(scrollWheelEvent2Source: source, units: unit, wheelCount: 2,
                                wheel1: step.vertical, wheel2: step.horizontal, wheel3: 0)
            guard SyntheticInput.post(event) else { completion(false); return }
            guard index + 1 < steps.count else { completion(true); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(steps[index + 1].delayMs)) { run(index + 1) }
        }
        run(0)
    }

    // MARK: - Keyboard

    static func pasteString(_ text: String, into app: NSRunningApplication?, isCancelled: @escaping () -> Bool,
                            _ completion: @escaping (Bool) -> Void) {
        guard let target = app else { completion(text.isEmpty); return }
        pasteString(text, target: target, isCancelled: isCancelled, press: {
            let source = CGEventSource(stateID: .privateState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { return false }
            for event in [down, up] {
                event.flags = .maskCommand
                event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
                event.postToPid(target.processIdentifier)
            }
            // ⌘V is dropped silently without the post-event permission.
            guard ActionPermissions.canPostEvents else { log(ActionPermissions.postEventsDenied); return false }
            return true
        }, completion)
    }

    /// Puts `text` on the clipboard, presses ⌘V, then restores whatever was there.
    /// The temporary item carries the pasteboard "transient" marker so clipboard
    /// managers (including AOM's) do not record it.
    static func pasteString(_ text: String, pasteboard: NSPasteboard = .general,
                            target: NSRunningApplication? = nil, isCancelled: @escaping () -> Bool = { false },
                            press: @escaping () -> Bool = { SyntheticInput.key(9, flags: .maskCommand) },
                            restoreDelay: TimeInterval = 0.4, _ completion: @escaping (Bool) -> Void) {
        guard !text.isEmpty, text.utf8.count <= 1_048_576 else { completion(text.isEmpty); return }
        // 7.59 (line audit W06): a paste that starts while another one's
        // temporary text is still there restores the clipboard from before
        // the first, not that temporary text.
        func allowed() -> Bool {
            guard !isCancelled(), pasteboard != .general || !ScreenLock.isLocked else { return false }
            guard let target else { return true }
            return !target.isTerminated && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
        }
        guard allowed() else { completion(false); return }
        let change = pasteboard.changeCount
        let board = ObjectIdentifier(pasteboard)
        let canType = pasteboard == .general && text.utf8.count <= 2_000
        func paste(_ copied: PasteboardSnapshot?) {
            // Another paste may have put its own text there while this one read
            // the clipboard: what was there before that one is what comes back.
            let before = transientOriginal.flatMap { $0.board == board && $0.change == pasteboard.changeCount ? $0.snapshot : nil }
            let original = before ?? copied
            guard allowed(), before != nil || pasteboard.changeCount == change else { completion(false); return }
            guard let snapshot = original else {
                guard canType else { completion(false); return }
                ActionExecutor.typeReplacementText(text, into: target, isCancelled: isCancelled) { typed in DispatchQueue.main.async { completion(typed) } }
                return
            }
            let cleared = pasteboard.clearContents()
            guard pasteboard.changeCount == cleared else { completion(false); return }
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
            guard pasteboard.writeObjects([item]) else {
                if pasteboard.changeCount == cleared { snapshot.restore(to: pasteboard) }
                transientOriginal = nil; completion(false); return
            }
            let ours = pasteboard.changeCount
            transientOriginal = (board, ours, snapshot)
            // 9.3.1: something else copied meanwhile: the clipboard from before, up to
            // 16 MB and more, is of no use any more. It stayed in memory until the
            // next paste.
            func forget() { if transientOriginal?.board == board, transientOriginal?.change == ours { transientOriginal = nil } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard pasteboard.changeCount == ours else { forget(); completion(false); return }
                let ok = allowed() && press()
                DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                    // Leave the clipboard alone if something else wrote to it meanwhile.
                    let restored = pasteboard.changeCount != ours || snapshot.restore(to: pasteboard)
                    forget()
                    completion(ok && restored)
                }
            }
        }
        if let previous = transientOriginal, previous.board == board, previous.change == change {
            paste(previous.snapshot)
        } else if pasteboard == .general {
            // Promised types can take time. Recheck focus and version after reading.
            PasteboardSnapshot.capture(pasteboard, limit: canType ? 16 << 20 : .max, then: paste)
        } else {
            paste(PasteboardSnapshot.bounded(pasteboard, limit: .max))
        }
    }

    /// The clipboard before the paste whose temporary text is on it now.
    private static var transientOriginal: (board: ObjectIdentifier, change: Int, snapshot: PasteboardSnapshot)?

    // MARK: - System

    private static func runProcess(_ path: String, _ arguments: [String], _ completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            // 7.29 (audit §4.2): the shared runner — a minute's timeout and
            // SIGKILL after it, instead of waiting forever on a stuck tool.
            let ok = AOMProcessRunner.run(path, arguments, timeout: 60).succeeded
            DispatchQueue.main.async { completion(ok) }
        }
    }

    private static func runScript(kind: String, source: String, timeout: Double, owner: UUID?, _ completion: @escaping (Bool) -> Void) {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { log("Script is empty"); completion(false); return }
        ScriptRunnerClient.shared.run(kind: kind, source: source, timeout: timeout, owner: owner) { code, output, timedOut in
            log(timedOut ? "Script timed out" : "Script completed (exit \(code))", error: code != 0 || timedOut)
            // Why a shortcut failed, unless it holds a key.
            if code != 0, !output.isEmpty, !ClipboardSecretScanner.containsAISecret(inText: output) { log(String(output.prefix(300))) }
            completion(code == 0 && !timedOut)
        }
    }

    /// Finder frontmost: ⌘⇧. toggles without restarting Finder. Otherwise flip the
    /// preference and relaunch Finder, as the defaults command always has.
    private static func toggleHiddenFiles(owner: UUID?, _ completion: @escaping (Bool) -> Void) {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" {
            completion(SyntheticInput.key(47, flags: [.maskCommand, .maskShift])); return
        }
        let script = """
        v=$(/usr/bin/defaults read com.apple.finder AppleShowAllFiles 2>/dev/null)
        if [ "$v" = "1" ] || [ "$v" = "true" ] || [ "$v" = "YES" ]; then n=false; else n=true; fi
        /usr/bin/defaults write com.apple.finder AppleShowAllFiles -bool $n && /usr/bin/killall Finder
        """
        runScript(kind: "shell", source: script, timeout: 15, owner: owner, completion)
    }

    /// Hardware brightness where the panel has it; a software dim otherwise, which
    /// never goes fully black so the screen stays recoverable.
    static func setBrightness(percent: Double) -> Bool {
        guard percent.isFinite, (0...100).contains(percent) else { return false }
        let point = NSEvent.mouseLocation
        let screen = NSScreen.containing(point)
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        let id = CGDirectDisplayID(number.uint32Value)
        return DisplayControlService.setBrightness(id, brightnessValue(percent: percent, hardware: DisplayControlService.supportsHardwareBrightness(id)))
    }
    static func brightnessValue(percent: Double, hardware: Bool) -> Float {
        let value = Float(min(100, max(0, percent)) / 100)
        return hardware ? value : max(0.1, value)
    }

    private static func startDictation(_ completion: @escaping (Bool) -> Void) {
        // Fall back to the default shortcut: press fn twice.
        func tapFn() -> Bool {
            let down = SyntheticInput.modifier("fn", down: true, held: ["fn"])
            // A false result can be an uncertain delivery, not proof nothing was posted.
            let up = SyntheticInput.modifier("fn", down: false, held: [])
            return down && up
        }
        MenuBarExtras.pressMenuItem(AppKitMenuTitles.startDictation) { pressed in
            if pressed { completion(true); return }
            let first = tapFn()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                let second = tapFn()
                completion(first && second)
            }
        }
    }

    // MARK: - Utility

    static func fileURL(_ path: String?) -> URL? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty, path.count <= 4096 else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: expanded) else { return nil }
        return URL(fileURLWithPath: expanded)
    }

    private static func playSound(_ p: ActionParameters, _ completion: @escaping (Bool) -> Void) {
        guard let url = fileURL(p.filePath) else { log("Sound file not found"); completion(false); return }
        onMain {
            guard let sound = NSSound(contentsOf: url, byReference: true) else { log("Can't play this file"); completion(false); return }
            sound.volume = Float((p.levelPercent ?? 100) / 100)
            // 7.27: a finished sound is let go at once (they were kept, up to 8).
            sound.delegate = SoundRelease.shared
            sounds.append(sound)
            if sounds.count > 8 { sounds.removeFirst(sounds.count - 8) }
            completion(sound.play())
        }
    }

    private static func speak(_ p: ActionParameters, _ completion: @escaping (Bool) -> Void) {
        let text = (p.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 5000 else { completion(false); return }
        onMain {
            let utterance = AVSpeechUtterance(string: text)
            utterance.rate = Float(p.speechRate ?? Double(AVSpeechUtteranceDefaultSpeechRate))
            if let id = p.speechVoiceID, let voice = AVSpeechSynthesisVoice(identifier: id) { utterance.voice = voice }
            hasSpoken = true
            synthesizer.speak(utterance)
            completion(true)
        }
    }

    static func notify(title: String, body: String, _ completion: @escaping (Bool) -> Void) {
        // 9.3.1: with a kind of its own it is shown under Failures Only as well,
        // which is how AOM comes: a temperature or memory alert was swallowed.
        let fallback = { onMain { GestureHUD.shared.show(title: title, detail: body.isEmpty ? nil : body, kind: .explicit); completion(true) } }
        // UNUserNotificationCenter needs a real app bundle; bare executables trap.
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { fallback(); return }
        let center = UNUserNotificationCenter.current()
        func post() {
            let content = UNMutableNotificationContent()
            content.title = title; content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)) { error in
                DispatchQueue.main.async { if error == nil { completion(true) } else { fallback() } }
            }
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: post()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in granted ? post() : fallback() }
            default: fallback()
            }
        }
    }
}

enum DisplayGeometry {
    /// Union of all display frames in CG (top-left) coordinates.
    static func unionBounds() -> CGRect {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return ids.map { CGDisplayBounds($0) }.reduce(CGRect.null) { $0.union($1) }
    }
}

/// Menu-bar items hosted by Control Center / SystemUIServer, pressed through
/// Accessibility. Their identifiers are undocumented, so a lookup that finds
/// nothing reports failure.
enum MenuBarExtras {
    enum Item {
        case notificationCenter, controlCenter
        var identifiers: [String] {
            switch self {
            case .notificationCenter: return ["com.apple.menuextra.clock"]
            case .controlCenter: return ["com.apple.menuextra.controlcenter"]
            }
        }
    }
    private static let hosts = ["com.apple.controlcenter", "com.apple.systemuiserver"]

    static func press(_ item: Item) -> Bool {
        // 9.2: a limit for each request and for all of them.
        let limit = AXDeadline(perRequest: 0.25, budget: 0.6)
        for bundleID in hosts {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { continue }
            let root = AOMAX.app(app.processIdentifier)
            guard limit.allow(root), let bar = AOMAX.element(root, "AXExtrasMenuBar"),
                  limit.allow(bar), let list = AOMAX.attribute(bar, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for child in list where limit.allow(child) {
                if let id = AOMAX.string(child, kAXIdentifierAttribute), item.identifiers.contains(id) { return AXMenuSearch.press(child) }
            }
        }
        return false
    }

    /// Chooses one of AppKit's standard items in the front app's menus, by its
    /// title in any language. `done` gets on the main thread whether it was
    /// there. 9.2: every item of every menu was read on the main thread
    /// without a limit, twice for Emoji & Symbols, and in a Korean macOS
    /// neither item was found: only their English titles, and the one Emoji &
    /// Symbols had before macOS 27, were known.
    static func pressMenuItem(_ title: String, done: @escaping (Bool) -> Void) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { done(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let pressed = AXMenuSearch.item(pid: pid, path: [nil, AppKitMenuTitles.titles(title)]).map { AXMenuSearch.press($0) } ?? false
            DispatchQueue.main.async { done(pressed) }
        }
    }
}
