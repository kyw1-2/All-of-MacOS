import AOMCore
import AppKit
import Carbon
import SwiftUI

/// 7.25 (DeepSeek 2026-11-28 §5.4, Keyboard Maestro's recorder): what the
/// user does — clicks, keys, typing, switching apps — becomes steps of the
/// automation being edited.
///
/// Recording is listen-only (a passive event tap; nothing is swallowed) and
/// skips AOM's own events and windows. Esc stops it. While it runs the
/// automations are paused, so recording a shortcut does not also run it.
struct MacroRecordedEvent: Equatable {
    enum Kind: Equatable {
        /// `normalized`: in the visible frame of the display it was on, y from
        /// the top — what Move Mouse To Position replays on any resolution.
        case click(button: Int, count: Int, normalized: CGPoint, modifiers: UInt, target: ClickTarget = ClickTarget())
        /// `korean`: typed through the 2-set Korean input method, so
        /// `characters` are the Latin keys the IME composed (dkssud → 안녕).
        case key(code: UInt16, characters: String, modifiers: UInt, korean: Bool = false)
        case activate(path: String, name: String)
        /// 9.5: the left button went down at one place and up at another; the
        /// click that began it was told before.
        case drag(from: CGPoint, start: ClickTarget, to: CGPoint, end: ClickTarget, modifiers: UInt)
        /// 9.5: in points; a positive one shows what is above, or to the left.
        case scroll(dx: Double, dy: Double, normalized: CGPoint, target: ClickTarget = ClickTarget())
    }
    var time: TimeInterval
    var kind: Kind
}

/// Where a recorded click was, beyond its display-relative point (review of
/// 7.25: multi-display replays used the display under the pointer).
struct ClickTarget: Equatable {
    /// The display the click was on.
    var display: UInt32?
    /// The click inside the window it hit, 0…1, y from the top.
    var windowPoint: CGPoint?
    /// A titled or identified control under the click (AX).
    var element: Element?

    struct Element: Equatable {
        var title: String
        var identifier: String
        var role: String
        var bundleID: String
    }
}

/// Pure: recorded events → automation steps.
enum MacroRecording {
    /// A pause at least this long becomes a Wait step.
    static let waitThreshold: TimeInterval = 1.5
    /// The longest Wait a recording writes.
    static let maxWait: TimeInterval = 30
    /// Two presses this close (and this near) are one double click.
    static let doubleClickWindow: TimeInterval = 0.5

    /// Keys that are commands even without ⌘/⌃: return, tab, delete,
    /// forward delete, the arrows, Home/End/Page Up/Page Down and F1–F20.
    static let commandKeyCodes: Set<UInt16> = [36, 76, 48, 51, 117, 123, 124, 125, 126, 115, 119, 116, 121,
                                                122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107,
                                                113, 106, 64, 79, 80, 90]

    static func steps(_ events: [MacroRecordedEvent]) -> [TriggerAction] {
        var builder = Builder()
        for event in events { builder.add(event) }
        return builder.steps
    }

    /// The steps so far, event by event. 9.2 (re-review 13-26): the recording
    /// bar had them all made anew for every key and click.
    struct Builder {
        private var made: [TriggerAction] = []
        private var counted = Tally()
        private var pendingText = ""
        private var pendingKorean = false
        private var lastTime: TimeInterval?
        private var lastClick: (time: TimeInterval, point: CGPoint, button: Int, modifiers: UInt)?
        /// The steps the last press made, for when it becomes a drag.
        private var pressSteps: Set<UUID> = []
        private var lastScroll: (start: TimeInterval, end: TimeInterval, dx: Double, dy: Double)?

        /// With the text that is still being typed.
        var steps: [TriggerAction] { typing.map { made + [$0] } ?? made }
        var tally: Tally {
            var all = counted
            if !pendingText.isEmpty { all.texts += 1 }
            return all
        }

        private var typing: TriggerAction? {
            guard !pendingText.isEmpty else { return nil }
            var action = TriggerAction(actionType: .typeText)
            action.parameters.text = pendingKorean ? HangulLayoutConverter.toHangul(pendingText) : pendingText
            return action
        }

        private mutating func append(_ step: TriggerAction) {
            made.append(step)
            counted.count(step.actionType)
        }

        private mutating func flushText() {
            guard let typing else { return }
            append(typing)
            pendingText = ""
        }

        mutating func add(_ event: MacroRecordedEvent) {
            // The time a drag took is no pause.
            var isDrag = false
            if case .drag = event.kind { isDrag = true }
            if !isDrag, let lastTime, event.time - lastTime >= waitThreshold {
                flushText()
                var wait = TriggerAction(actionType: .wait)
                let seconds = min(maxWait, event.time - lastTime)
                wait.parameters.waitMs = Int((seconds * 10).rounded()) * 100
                append(wait)
                lastClick = nil
            }
            lastTime = event.time
            if case .scroll = event.kind {} else { lastScroll = nil }
            switch event.kind {
            case .drag(let from, let start, let to, let end, let modifiers):
                flushText()
                // 9.6.2: the press itself, wherever it is by now. After a slow
                // drag it was the pause that went, and the click stayed.
                for step in made where pressSteps.contains(step.id) { counted.count(step.actionType, by: -1) }
                made.removeAll { pressSteps.contains($0.id) }
                (pressSteps, lastClick) = ([], nil)
                for step in MacroRecording.dragSteps(from: from, start: start, to: to, end: end, modifiers: modifiers) { append(step) }
            case .scroll(let dx, let dy, let point, let target):
                flushText()
                lastClick = nil
                // One turn of the wheel, or one swipe, is one step.
                if let last = lastScroll, event.time - last.end <= MacroRecording.scrollPause, let step = made.last, step.actionType == .scrollCustom,
                   MacroRecording.goTogether((last.dx, last.dy), (dx, dy)) {
                    let all = (start: last.start, end: event.time, dx: last.dx + dx, dy: last.dy + dy)
                    lastScroll = all
                    made[made.count - 1] = MacroRecording.scrollAction(dx: all.dx, dy: all.dy, seconds: all.end - all.start)
                } else {
                    let goesOn = lastScroll.map { event.time - $0.end <= MacroRecording.scrollPause } ?? false
                    if !goesOn { append(moveAction(point, target: target)) }
                    lastScroll = (event.time, event.time, dx, dy)
                    append(MacroRecording.scrollAction(dx: dx, dy: dy, seconds: 0))
                }
            case .activate(let path, let name):
                flushText()
                var action = TriggerAction(actionType: .activateApplication)
                action.parameters.applicationPath = path
                action.parameters.applicationName = name
                append(action)
                lastClick = nil
            case .key(let code, let characters, let modifiers, let korean):
                let flags = NSEvent.ModifierFlags(rawValue: modifiers)
                lastClick = nil
                // ⌘Tab / ⌘⇧Tab / ⌘`: the app switch is recorded as its own
                // Activate step; the keys too would switch twice on replay.
                if flags.contains(.command), code == 48 || code == 50 { return }
                let isCommand = !flags.isDisjoint(with: [.command, .control]) || commandKeyCodes.contains(code)
                    || characters.isEmpty || characters.unicodeScalars.contains { $0.properties.generalCategory == .control }
                if isCommand {
                    flushText()
                    var action = TriggerAction(actionType: .sendKeyStroke)
                    action.parameters.shortcutKeyCode = code
                    action.parameters.shortcutModifiers = flags.intersection([.command, .option, .shift, .control, .function]).rawValue
                    append(action)
                } else {
                    // The IME composes these keys into Hangul in the app;
                    // the recording types the composed text.
                    if korean != pendingKorean { flushText() }
                    pendingKorean = korean
                    pendingText += characters
                }
            case .click(let button, let count, let point, let modifiers, let target):
                flushText()
                let before = made.count
                defer {
                    lastClick = (event.time, point, button, modifiers)
                    pressSteps = Set(made.dropFirst(before).map(\.id))
                }
                // The second press of a double click arrives as its own
                // event (click count 2): fold it into the click before it.
                if count >= 2, let previous = lastClick, previous.button == button, previous.modifiers == modifiers,
                   event.time - previous.time <= doubleClickWindow,
                   abs(previous.point.x - point.x) < 0.01, abs(previous.point.y - point.y) < 0.01,
                   let index = made.lastIndex(where: { $0.actionType.isRecordedClick || $0.actionType == .pressAccessibilityElement }) {
                    if made[index].actionType == .pressAccessibilityElement {
                        made.replaceSubrange(index...index, with: [moveAction(point, target: target),
                                                                  clickAction(button: button, count: count, modifiers: modifiers)])
                    } else {
                        made[index] = clickAction(button: button, count: count, modifiers: modifiers)
                    }
                    return
                }
                // A plain click on a named control: press it by name, which
                // survives windows moving and other displays.
                if button == 0, count == 1, NSEvent.ModifierFlags(rawValue: modifiers).isDisjoint(with: [.command, .option, .shift, .control]),
                   let element = target.element {
                    var press = TriggerAction(actionType: .pressAccessibilityElement)
                    press.parameters.uiElementTitle = element.title.isEmpty ? nil : element.title
                    press.parameters.uiElementIdentifier = element.identifier.isEmpty ? nil : element.identifier
                    press.parameters.uiElementRole = element.role.isEmpty ? nil : element.role
                    press.parameters.targetApplicationBundleID = element.bundleID
                    append(press)
                } else {
                    append(moveAction(point, target: target))
                    append(clickAction(button: button, count: count, modifiers: modifiers))
                }
            }
        }
    }

    /// 9.5: scrolls this close are one.
    static let scrollPause: TimeInterval = 0.5

    static func isSideways(_ dx: Double, _ dy: Double) -> Bool { abs(dx) > abs(dy) }

    /// Whether the second goes on in the direction of the first.
    static func goTogether(_ a: (dx: Double, dy: Double), _ b: (dx: Double, dy: Double)) -> Bool {
        let sideways = isSideways(a.dx, a.dy)
        // A finger that strays a little to the side hasn't turned.
        guard sideways == isSideways(b.dx, b.dy) || max(abs(b.dx), abs(b.dy)) < 6 else { return false }
        return sideways ? a.dx * b.dx >= 0 : a.dy * b.dy >= 0
    }

    static func scrollAction(dx: Double, dy: Double, seconds: TimeInterval) -> TriggerAction {
        var action = TriggerAction(actionType: .scrollCustom)
        let sideways = isSideways(dx, dy), amount = sideways ? dx : dy
        action.parameters.scrollDirection = sideways ? (amount > 0 ? "left" : "right") : (amount > 0 ? "up" : "down")
        action.parameters.scrollAmount = max(1, Int(min(100_000, abs(amount)).rounded()))
        action.parameters.scrollUnit = "pixels"
        action.parameters.scrollDurationMs = Int((min(1, max(0, seconds)) * 1_000).rounded())
        return action
    }

    /// Apps take a drag for one only when the button is down for a moment and
    /// the pointer comes by on its way.
    static func dragSteps(from: CGPoint, start: ClickTarget, to: CGPoint, end: ClickTarget, modifiers: UInt) -> [TriggerAction] {
        func wait(_ milliseconds: Int) -> TriggerAction {
            var step = TriggerAction(actionType: .wait)
            step.parameters.waitMs = milliseconds
            return step
        }
        func key(_ type: ActionType, _ name: String) -> TriggerAction {
            var step = TriggerAction(actionType: type)
            step.parameters.modifierKey = name
            return step
        }
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        let held = [("command", NSEvent.ModifierFlags.command), ("option", .option), ("control", .control), ("shift", .shift)].filter { flags.contains($0.1) }.map(\.0)
        var half = end
        let middle: CGPoint
        if let a = start.windowPoint, let b = end.windowPoint {
            half.windowPoint = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            middle = to
        } else {
            middle = start.display == end.display ? CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2) : to
        }
        return [moveAction(from, target: start)] + held.map { key(.modifierKeyDown, $0) }
            + [TriggerAction(actionType: .startDrag), wait(150), moveAction(middle, target: half), wait(50), moveAction(to, target: end), wait(150),
               TriggerAction(actionType: .stopDrag)]
            + held.reversed().map { key(.modifierKeyUp, $0) }
    }

    /// Window-relative when the click hit a window, else display-relative
    /// with the display named.
    static func moveAction(_ point: CGPoint, target: ClickTarget) -> TriggerAction {
        var move = TriggerAction(actionType: .moveMouseToPosition)
        if let inWindow = target.windowPoint {
            move.parameters.mouseX = min(1, max(0, inWindow.x))
            move.parameters.mouseY = min(1, max(0, inWindow.y))
            move.parameters.mouseRelativeToWindow = true
        } else {
            move.parameters.mouseX = min(1, max(0, point.x))
            move.parameters.mouseY = min(1, max(0, point.y))
            move.parameters.mouseDisplayID = target.display
        }
        return move
    }

    static func clickAction(button: Int, count: Int, modifiers: UInt) -> TriggerAction {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers).intersection([.command, .option, .shift, .control])
        let type: ActionType? = switch (button, min(count, 3), flags) {
        case (0, 1, []): .leftClick
        case (0, 2, []): .doubleLeftClick
        case (1, 1, []): .rightClick
        case (2, 1, []): .middleClick
        case (0, 1, [.command]): .commandLeftClick
        default: nil
        }
        if let type { return TriggerAction(actionType: type) }
        var custom = TriggerAction(actionType: .customClick)
        custom.parameters.clickButton = button
        custom.parameters.clickCount = max(1, min(count, 3))
        custom.parameters.clickModifiers = flags.rawValue
        return custom
    }

    /// How much has been captured.
    struct Tally: Equatable {
        var clicks = 0, keys = 0, texts = 0, drags = 0, scrolls = 0

        mutating func count(_ type: ActionType, by one: Int = 1) {
            if type.isRecordedClick || type == .pressAccessibilityElement { clicks += one }
            if type == .sendKeyStroke { keys += one }
            if type == .typeText { texts += one }
            if type == .stopDrag { drags += one }
            if type == .scrollCustom { scrolls += one }
        }

        /// One line for the recording HUD.
        var line: String {
            var parts: [String] = []
            if clicks > 0 { parts.append(clicks == 1 ? "1 click" : "\(clicks) clicks") }
            if drags > 0 { parts.append(drags == 1 ? "1 drag" : "\(drags) drags") }
            if scrolls > 0 { parts.append(scrolls == 1 ? "1 scroll" : "\(scrolls) scrolls") }
            if keys > 0 { parts.append(keys == 1 ? "1 key" : "\(keys) keys") }
            if texts > 0 { parts.append(texts == 1 ? "1 text" : "\(texts) texts") }
            return parts.isEmpty ? "Nothing yet" : parts.joined(separator: " · ")
        }
    }

    static func summary(_ steps: [TriggerAction]) -> String {
        var tally = Tally()
        for step in steps { tally.count(step.actionType) }
        return tally.line
    }
}

extension ActionType {
    var isRecordedClick: Bool {
        [.leftClick, .doubleLeftClick, .rightClick, .middleClick, .commandLeftClick, .customClick].contains(self)
    }
}

/// The live recorder. One recording at a time.
@MainActor
final class MacroRecorder: ObservableObject {
    static let shared = MacroRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var tally = MacroRecording.Tally()
    private var recording = MacroRecording.Builder()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var activationObserver: NSObjectProtocol?
    private var finish: (([TriggerAction]) -> Void)?
    private var pausedAutomations = false
    /// 9.5: where the left button went down, and when it scrolled last.
    private var press: (point: CGPoint, normalized: CGPoint)?
    private var scrolledAt: TimeInterval = 0
    private var stopping = false
    private var limitTimer: Timer?
    /// A recording left running stops by itself after this long.
    static let maxDuration: TimeInterval = 15 * 60
    /// Serial: Accessibility lookups for clicks, off the main thread, in order.
    nonisolated static let recordQueue = DispatchQueue(label: "com.kyw.allofmacos.macro-recorder", qos: .userInitiated)
    private var panel: NSPanel?

    enum StartError: Error { case alreadyRecording, noPermission }

    /// Starts recording; `onFinish` gets the steps when Esc or Stop ends it
    /// (nothing when cancelled).
    func start(onFinish: @escaping ([TriggerAction]) -> Void) throws {
        guard !isRecording else { throw StartError.alreadyRecording }
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseUp.rawValue) | (1 << CGEventType.scrollWheel.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async { MainActor.assumeIsolated { MacroRecorder.shared.reenableTap() } }
                return Unmanaged.passUnretained(event)
            }
            // The tap's run-loop source is on the main run loop: read what
            // must be read on main (characters, the input source) now and
            // return; the slow part (Accessibility) runs on `recordQueue`.
            if let copy = event.copy() { MainActor.assumeIsolated { MacroRecorder.shared.handle(copy, type: type) } }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: nil) else {
            throw StartError.noPermission
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { MacroRecorder.shared.activated(app) }
        }
        recording = .init()
        tally = .init()
        finish = onFinish
        isRecording = true
        pausedAutomations = !TriggerSuppression.shared.pause.isGloballyPaused
        if pausedAutomations { TriggerSuppression.shared.pauseUntilResumed() }
        let limit = Timer(timeInterval: Self.maxDuration, repeats: false) { _ in MainActor.assumeIsolated { MacroRecorder.shared.stop() } }
        RunLoop.main.add(limit, forMode: .common)
        limitTimer = limit
        showPanel()
    }

    /// Ends the recording and hands over the steps, once the clicks still
    /// being looked up on `recordQueue` have landed.
    func stop() { finish(keep: true) }
    func cancel() { finish(keep: false) }

    private func finish(keep: Bool) {
        guard isRecording, !stopping else { return }
        stopping = true
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        Self.recordQueue.async {
            DispatchQueue.main.async { MainActor.assumeIsolated { MacroRecorder.shared.end(keep: keep) } }
        }
    }

    private func end(keep: Bool) {
        guard isRecording else { return }
        stopping = false
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        // Undo only the pause this recording set; apps paused by hand stay.
        if pausedAutomations { TriggerSuppression.shared.endIndefinitePause() }
        pausedAutomations = false
        limitTimer?.invalidate(); limitTimer = nil
        isRecording = false
        // 9.3.1: the bar's views go with it; they are made for each recording.
        if let panel { AOMHUDWindow.dismiss(panel) { [weak panel] in panel?.contentView = nil } }
        let steps = recording.steps
        // 7.27: what was typed goes now, not at the next recording.
        recording = .init()
        let done = finish
        finish = nil
        // The editor knows whether the original automation still exists and
        // whether its action tree accepted these steps. It reports the outcome.
        if keep { done?(steps) }
    }

    private func reenableTap() { if let tap, isRecording { CGEvent.tapEnable(tap: tap, enable: true) } }

    private func activated(_ app: NSRunningApplication?) {
        guard isRecording, let app, app.bundleIdentifier != Bundle.main.bundleIdentifier,
              let url = app.bundleURL else { return }
        let event = MacroRecordedEvent(time: ProcessInfo.processInfo.systemUptime,
                                       kind: .activate(path: url.path, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent))
        // 7.27: through the same queue as clicks and keys, so an activation
        // a click caused is not recorded before that click.
        Self.recordQueue.async { Self.deliver(event) }
    }

    private func handle(_ event: CGEvent, type: CGEventType) {
        guard isRecording, !stopping else { return }
        // 7.27: nothing is recorded while secure keyboard entry is on (a
        // password field has focus), so a password never lands in a macro.
        guard !IsSecureEventInputEnabled() else { return }
        // AOM's own synthetic events (a step it is running) are not the user's.
        guard event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }
        let ownApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        let time = ProcessInfo.processInfo.systemUptime
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue)).intersection(.deviceIndependentFlagsMask)
        switch type {
        case .keyDown:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if code == 53, flags.isDisjoint(with: [.command, .control, .option, .shift]) { stop(); return }
            guard !ownApp, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return }
            let characters = NSEvent(cgEvent: event)?.characters ?? ""
            let recorded = MacroRecordedEvent(time: time, kind: .key(code: code, characters: characters, modifiers: flags.rawValue,
                                                                     korean: Self.typingKorean()))
            // Through the queue too, so it stays in order after a click being looked up.
            Self.recordQueue.async { Self.deliver(recorded) }
            return
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let point = event.location
            // Clicks on the recording HUD itself (Stop) are not steps.
            if let panel, panel.isVisible, panel.frame.contains(Self.cocoaPoint(point)) { return }
            guard !ownApp else { return }
            let visible = PointerGeometry.visibleFrame(at: point, screens: WindowManager.shared.screens())
            guard visible.width > 0, visible.height > 0 else { return }
            let normalized = CGPoint(x: (point.x - visible.minX) / visible.width, y: (point.y - visible.minY) / visible.height)
            if type == .leftMouseDown { press = (point, normalized) }
            let button = type == .leftMouseDown ? 0 : (type == .rightMouseDown ? 1 : Int(event.getIntegerValueField(.mouseEventButtonNumber)))
            let count = Int(event.getIntegerValueField(.mouseEventClickState))
            let modifiers = flags.rawValue
            Self.recordQueue.async {
                let target = MacroGeometry.target(at: point)
                Self.deliver(MacroRecordedEvent(time: time, kind: .click(button: button, count: max(1, count), normalized: normalized,
                                                                         modifiers: modifiers, target: target)))
            }
            return
        case .leftMouseUp:
            guard let press else { return }
            self.press = nil
            let point = event.location
            guard !ownApp, hypot(point.x - press.point.x, point.y - press.point.y) > 6, let normalized = Self.normalized(point) else { return }
            let modifiers = flags.rawValue
            Self.recordQueue.async {
                let ends = MacroGeometry.drag(from: press.point, to: point)
                Self.deliver(MacroRecordedEvent(time: time, kind: .drag(from: press.normalized, start: ends.start, to: normalized, end: ends.end, modifiers: modifiers)))
            }
        case .scrollWheel:
            let dx = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)), dy = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
            guard dx != 0 || dy != 0, !ownApp, let normalized = Self.normalized(event.location) else { return }
            // Who is under it is asked once for each time it scrolls.
            let isNew = time - scrolledAt > MacroRecording.scrollPause, point = event.location
            scrolledAt = time
            Self.recordQueue.async {
                Self.deliver(MacroRecordedEvent(time: time, kind: .scroll(dx: dx, dy: dy, normalized: normalized,
                                                                          target: isNew ? MacroGeometry.target(at: point) : ClickTarget())))
            }
        default: break
        }
    }

    private static func normalized(_ point: CGPoint) -> CGPoint? {
        let visible = PointerGeometry.visibleFrame(at: point, screens: WindowManager.shared.screens())
        guard visible.width > 0, visible.height > 0 else { return nil }
        return CGPoint(x: (point.x - visible.minX) / visible.width, y: (point.y - visible.minY) / visible.height)
    }

    nonisolated static func deliver(_ event: MacroRecordedEvent) {
        AOMMain.async {
            let recorder = MacroRecorder.shared
            guard recorder.isRecording else { return }
            recorder.recording.add(event)
            // The bar shows only this: a word typed on is no news.
            if recorder.recording.tally != recorder.tally { recorder.tally = recorder.recording.tally }
        }
    }

    /// The 2-set Korean input method is on (read on the main queue: TIS
    /// asserts elsewhere on macOS 27).
    static func typingKorean() -> Bool {
        InputSources.currentID()?.contains("Korean.2Set") == true
    }

    /// CG (top-left origin) → Cocoa screen coordinates.
    static func cocoaPoint(_ point: CGPoint) -> NSPoint {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return NSPoint(x: point.x, y: height - point.y)
    }

    // MARK: Recording HUD

    private func showPanel() {
        let panel = self.panel ?? {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            AOMHUDWindow.configure(panel)
            panel.level = .statusBar
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            return panel
        }()
        self.panel = panel
        let host = NSHostingView(rootView: MacroRecordingBar(recorder: self))
        panel.contentView = host
        let size = host.fittingSize
        panel.setContentSize(size)
        let screen = NSScreen.underPointer
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 8))
        }
        AOMHUDWindow.present(panel)
    }

}

/// Geometry shared by recording and replay. CG global coordinates.
enum MacroGeometry {
    /// The display under a point, its window and the control there.
    static func target(at point: CGPoint) -> ClickTarget {
        var target = ClickTarget()
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 { target.display = display }
        guard AXIsProcessTrusted(), let owner = windowOwner(at: point) else { return target }
        // The timeout goes on the app's element: on the system-wide element
        // it would change every Accessibility call in AOM (AXUIElement.h,
        // see AXDeadline).
        let app = AOMAX.app(owner)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, let hit else { return target }
        if let window = AOMAX.element(hit, kAXWindowAttribute), let frame = AOMAX.frame(of: window), frame.width > 0, frame.height > 0,
           frame.contains(point) {
            target.windowPoint = CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
        }
        let role = string(hit, kAXRoleAttribute)
        let title = string(hit, kAXTitleAttribute), identifier = string(hit, kAXIdentifierAttribute)
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        // Only controls that press by name, and only when they have one.
        if ["AXButton", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXMenuBarItem", "AXPopUpButton"].contains(role),
           !identifier.isEmpty || !title.isEmpty,
           let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier {
            target.element = ClickTarget.Element(title: title, identifier: identifier, role: role, bundleID: bundleID)
        }
        return target
    }

    /// Both ends of a drag: in the window, when they are in one that stayed
    /// where it was; a window that was moved ends on the display.
    static func drag(from: CGPoint, to: CGPoint) -> (start: ClickTarget, end: ClickTarget) {
        var start = ClickTarget(), end = ClickTarget()
        start.display = display(at: from)
        end.display = display(at: to)
        guard let frame = frontWindowFrame(), frame.width > 0, frame.height > 0, frame.contains(from), frame.contains(to) else { return (start, end) }
        func inside(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height) }
        start.windowPoint = inside(from)
        end.windowPoint = inside(to)
        return (start, end)
    }

    static func display(at point: CGPoint) -> UInt32? {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        return CGGetDisplaysWithPoint(point, 1, &display, &count) == .success && count > 0 ? display : nil
    }

    /// The process owning the topmost ordinary window at a point (window
    /// bounds and owner need no screen-recording permission).
    static func windowOwner(at point: CGPoint) -> pid_t? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo), bounds.contains(point),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != getpid() else { continue }
            return pid
        }
        return nil
    }

    /// The front app's focused window, for window-relative replays.
    static func frontWindowFrame() -> CGRect? {
        guard AXIsProcessTrusted(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AOMAX.app(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        return AOMAX.element(app, kAXFocusedWindowAttribute).flatMap(AOMAX.frame(of:))
    }

    /// A display's visible frame, from the screens AOM already tracks.
    static func visibleFrame(display: UInt32) -> CGRect? {
        let bounds = CGDisplayBounds(display)
        guard !bounds.isEmpty else { return nil }
        return WindowManager.shared.screens().first { $0.frame == bounds }?.visible
    }

    private static func string(_ element: AXUIElement, _ key: String) -> String { AOMAX.string(element, key) ?? "" }
}
