import AOMCore
import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import CoreWLAN
import IOBluetooth

// 3.1.0 parity actions: the remaining BetterTouchTool, Paste and CleanShot X
// features that run locally (no cloud, Magic Mouse or Stream Deck). Pure logic
// sits in small enums so it is unit tested; the system calls stay in
// `ParityActions`, which `ActionExecutor` reaches only without a test hook.

// MARK: - OCR

enum ScreenTextSearch {
    /// Approximate box of `query` inside the first line that contains it, in
    /// the lines' pixel space. Glyphs are taken as evenly wide inside a line,
    /// which is close enough to click a word or a short phrase.
    static func locate(_ query: String, in lines: [TextLayoutLine]) -> CGRect? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        for line in lines {
            guard let range = line.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let total = CGFloat(max(1, line.text.count))
            let start = CGFloat(line.text.distance(from: line.text.startIndex, to: range.lowerBound))
            let length = CGFloat(line.text.distance(from: range.lowerBound, to: range.upperBound))
            return CGRect(x: line.box.minX + line.box.width * start / total, y: line.box.minY,
                          width: max(1, line.box.width * length / total), height: line.box.height)
        }
        return nil
    }

    /// Image pixels to global points (top-left origin) for a capture.
    static func globalPoint(_ pixel: CGPoint, imageSize: CGSize, globalRect: CGRect) -> CGPoint {
        guard imageSize.width > 0, imageSize.height > 0 else { return globalRect.origin }
        return CGPoint(x: globalRect.minX + pixel.x * globalRect.width / imageSize.width,
                       y: globalRect.minY + pixel.y * globalRect.height / imageSize.height)
    }
}

// MARK: - Dispatcher

enum ParityActions {
    static let handled: Set<ActionType> = [
        .saveSelectedText, .transformSelectedText, .searchSelectedText, .speakSelectedText,
        .pasteClipboardItem, .transformClipboardText, .saveClipboard, .restoreClipboard, .clearClipboard,
        .chooseMenuItem, .showContextMenu, .activatePreviousApp, .quitAppUnderCursor, .hideAppUnderCursor,
        .activateWindowByTitle, .minimizeAppWindows, .gatherWindowsToPointerDisplay, .tileFrontWindowsSideBySide,
        .switchInputSource, .setSoundInput, .toggleDisplayMirroring, .setDisplayInputSource, .toggleXDRBrightness, .ejectAllDisks, .toggleDockAutoHide,
        .bluetoothDevice, .setWiFiPower, .setBluetoothPower, .setAirplaneMode, .dismissNotifications, .showEmojiPicker,
        .showMenuBarStrip,
        .recognizeScreenText, .sendMIDI, .pickScreenColor, .hapticFeedback,
        .restartRecording, .runScene, .convertKeyboardLayout]

    static func handles(_ type: ActionType) -> Bool { handled.contains(type) }

    /// The monitor input a step without one switches to: HDMI 1. A new step
    /// showed it and failed, and it couldn't be chosen, being chosen already.
    static let defaultDisplayInput = 0x11

    @MainActor private static var savedClipboard: PasteboardSnapshot?
    @MainActor private static let synthesizer = AVSpeechSynthesizer()
    @MainActor private static var sampler: NSColorSampler?

    static func perform(_ action: TriggerAction, isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void) {
        let work = { MainActor.assumeIsolated { dispatch(action, isCancelled: isCancelled, completion: completion) } }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private static func log(_ message: String, error: Bool = true) {
        GestureLog.shared.logFromAnyThread(message, level: error ? .error : .action)
    }

    private static func needsAccessibility(_ completion: (Bool) -> Void) -> Bool {
        guard AXIsProcessTrusted() else {
            log("This step needs Accessibility permission for AOM.")
            completion(false); return true
        }
        return false
    }

    @MainActor
    private static func dispatch(_ action: TriggerAction, isCancelled: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        guard !isCancelled() else { completion(false); return }
        let p = action.parameters
        switch action.actionType {
        // Selected text
        case .saveSelectedText:
            let name = nonEmpty(p.variableName) ?? "selection"
            SelectedTextReader.read(isCancelled: isCancelled) { text in
                guard let text, !text.isEmpty else { log("No selected text"); completion(false); return }
                if text.count > 512 { log("Selected text was shortened to 512 characters for the variable", error: false) }
                completion(WorkflowVariables.set(name, value: TextActionSupport.variableValue(text)))
            }
        case .transformSelectedText:
            let target = NSWorkspace.shared.frontmostApplication
            guard let transform = TextTransform(rawValue: p.textTransform ?? "") else { log("Choose a text transform"); completion(false); return }
            SelectedTextReader.read(isCancelled: isCancelled) { text in
                guard let text, !text.isEmpty, !isCancelled() else { log("No selected text"); completion(false); return }
                let result = transform.apply(text)
                guard result != text else { completion(true); return }
                ExtendedActions.pasteString(result, into: target, isCancelled: isCancelled, completion)
            }
        case .searchSelectedText:
            let template = nonEmpty(p.url) ?? TextActionSupport.defaultSearchURL
            SelectedTextReader.read(isCancelled: isCancelled) { text in
                guard let text, let url = TextActionSupport.searchURL(template: template, query: text) else {
                    log("No selected text to search for"); completion(false); return
                }
                completion(NSWorkspace.shared.open(url))
            }
        case .speakSelectedText:
            if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate); completion(true); return }
            SelectedTextReader.read(isCancelled: isCancelled) { text in
                guard let text, !text.isEmpty else { log("No selected text to speak"); completion(false); return }
                synthesizer.speak(AVSpeechUtterance(string: String(text.prefix(20_000))))
                completion(true)
            }

        // Clipboard
        case .pasteClipboardItem: pasteHistoryItem(p, isCancelled: isCancelled, completion)
        case .transformClipboardText:
            guard let transform = TextTransform(rawValue: p.textTransform ?? "") else { completion(false); return }
            completion(transformClipboard(.general, using: transform, isCancelled: isCancelled))
        case .saveClipboard:
            PasteboardSnapshot.capture(.general) { copy in
                guard !isCancelled() else { completion(false); return }
                guard let copy else { log("The clipboard changed while it was being saved"); completion(false); return }
                savedClipboard = copy
                completion(true)
            }
        case .restoreClipboard:
            guard let saved = savedClipboard else { log("Nothing was saved with Save Clipboard Contents"); completion(false); return }
            let restored = saved.restore(to: .general)
            // 9.2: the clipboard has it again; a large copy isn't kept beside it until AOM quits.
            if restored, saved.size > 16 << 20 { savedClipboard = nil }
            completion(restored)
        case .clearClipboard:
            NSPasteboard.general.clearContents()
            completion(true)

        // Menus and apps
        case .chooseMenuItem:
            if needsAccessibility(completion) { return }
            guard let path = nonEmpty(p.menuPath) else { log("Enter a menu path such as File > Save"); completion(false); return }
            guard let app = application(bundleID: p.targetApplicationBundleID) else { log("The app is not running"); completion(false); return }
            let pid = app.processIdentifier
            ask(pid: pid, { MenuPath.choose(path, pid: pid) }) { problem in
                if let problem { log(problem) }
                completion(problem == nil)
            }
        case .showContextMenu:
            if needsAccessibility(completion) { return }
            showContextMenu(completion)
        case .activatePreviousApp:
            guard let app = AppActivationHistory.shared.previousApp() else { log("No previous app"); completion(false); return }
            if app.isHidden { app.unhide() }
            completion(app.activate())
        case .quitAppUnderCursor, .hideAppUnderCursor:
            let point = CGEvent(source: nil)?.location ?? .zero
            guard let pid = OnScreenWindow.owner(at: point, in: OnScreenWindow.current(), excluding: getpid()),
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                  app.bundleIdentifier != "com.apple.finder" || action.actionType == .hideAppUnderCursor else {
                log("No app window under the pointer"); completion(false); return
            }
            completion(action.actionType == .quitAppUnderCursor ? app.askToQuit() : app.hide())

        // Windows
        case .activateWindowByTitle:
            if needsAccessibility(completion) { return }
            guard let query = nonEmpty(p.windowTitleQuery) else { log("Enter part of the window title"); completion(false); return }
            activateWindow(titleMatching: query, bundleID: nonEmpty(p.targetApplicationBundleID), completion)
        case .minimizeAppWindows:
            if needsAccessibility(completion) { return }
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { completion(false); return }
            ask({ minimizeWindows(pid: pid) }) { count, failed in
                if failed > 0 { log("\(failed) of \(count) windows could not be minimized") }
                completion(ActionOutcome.batch(attempted: count, failed: failed))
            }
        case .gatherWindowsToPointerDisplay:
            if needsAccessibility(completion) { return }
            gatherWindows(completion)
        case .tileFrontWindowsSideBySide:
            if needsAccessibility(completion) { return }
            tileFrontWindows(completion)

        // System
        case .switchInputSource:
            guard let source = InputSources.select(p.inputSourceID) else { log("Input source not found or not enabled"); completion(false); return }
            GestureHUD.shared.show(title: source.name, icon: "globe")
            completion(true)
        case .setSoundInput:
            let uid = p.audioInputUID ?? ""
            guard AudioOutputService.inputDevices().contains(where: { $0.uid == uid }) else { log("Choose a connected input device"); completion(false); return }
            guard AudioOutputService.selectInput(uid: uid) else { log("macOS did not switch the input device"); completion(false); return }
            completion(true)
        case .toggleDisplayMirroring:
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = DisplayMirroring.toggle()
                DispatchQueue.main.async {
                    if !ok { log("Mirroring needs two or more displays") }
                    completion(ok)
                }
            }
        case .setDisplayInputSource:
            // 9.3.1: what the form shows until another one is chosen.
            let number = p.displayInputCode ?? defaultDisplayInput
            guard (0...65535).contains(number), MonitorVCP.validInputSource(UInt16(number)) else {
                log("Choose a valid monitor DDC input source"); completion(false); return
            }
            let externals = DisplayControlService.displays().filter { !$0.isBuiltIn }
            let screens: [DisplayInputTargeting.Screen] = NSScreen.screens.compactMap { screen in
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
                return .init(id: id, frame: screen.frame)
            }
            let pointer = NSEvent.mouseLocation
            let hitsExternal = screens.contains { external in
                externals.contains(where: { $0.displayID == external.id }) &&
                    external.frame.insetBy(dx: -1, dy: -1).contains(pointer)
            }
            let focused = !hitsExternal && externals.count > 1
                ? DisplayInputTargeting.focusedWindowScreenID(screens: screens,
                    primaryHeight: NSScreen.screens.first?.frame.maxY ?? 0) : nil
            guard let selectedID = DisplayInputTargeting.choose(
                externalIDs: externals.map(\.displayID), screens: screens,
                pointer: pointer, focusedScreenID: focused) else {
                log("Point at the intended external monitor, or focus a window on it before switching inputs")
                completion(false)
                return
            }
            let accepted = MonitorControls.shared.requestRaw(selectedID, .inputSource, UInt16(number)) { result in
                if result != .applied { log("Monitor DDC input switch was not acknowledged; check DDC/CI support") }
                completion(result == .applied)
            }
            if !accepted { log("No writable DDC input control for this display"); completion(false) }
        case .toggleXDRBrightness:
            // The unverified transparent Metal overlay technique does not
            // unlock panel backlight output; refuse until validated on real XDR hardware.
            log("XDR extra brightness requires verified built-in Liquid Retina XDR hardware control")
            completion(false)
        case .ejectAllDisks: ejectAll(completion)
        case .toggleDockAutoHide:
            let value: String
            switch p.switchMode ?? "toggle" {
            case "on": value = "true"
            case "off": value = "false"
            default: value = "not autohide"
            }
            let script = "tell application \"System Events\" to tell dock preferences to set autohide to \(value)"
            // Apple Events failures explained, -600 asked once more.
            AppleEventScripts.run(script, action: "Dock hiding", timeout: 10, completion: completion)
        case .bluetoothDevice: bluetooth(p, completion)
        case .setWiFiPower:
            guard let interface = CWWiFiClient.shared().interface() else { log("No Wi-Fi interface"); completion(false); return }
            let on: Bool
            switch p.switchMode ?? "toggle" {
            case "on": on = true
            case "off": on = false
            default: on = !interface.powerOn()
            }
            do {
                try interface.setPower(on)
                GestureHUD.shared.show(title: on ? "Wi-Fi On" : "Wi-Fi Off", icon: on ? "wifi" : "wifi.slash")
                completion(true)
            } catch { log("Wi-Fi: \(error.localizedDescription)"); completion(false) }
        case .setBluetoothPower:
            let on: Bool
            switch p.switchMode ?? "toggle" {
            case "on": on = true
            case "off": on = false
            default: on = !AOMRadios.bluetoothOn
            }
            let done = AOMRadios.setBluetooth(on)
            if done { GestureHUD.shared.show(title: on ? "Bluetooth On" : "Bluetooth Off", icon: "dot.radiowaves.left.and.right") }
            else { log("Bluetooth power didn't change") }
            completion(done)
        case .setAirplaneMode:
            let on: Bool?
            switch p.switchMode ?? "toggle" {
            case "on": on = true
            case "off": on = false
            default: on = nil
            }
            // 7.5 (Codex D02): the HUD, the log and the result say the same thing.
            AOMRadios.setAirplaneModeInBackground(on) { outcome in
                if !outcome.succeeded { log("Airplane Mode: \(outcome.title). \(outcome.detail ?? "")") }
                GestureHUD.shared.show(title: outcome.title, detail: outcome.detail,
                                       icon: outcome.succeeded ? (outcome.on ? "airplane" : "wifi") : "exclamationmark.triangle")
                completion(outcome.succeeded)
            }
        case .showMenuBarStrip:
            MenuBarStripController.shared.toggle()
            completion(true)
        case .dismissNotifications:
            NotificationDismisser.dismissAllInBackground { closed in
                switch closed {
                case .success(let count):
                    GestureHUD.shared.show(title: count == 0 ? "No Notifications" : "Closed \(count) Notification\(count == 1 ? "" : "s")", icon: "bell.slash")
                    completion(true)
                case .failure(let error):
                    log(error.message)
                    completion(false)
                }
            }
        case .showEmojiPicker:
            MenuBarExtras.pressMenuItem(AppKitMenuTitles.emojiAndSymbols) { pressed in
                completion(pressed || SyntheticInput.key(49, flags: [.maskControl, .maskCommand]))
            }

        // Utility
        case .recognizeScreenText: recognizeScreenText(p, isCancelled: isCancelled, completion)
        case .sendMIDI:
            let kind = MIDIMessage.Kind(rawValue: p.midiMessage ?? "") ?? .noteOn
            let bytes = MIDIMessage.bytes(kind, channel: p.midiChannel ?? 1, number: p.midiNumber ?? 60, value: p.midiValue ?? 100)
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = MIDIOutput.shared.send(bytes)
                DispatchQueue.main.async {
                    if !ok { log("MIDI message could not be sent") }
                    completion(ok)
                }
            }
        case .pickScreenColor:
            let picker = NSColorSampler()
            sampler = picker
            picker.show { [weak picker] color in
                AOMMain.async {
                    guard let picker, sampler === picker else { completion(false); return }
                    sampler = nil
                    guard let color else { completion(false); return }
                    let hex = ColorHex.string(color)
                    completion(finishColor(hex, variable: nonEmpty(p.variableName), active: !isCancelled(),
                        copy: { AOMPlainText.write($0) },
                        store: { WorkflowVariables.set($0, value: $1) },
                        didCopy: { GestureHUD.shared.show(title: "Color Copied", detail: hex, icon: "eyedropper") }))
                }
            }
        case .hapticFeedback:
            let pattern: NSHapticFeedbackManager.FeedbackPattern
            switch p.hapticPattern {
            case "alignment": pattern = .alignment
            case "levelChange": pattern = .levelChange
            default: pattern = .generic
            }
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
            completion(true)
        case .restartRecording:
            guard ScreenRecordingService.shared.isRecording else { log("No screen recording in progress"); completion(false); return }
            ScreenRecordingService.shared.restartRecording()
            completion(true)
        // 7.22
        case .runScene:
            let scenes = SceneStore.shared.scenes
            guard let scene = scenes.first(where: { $0.id.uuidString == p.sceneID })
                    ?? scenes.first(where: { $0.name.caseInsensitiveCompare(nonEmpty(p.sceneName) ?? "\u{0}") == .orderedSame }) else {
                log("Choose a scene to run"); completion(false); return
            }
            guard !SceneRunner.shared.isRunning else { log("A scene is already running"); completion(false); return }
            SceneRunner.shared.run(scene) { results in
                completion(!results.contains { $0.isFailure })
            }
        case .convertKeyboardLayout:
            KeyboardLayoutFixer.run(isCancelled: isCancelled) { ok, message in
                if let message { log(message, error: !ok) }
                completion(ok)
            }
        default:
            completion(false)
        }
    }

    static func finishColor(_ hex: String, variable: String?, active: Bool,
                            copy: (String) -> Bool, store: (String, String) -> Bool, didCopy: () -> Void) -> Bool {
        guard active, copy(hex) else { return false }
        let stored = variable.map { store($0, hex) } ?? true
        didCopy()
        return stored
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    @MainActor
    private static func application(bundleID: String?) -> NSRunningApplication? {
        if let bundleID = nonEmpty(bundleID) {
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        }
        return NSWorkspace.shared.frontmostApplication
    }

    // MARK: Clipboard

    @MainActor
    static func transformClipboard(_ board: NSPasteboard, using transform: TextTransform,
                                   isCancelled: () -> Bool = { false }) -> Bool {
        let version = board.changeCount
        guard let text = board.string(forType: .string) else { log("The clipboard holds no text"); return false }
        let result = transform.apply(text)
        let expiry = PasteboardSnapshot.expiryType
        var entry = [NSPasteboard.PasteboardType.string.rawValue: Data(result.utf8)]
        if AOMPasteboardPrivacy.isMarkedPrivate(board) {
            entry = PasteboardSnapshot.privateText(result)
            entry[expiry] = board.data(forType: NSPasteboard.PasteboardType(expiry))
        }
        guard !isCancelled(), version == board.changeCount else { return false }
        return PasteboardSnapshot(items: [entry]).restore(to: board)
    }

    @MainActor
    static func canPaste(_ entry: ClipboardEntry, from board: UUID?, store: ClipboardStore, cancelled: Bool) -> Bool {
        guard !cancelled, let live = store.visibleEntries(revealing: board).first(where: { $0.id == entry.id }),
              !live.hasExpired(at: Date()), live.contentVersion == entry.contentVersion else { return false }
        return board.map { live.pinboardIDs.contains($0) } ?? true
    }

    @MainActor
    private static func pasteHistoryItem(_ p: ActionParameters, isCancelled: @escaping () -> Bool, _ completion: @escaping (Bool) -> Void) {
        let store = ClipboardStore.shared
        var boardID: UUID?
        var pool = store.visibleEntries()
        if let name = nonEmpty(p.pinboardName) {
            guard let board = store.boards.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                log("No pinboard named “\(name)”"); completion(false); return
            }
            boardID = board.id
            pool = store.filtered(board: board.id)
        }
        guard (p.clipboardItemIndex ?? 1) > 0 else { completion(false); return }
        let index = (p.clipboardItemIndex ?? 1) - 1
        guard pool.indices.contains(index) else { log("The clipboard history has no item \(index + 1)"); completion(false); return }
        guard let target = NSWorkspace.shared.frontmostApplication, target.processIdentifier != getpid(),
              AXIsProcessTrusted(), !ScreenLock.isLocked, !PresetManager.isUIPreview, !PresetManager.isRunningTests else {
            log("Direct paste is unavailable. Clipboard unchanged."); completion(false); return
        }
        let entry = pool[index]
        let originalVersion = NSPasteboard.general.changeCount
        Task { @MainActor in
            let canCommit = {
                ClipboardStackPasteMonitor.isFrontmost(target) && !ScreenLock.isLocked && AXIsProcessTrusted()
                    && canPaste(entry, from: boardID, store: store, cancelled: isCancelled())
            }
            guard NSPasteboard.general.changeCount == originalVersion, canCommit() else { completion(false); return }
            do {
                let version = try await store.writeAsync(entryIDs: [entry.id],
                    plainText: store.settings.pastesPlainText(into: target.bundleIdentifier, explicitPlainText: p.pastePlainText),
                    playSound: false, shouldCommit: canCommit)
                // Never activate a different app and never post a global ⌘V.
                // The clipboard may have a newer copy by the time delivery resumes.
                let result = await ClipboardPasteDelivery.deliver(version: version, environment: .init(
                    relinquishFocus: {},
                    targetIsAlive: { !target.isTerminated && !ScreenLock.isLocked },
                    targetIsFrontmost: { ClipboardStackPasteMonitor.isFrontmost(target) },
                    activateTarget: { false },
                    clipboardVersion: { NSPasteboard.general.changeCount },
                    send: { canCommit() && ClipboardStackPasteMonitor.sendPaste(to: target) }), attempts: 1)
                if result != .pasted { log("Paste cancelled: the original destination or clipboard is no longer available.") }
                completion(result == .pasted)
            } catch is CancellationError {
                completion(false)
            } catch {
                log("Clipboard item could not be written: \(error.localizedDescription)"); completion(false)
            }
        }
    }

    // MARK: Menus and windows

    /// Questions to other apps, in the background and with a limit in `work`.
    /// 9.2 (re-review 13-9): they were asked on the main thread without one,
    /// so an app that hung, or one that answers when its menu or dialog is
    /// closed again, held all of AOM. AOM's own answers (`pid`) stay there.
    @MainActor
    private static func ask<Answer>(pid: pid_t? = nil, _ work: @escaping () -> Answer, then: @escaping @MainActor (Answer) -> Void) {
        if pid == getpid() { then(work()); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let answer = work()
            AOMMain.async { then(answer) }
        }
    }

    @MainActor
    private static func showContextMenu(_ completion: @escaping (Bool) -> Void) {
        let point = CGEvent(source: nil)?.location ?? .zero
        guard let pid = OnScreenWindow.current().first(where: { $0.alpha > 0 && $0.bounds.contains(point) })?.pid, pid != getpid() else {
            completion(secondaryClick(at: point)); return
        }
        ask({ menuShown(at: point, by: pid) }) { shown in completion(shown || secondaryClick(at: point)) }
    }

    /// Whether what lies at `point` showed its menu, or the thing around it.
    private static func menuShown(at point: CGPoint, by pid: pid_t) -> Bool {
        let limit = AXDeadline(perRequest: 0.25, budget: 0.6), app = AOMAX.app(pid)
        var hit: AXUIElement?
        guard limit.allow(app), AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success,
              var current = hit else { return false }
        for _ in 0..<6 {
            guard limit.allow(current) else { return false }
            if AX.actions(current).contains(kAXShowMenuAction as String) {
                // Many apps answer when their menu is closed again.
                let answer = AXUIElementPerformAction(current, kAXShowMenuAction as CFString)
                return answer == .success || answer == .cannotComplete
            }
            guard limit.allow(current), let parent = AX.element(current, kAXParentAttribute) else { return false }
            current = parent
        }
        return false
    }

    /// Elements without AXShowMenu still answer a secondary click.
    @MainActor
    private static func secondaryClick(at point: CGPoint) -> Bool {
        guard let down = CGEvent(mouseEventSource: nil, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right),
              let up = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right) else { return false }
        // Always post the release too, whatever the press reported.
        let pressed = SyntheticInput.post(down), released = SyntheticInput.post(up)
        return pressed && released
    }

    @MainActor
    private static func activateWindow(titleMatching query: String, bundleID: String?, _ completion: @escaping (Bool) -> Void) {
        var apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && (bundleID == nil || $0.bundleIdentifier == bundleID)
        }
        // Recently used apps first, so the most likely window wins a tie.
        // 9.3.1: all of them; it was the one in front, then the order of launch.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        apps = byRecentUse(apps, id: \.processIdentifier, recent: [front].compactMap { $0 } + AppActivationHistory.shared.recentPIDs())
        ask({ window(titleMatching: query, of: apps) }) { found in
            guard let found else { log("No window title matches “\(query)”"); completion(false); return }
            if found.app.isHidden { found.app.unhide() }
            // It has just answered; this is for one that begins to hang.
            AXUIElementSetMessagingTimeout(found.window, 0.25)
            AXUIElementPerformAction(found.window, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(found.window, kAXMainAttribute as CFString, kCFBooleanTrue)
            completion(found.app.activate())
        }
    }

    /// Pure: `items` in the order of `recent`, then the others as they were.
    static func byRecentUse<Item>(_ items: [Item], id: (Item) -> pid_t, recent: [pid_t]) -> [Item] {
        let places = items.map { item in recent.firstIndex(of: id(item)) ?? Int.max }
        return items.indices.sorted { (places[$0], $0) < (places[$1], $1) }.map { items[$0] }
    }

    /// The first window whose title matches, out of the Dock again.
    private static func window(titleMatching query: String, of apps: [NSRunningApplication]) -> (app: NSRunningApplication, window: AXUIElement)? {
        let limit = AXDeadline(perRequest: 0.25, budget: 2)
        for app in apps {
            for window in AX.windows(pid: app.processIdentifier, within: limit)
            where limit.allow(window) && WindowGeometry.titleMatches(AX.string(window, kAXTitleAttribute) ?? "", query: query) {
                if limit.allow(window), AX.bool(window, kAXMinimizedAttribute) == true {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                return (app, window)
            }
        }
        return nil
    }

    private static func minimizeWindows(pid: pid_t) -> (count: Int, failed: Int) {
        let limit = AXDeadline(perRequest: 0.5, budget: 3)
        let windows = AX.windows(pid: pid, within: limit).filter {
            limit.allow($0) && AX.isStandardWindow($0) && AX.bool($0, kAXMinimizedAttribute) != true
        }
        let failed = windows.filter { window in
            guard limit.allow(window) else { return true }
            let answer = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            return answer != .success && answer != .cannotComplete
        }
        return (windows.count, failed.count)
    }

    @MainActor
    private static func gatherWindows(_ completion: @escaping (Bool) -> Void) {
        let manager = WindowManager.shared
        let displays = manager.screens()
        let point = CGEvent(source: nil)?.location ?? .zero
        guard let target = displays.firstIndex(where: { $0.frame.contains(point) }) else { completion(false); return }
        manager.readWindows { windows in
            guard let windows else { completion(false); return }
            let placements = windows.compactMap { window -> (WindowManager.Target, CGRect)? in
                guard let source = WindowGeometry.screenIndex(for: window.frame, screens: displays.map(\.frame)), source != target else { return nil }
                return (window.target, WindowGeometry.carried(window.frame, from: displays[source].visible, to: displays[target].visible))
            }
            guard !placements.isEmpty else { log("Every window is already on this display", error: false); completion(true); return }
            manager.applyPlacements(placements) { moved, failed in
                log("Gathered \(moved) windows\(failed > 0 ? ", \(failed) could not move" : "")", error: failed > 0)
                // Some windows left behind is a failure, not a success (3.3.1, alongside audit F09).
                completion(ActionOutcome.batch(attempted: moved + failed, failed: failed))
            }
        }
    }

    @MainActor
    private static func tileFrontWindows(_ completion: @escaping (Bool) -> Void) {
        let manager = WindowManager.shared
        manager.readWindows { windows in
            guard let windows else { completion(false); return }
            var picked: [WindowManager.OpenWindow] = []
            for window in OnScreenWindow.current() where window.layer == 0 && window.pid != getpid() {
                guard let match = windows.first(where: { candidate in
                    candidate.target.pid == window.pid && WindowGeometry.close(candidate.frame, window.bounds)
                        && !picked.contains(where: { $0.target === candidate.target })
                }) else { continue }
                picked.append(match)
                if picked.count == 2 { break }
            }
            let displays = manager.screens()
            guard picked.count == 2,
                  let index = WindowGeometry.screenIndex(for: picked[0].frame, screens: displays.map(\.frame)) else {
                log("Two accessible windows are needed"); completion(false); return
            }
            let halves = WindowGeometry.sideBySide(in: displays[index].visible)
            let margin = TitleBarWindowSnap.margin()
            manager.applyPlacements([(picked[0].target, WindowGeometry.inset(halves.left, margin: margin)),
                                     (picked[1].target, WindowGeometry.inset(halves.right, margin: margin))]) { moved, _ in completion(moved == 2) }
        }
    }

    // MARK: System

    @MainActor
    private static func ejectAll(_ completion: @escaping (Bool) -> Void) {
        let keys: Set<URLResourceKey> = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey,
                                         .volumeIsRootFileSystemKey, .volumeIsInternalKey]
        DispatchQueue.global(qos: .userInitiated).async {
            let volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? [])
                .filter { url in
                    guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsRootFileSystem != true else { return false }
                    return values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsLocal == false
                }
            var failed: [String] = []
            for volume in volumes {
                do { try NSWorkspace.shared.unmountAndEjectDevice(at: volume) }
                catch {
                    // 9.3.1: a disk with two volumes goes with the first, and
                    // the step failed for the second, gone by then.
                    if FileManager.default.fileExists(atPath: volume.path) { failed.append(volume.lastPathComponent) }
                }
            }
            DispatchQueue.main.async {
                if volumes.isEmpty { GestureHUD.shared.show(title: "No Disks to Eject", icon: "eject") }
                else if failed.isEmpty { GestureHUD.shared.show(title: "Ejected \(volumes.count) Disk\(volumes.count == 1 ? "" : "s")", icon: "eject") }
                else { log("Couldn't eject: \(failed.joined(separator: ", ")) — a file may be open") }
                completion(failed.isEmpty)
            }
        }
    }

    @MainActor
    private static func bluetooth(_ p: ActionParameters, _ completion: @escaping (Bool) -> Void) {
        guard let wanted = nonEmpty(p.bluetoothDevice) else { log("Choose a paired Bluetooth device"); completion(false); return }
        let mode = p.switchMode ?? "toggle"
        DispatchQueue.global(qos: .userInitiated).async {
            let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
            let address = wanted.replacingOccurrences(of: ":", with: "-").lowercased()
            guard let device = devices.first(where: {
                $0.name?.caseInsensitiveCompare(wanted) == .orderedSame || $0.addressString?.lowercased() == address
            }) else {
                DispatchQueue.main.async { log("No paired Bluetooth device named “\(wanted)”"); completion(false) }
                return
            }
            let connect = mode == "on" || (mode == "toggle" && !device.isConnected())
            let result = connect ? device.openConnection() : device.closeConnection()
            DispatchQueue.main.async {
                let ok = result == kIOReturnSuccess
                if ok { GestureHUD.shared.show(title: "\(device.name ?? wanted) \(connect ? "Connected" : "Disconnected")", icon: "antenna.radiowaves.left.and.right") }
                else { log("Bluetooth \(connect ? "connect" : "disconnect") failed (\(String(format: "0x%08X", result)))") }
                completion(ok)
            }
        }
    }

    static func pairedBluetoothNames() -> [String] {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).compactMap(\.name).sorted()
    }

    // MARK: OCR

    @MainActor
    private static func recognizeScreenText(_ p: ActionParameters, isCancelled: @escaping () -> Bool, _ completion: @escaping (Bool) -> Void) {
        guard ScreenCaptureService.hasPermission else { log("Finding text needs Screen Recording permission"); completion(false); return }
        let click = p.imageMatchClick ?? false
        if click, needsAccessibility(completion) { return }
        let point = CGEvent(source: nil)?.location ?? .zero
        let bounds = NSScreen.screens.compactMap { screen -> CGRect? in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayBounds($0.uint32Value) }
        }
        guard let display = bounds.first(where: { $0.contains(point) }) ?? bounds.first else { completion(false); return }
        let name = nonEmpty(p.variableName) ?? "screenText"
        let query = nonEmpty(p.text)
        Task { @MainActor in
            do {
                let capture = try await ScreenCaptureService.shared.captureArea(display, showsCursor: false, pixelSnap: true)
                let result = try await TextRecognitionService.recognize(capture.image, options: TextRecognitionOptions.fromSettings())
                guard !isCancelled() else { completion(false); return }
                guard let query else {
                    let stored = WorkflowVariables.set(name, value: TextActionSupport.variableValue(result.text))
                    completion(stored && !result.text.isEmpty)
                    return
                }
                guard let box = ScreenTextSearch.locate(query, in: result.lines) else {
                    WorkflowVariables.set(name, value: "false")
                    log("“\(query)” is not on screen", error: false)
                    completion(false)
                    return
                }
                let target = ScreenTextSearch.globalPoint(CGPoint(x: box.midX, y: box.midY),
                                                          imageSize: CGSize(width: capture.image.width, height: capture.image.height),
                                                          globalRect: capture.globalRect)
                guard WorkflowVariables.setMatch(name, point: target) else { completion(false); return }
                if click {
                    guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: target, mouseButton: .left),
                          let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: target, mouseButton: .left) else {
                        completion(false); return
                    }
                    let pressed = SyntheticInput.post(down), released = SyntheticInput.post(up)
                    completion(pressed && released)
                    return
                }
                completion(true)
            } catch {
                log("Text search: \(error.localizedDescription)")
                completion(false)
            }
        }
    }
}
