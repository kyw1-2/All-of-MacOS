import AOMCore
import AppKit
import ApplicationServices

// 7.36 (review P2-02): split out of TitleBarWindowSnap.swift (one feature per
// file) — pinches, taps and tap-and-hold, chaining, "twice" gestures, the
// keyboard hotkeys, drag to unsnap and resizing neighbours, and re-snapping
// after display changes. The service, its settings and stored state stay there.

extension TitleBarWindowSnap {
    // MARK: Pinches, taps and tap-and-hold (3.3.2)

    /// A pinch was recognised, or let go: its window is captured the way a
    /// swipe's is, and the HUD names what lifting will do.
    @MainActor
    func pinchChanged(_ kind: SwishSnap.Pinch?) {
        guard Self.pinchesOn() else { return }
        if committing {
            // Multi-motion (3.3.3): a pinch after a swipe whose commit is
            // still landing; it applies to that window once it lands.
            guard allowedNow, !keyboardCommit else { return }
            if let last = chain.queue.last, !last.lifted, last.isPinch {
                chain.pinchUpdated(kind)
            } else if kind != nil {
                chain.beganPinch(kind)
            }
            return
        }
        if target == nil {
            guard kind != nil, allowedNow, !touchSpent, let capture = gestureCapture(), adopt(capture, fromPinch: true) else { return }
            pinching = true
        }
        guard pinching else { return }
        scheduleTimeout()
        applyPinch(kind)
    }

    /// What lifting on the pinch on show will do: its plan, and the HUD.
    @MainActor
    func applyPinch(_ kind: SwishSnap.Pinch?) {
        guard let kind else {
            // Back to where the fingers landed: lifting now does nothing.
            plan = nil
            present(nil)
            return
        }
        // F02: a pinch in over a tab closes the tab, never the window.
        if kind == .in, targetTab != nil, let target {
            let bundleID = NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier
            switch SwishTabs.gesture(pinch: kind, family: SwishTabs.family(bundleID: bundleID)) {
            case .close?:
                let next = Plan(place: nil, rect: .null, action: .closeTab)
                if plan != nil, next != plan, hapticsOn { _ = GestureHaptics.shared.feedback(enabled: true) }
                plan = next
                present(next)
                return
            case .unsupported?:
                plan = nil
                present(nil)
                if Self.flag(Self.previewKey, default: true) { GestureHUD.shared.show(title: "Tab Gestures Aren't Available Here", detail: "They work in Finder, Preview and other native tabs, Safari, Chrome, Brave, Vivaldi, Arc, Dia, Orion, Xcode, VS Code and UPDF.") }
                return
            case .detach?, nil:
                break
            }
        }
        let options = Self.gestureOptions()
        let second = (kind == .in && repeating == .close) || (kind == .out && repeating == .toggleFullscreen)
        // 3.4.12: two quick pinches in are the user's explicit force quit. It
        // only ever names a window the hit-test confirmed — a window found by
        // its frame alone could be the wrong one, and there is no taking a
        // force quit back — and never AOM, a system process or a paused app;
        // those take the polite quit on the same double pinch.
        var mayForceQuit = false
        if second, kind == .in, captureVerified, let target { mayForceQuit = Self.mayForceQuit(target) }
        let decision = SwishSnap.pinchAction(kind, second: second, held: recognizer.isHeld && options.holdGestures,
                                             modifiers: options.modifierGestures ? modifiers : [],
                                             displays: WindowManager.shared.screens().count,
                                             mayForceQuit: mayForceQuit)
        // The second pinch completes the first: its action no longer waits.
        if second { cancelPending() }
        let next = Plan(place: nil, rect: .null, action: decision.action, waits: decision.waits)
        if plan != nil, next != plan, hapticsOn { _ = GestureHaptics.shared.feedback(enabled: true) }
        plan = next
        present(next)
    }

    @MainActor
    func pinched(_ kind: SwishSnap.Pinch) {
        timeout?.cancel(); timeout = nil
        if committing {
            // Multi-motion: the waiting pinch is done; it runs once the commit lands.
            if let last = chain.queue.last, !last.lifted, last.isPinch {
                chain.pinchUpdated(kind)
                chain.liftedFingers()
            }
            return
        }
        guard pinching, allowedNow, let target, let plan, let action = plan.action,
              let start = startFrame else { cancel(); return }
        chainTouch(to: target)
        run(action, plan: plan, target: target, start: start)
    }

    /// A two-finger tap on a title bar. The second one within `repeatWindow`,
    /// on the same window with the pointer where it was, is a double tap.
    @MainActor
    func tapped(at timestamp: Double) {
        let option = Self.doubleTapOption()
        guard active, !committing, allowedNow, option != .off, let capture = gestureCapture() else { lastTap = nil; return }
        if let last = lastTap, timestamp >= last.at, timestamp - last.at <= Self.repeatWindow,
           hypot(capture.mouse.x - last.mouse.x, capture.mouse.y - last.mouse.y) <= Self.doubleTapDistance,
           last.target.pid == capture.window.pid, CFEqual(last.target.window, capture.window.window) {
            lastTap = nil
            doubleTapped(capture, option: option)
        } else {
            lastTap = (timestamp, capture.mouse, capture.window)
        }
    }

    /// Swish's double tap: unsnap (restore the pre-snap frame while the
    /// window still sits where AOM put it) or centre; ⌥ hides the app and ⇧
    /// the other apps.
    @MainActor
    private func doubleTapped(_ capture: Capture, option: SwishSnap.DoubleTap) {
        let options = Self.gestureOptions()
        let held = options.modifierGestures ? SwishSnap.Modifiers(held: SwishSnap.heldRoles()) : []
        guard let move = SwishSnap.doubleTapMove(option, modifiers: held) else { return }
        switch move {
        case .action(let action):
            if hapticsOn { _ = GestureHaptics.shared.feedback(enabled: true) }
            if Self.flag(Self.previewKey, default: true) {
                let name = NSRunningApplication(processIdentifier: capture.window.pid)?.localizedName
                GestureHUD.shared.show(title: SwishSnap.title(for: action, appName: name), kind: .gesture, about: .snap)
            }
            perform(action, target: capture.window, start: capture.frame)
        case .restore, .cell, .place:
            guard adopt(capture), let visible = targetVisible else { reset(); return }
            let plan = move == .restore ? restorePlan(target: capture.window, visible: visible, start: capture.frame)
                : Plan(place: .center, rect: SwishSnap.targetFrame(place: .center, visible: visible, margin: margin))
            if Self.flag(Self.previewKey, default: true) {
                let frame = SwishSnap.appKitRect(plan.rect, primaryTop: primaryTop)
                let label = SnapPreviewOverlay.destinationLabel(place: plan.place, frame: frame,
                                                                tooltipAt: nil, enabled: Self.tooltipOn())
                overlay.show(frame: frame, restoring: plan.place == nil, destinationLabel: label)
            }
            commitFrame(plan.rect, target: capture.window, anchorVisible: visible, start: capture.frame,
                        restoring: plan.place == nil, place: plan.place)
        }
    }

    /// The fingers rested long enough for tap-and-hold: Swish answers with a
    /// haptic. Only over a title bar; resting fingers elsewhere are no gesture.
    @MainActor
    func holdBegan() {
        guard active, !committing, allowedNow, prefetched != nil || chainTarget != nil else { return }
        if hapticsOn { _ = GestureHaptics.shared.feedback(enabled: true) }
        // F02: resting on a tab that can be detached; lifting now detaches it.
        heldTab = nil
        guard let capture = prefetched, let tab = capture.tab, !Self.appPaused(capture.window.pid) else { return }
        let family = SwishTabs.family(bundleID: NSRunningApplication(processIdentifier: capture.window.pid)?.bundleIdentifier)
        guard SwishTabs.support(family).detach, SwishTabs.canDetach(family: family, tabCount: SwishTabs.tabCount(of: tab)) else { return }
        heldTab = (tab, capture.window)
        if Self.flag(Self.previewKey, default: true) { GestureHUD.shared.show(title: "Detach Tab", kind: .gesture, about: .snap) }
    }


    /// The fingers lifted after a tap and hold that never swiped or pinched
    /// (F02, Swish: "Tap and hold to detach a native tab into a new window.
    /// Follow up with any other gesture."): the held tab goes to a new window
    /// through the app's own Move Tab to New Window, and that window is
    /// chained, so the next gesture within `SwishWindowChain.grace` applies to it.
    @MainActor
    func holdLifted() {
        guard let held = heldTab else { return }
        heldTab = nil
        GestureHUD.shared.dismiss()
        let pid = held.target.pid
        guard active, allowedNow, !Self.appPaused(pid) else { return }
        // N333-05: each detach is a request of its own, asked about at every step.
        detachRequest &+= 1
        let request = detachRequest
        SwishTabs.detach(tab: held.tab, window: held.target.window, pid: pid,
                         mayContinue: { TitleBarWindowSnap.shared.detachMayContinue(request, target: held.target) }) { detached in
            guard let detached else { return }
            _ = TitleBarWindowSnap.shared.beginChain(window: detached.window, pid: detached.pid, reason: "detached tab")
        }
    }

    /// Whether the tab detach `request` may go on (N333-05): it is still the
    /// latest, and the rules of a delayed window step allow it (the snap on
    /// and not paused, the window's app not paused, the screen not locked,
    /// the app still running).
    @MainActor
    private func detachMayContinue(_ request: Int, target: WindowManager.Target) -> Bool {
        request == detachRequest && delayedStepAllowed(target)
    }

    // MARK: Chaining a window (3.3.3)

    /// Chains `window` of `pid` for title-bar gestures (the Dock stream's
    /// hand-over, a detached tab). Until the fingers now on the pad lift, and
    /// for `SwishWindowChain.grace` (3 s) after, title-bar gestures apply to
    /// it wherever the pointer is; a touch landing on another window's title
    /// bar captures that window instead and ends the chain, as does the
    /// timeout, pausing AOM or the window's app, the window going away, and
    /// a newer chain. Called mid-touch, the rest of the touch starts afresh
    /// from where the fingers are (no tap, not held), so the caller must stop
    /// acting on that touch itself. False, and nothing chained, when the snap
    /// is off or paused, `pid` is AOM's own or a paused app, or the window has
    /// no readable frame (bounded to 0.25 s).
    @MainActor
    @discardableResult
    func beginChain(window: AXUIElement, pid: pid_t, reason: String) -> Bool {
        guard active, allowedNow, pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
              !Self.appPaused(pid) else { return false }
        let chained = WindowManager.Target(window: window, pid: pid)
        guard Self.boundedFrame(of: chained) != nil else { return false }
        // Whatever this touch showed on another window is dropped.
        if target != nil, !committing { cancel() }
        // N333-06: a commit landing on another window does not take the user
        // back to it (no activation, pointer move or queued motion).
        if committing, target.map({ Self.key($0) }) != Self.key(chained) { landingGeneration &+= 1 }
        windowChain.begin(key: Self.key(chained), pid: pid, reason: reason, outlivesTouch: true,
                          touchLive: touchLive, now: ProcessInfo.processInfo.systemUptime)
        chainTarget = chained
        touchSpent = false
        if touchLive {
            rearmRequestCount.withValue { $0 &+= 1 }
            Self.ownsTouch = true
        }
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
        GestureLog.shared.logFromAnyThread("Title-bar gestures chained to a window of \(name) (\(reason))", level: .detect)
        return true
    }

    /// Multi-motion: the touch on the pad goes on acting on `target`.
    @MainActor
    func chainTouch(to target: WindowManager.Target) {
        guard touchLive else { return }
        windowChain.begin(key: Self.key(target), pid: target.pid, reason: "multi-motion", outlivesTouch: false,
                          touchLive: true, now: ProcessInfo.processInfo.systemUptime)
        chainTarget = target
    }

    @MainActor
    func endChain(_ why: String) {
        if let link = windowChain.link, link.outlivesTouch {
            GestureLog.shared.logFromAnyThread("Title-bar chain ended: \(why)", level: .detect)
        }
        windowChain.end()
        chainTarget = nil
    }

    /// The two-finger touch lifted (`onTouchEnd`).
    @MainActor
    func touchEnded() {
        touchLive = false
        touchSpent = false
        heldTab = nil
        windowChain.touchEnded(now: ProcessInfo.processInfo.systemUptime)
        if windowChain.link == nil { chainTarget = nil }
    }

    /// The swipe or pinch on show rested (`onMotionReady`): Swish's haptic
    /// says the next movement starts another gesture.
    @MainActor
    func motionReady() {
        // N335: only while the rest would commit something.
        guard active, target != nil || committing, hapticsOn,
              SwishSnap.motionReadyHaptic(planOnShow: target != nil && plan != nil,
                                          motionQueued: committing && chain.queue.last?.withdrawn == false) else { return }
        _ = GestureHaptics.shared.feedback(enabled: true)
    }

    // MARK: "Twice" gestures

    @MainActor
    func schedulePending(_ waiting: Pending) {
        // An earlier action still waiting (on another app: on the same app
        // this gesture would have completed it) runs now instead of being lost.
        if pending != nil {
            pendingWork?.cancel()
            firePending()
        }
        pending = waiting
        armPending(after: Self.twiceWindow)
    }

    @MainActor
    func armPending(after delay: Double) {
        pendingWork?.cancel()
        let item = DispatchWorkItem { MainActor.assumeIsolated { TitleBarWindowSnap.shared.firePending() } }
        pendingWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// No second half came: the first half runs (it checks the pause again).
    @MainActor
    private func firePending() {
        pendingWork = nil
        guard let waiting = pending else { return }
        pending = nil
        if repeating == waiting.action { repeating = nil }
        perform(waiting.action, target: waiting.target, start: waiting.start)
    }

    @MainActor
    func cancelPending() {
        pendingWork?.cancel(); pendingWork = nil
        pending = nil
    }

    // MARK: Keyboard hotkeys (3.3.2, Swish's Advanced tab)

    /// From `KeyboardMonitor`'s event tap, AOM's global shortcut path (after
    /// explicit bindings and the clipboard and capture shortcuts): ⌃⌥ and one
    /// of the chosen keys swipes the front window that way. True consumes the
    /// key. Off, paused, AOM in front, or any other key: it goes on to the app.
    @MainActor
    func handleHotKey(keyCode: UInt16, modifiers flags: NSEvent.ModifierFlags, secureInput: Bool = false) -> Bool {
        // Secure input (a password field) or a paused keyboard: the key goes on.
        guard hotkeys != .off, !secureInput, hotkeyAllowedNow,
              let command = SwishSnap.hotkeyCommand(keyCode: keyCode, modifiers: flags, scheme: hotkeys,
                                                    center: Self.hotkeyCenter(), roles: .load(.standard)),
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !Self.appPaused(front.processIdentifier) else { return false }
        let pid = front.processIdentifier
        // The Accessibility work runs once the tap callback has returned.
        DispatchQueue.main.async {
            MainActor.assumeIsolated { TitleBarWindowSnap.shared.hotkey(command, pid: pid) }
        }
        return true
    }

    /// The center key of the ⌃⌥ hotkeys (Swish's "Center: Esc | ⌫ | ↩"), a
    /// `SwishSnap.HotkeyCenterKey` raw value: "escape" (default),
    /// "backspace", "return" or "off". Only while the hotkeys are on.
    static let hotkeyCenterKey = "AOMTitleBarSnapHotkeyCenter"

    static func hotkeyCenter(_ defaults: UserDefaults = .standard) -> SwishSnap.HotkeyCenterKey {
        defaults.string(forKey: hotkeyCenterKey).flatMap(SwishSnap.HotkeyCenterKey.init(rawValue:)) ?? .escape
    }


    /// A hotkey press is a gesture on the front window: the same chaining
    /// from its place, the same commit (`WindowManager.applySnap`) and the
    /// same history as a title-bar swipe. ⌃⌥ belong to the chord, so the
    /// gesture's roles are the ones the command names: none for a plain
    /// swipe, Screen (move to the display that way), Secondary (3 × 2 grid,
    /// up almost-maximizes); the center key restores or centres.
    @MainActor
    func hotkey(_ command: SwishSnap.HotkeyCommand, pid: pid_t) {
        guard hotkeyAllowedNow, !committing, target == nil, pid != ProcessInfo.processInfo.processIdentifier,
              !Self.appPaused(pid),
              let window = Self.focusedWindow(of: pid), let frame = Self.boundedFrame(of: window) else { return }
        let roles: Set<SwishSnap.ModifierRole>
        let direction: SwishSnap.Direction?
        switch command {
        case .swipe(let way): roles = []; direction = way
        case .screen(let way): roles = [.screen]; direction = way
        case .secondary(let way): roles = [.secondary]; direction = way
        case .center: roles = []; direction = nil
        }
        let capture = Capture(mouse: NSEvent.mouseLocation, window: window, frame: frame,
                              at: ProcessInfo.processInfo.systemUptime)
        // `adopt` asks whether the window is in full screen: bounded too.
        AXUIElementSetMessagingTimeout(window.window, 0.25)
        let adopted = adopt(capture, roles: roles)
        AXUIElementSetMessagingTimeout(window.window, 0)
        guard adopted, let visible = targetVisible else { reset(); return }
        // A key never completes a half-done "twice" gesture.
        repeating = nil
        let next: Plan?
        if let direction {
            next = plan(for: SwishSnap.Stroke(direction), target: window, visible: visible, start: frame)
            GestureLog.shared.logFromAnyThread("Snap hotkey \(SwishSnap.arrow(direction))", level: .detect)
        } else {
            // Swish: "Press the center key to center & unsnap."
            next = restorePlan(target: window, visible: visible, start: frame)
            GestureLog.shared.logFromAnyThread("Snap hotkey: center", level: .detect)
        }
        guard let next else { reset(); return }
        plan = next
        if let action = next.action {
            run(action, plan: next, target: window, start: frame)
            return
        }
        keyboardCommit = true
        commitFrame(next.rect, target: window, anchorVisible: visible, start: frame,
                    restoring: next.place == nil, place: next.place)
    }

    /// The app's focused window, asked with a bounded wait.
    private static func focusedWindow(of pid: pid_t) -> WindowManager.Target? {
        let app = AOMAX.app(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let window = AOMAX.element(app, kAXFocusedWindowAttribute) else { return nil }
        return WindowManager.Target(window: window, pid: pid)
    }

    /// A window's frame with a bounded wait (a busy app answers late or not at
    /// all); the element goes back to the default timeout for the commit's writes.
    static func boundedFrame(of target: WindowManager.Target, timeout: Float = 0.25) -> CGRect? {
        WindowManager.shared.frame(of: target, within: timeout)
    }

    /// Minimized and full-screen windows are left where macOS keeps them.
    private static func isMinimizedOrFullscreen(_ target: WindowManager.Target) -> Bool {
        AXUIElementSetMessagingTimeout(target.window, 0.25)
        defer { AXUIElementSetMessagingTimeout(target.window, 0) }
        if AOMAX.attribute(target.window, kAXMinimizedAttribute) as? Bool == true { return true }
        return isFullscreen(target)
    }

    // MARK: Drag to unsnap and resizing adjacent windows (3.3.2)

    /// A global left-button monitor (like `CustomSnapZoneMonitor`), present
    /// only while the history holds windows and one of the two options is on.
    /// Global monitors never see AOM's own windows.
    @MainActor
    func updateMouseMonitor() {
        let wanted = active && screenInUse && !PresetManager.isRunningTests && !PresetManager.isUIPreview
            && !history.entries.isEmpty && (Self.dragUnsnapOn() || Self.resizeAdjacentOn())
        if wanted, mouseMonitor == nil {
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                // Global monitors call back on the main thread.
                let type = event.type
                MainActor.assumeIsolated { TitleBarWindowSnap.shared.mouseEvent(type) }
            }
        } else if !wanted, let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
            drag = nil
            followDrag(false)
        }
    }

    /// 9.1 (survey 06-3): one snapped window used to send every drag on the
    /// Mac here for the rest of the day.
    @MainActor
    private func followDrag(_ on: Bool) {
        if on, dragMonitor == nil {
            dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { event in
                let type = event.type
                MainActor.assumeIsolated { TitleBarWindowSnap.shared.mouseEvent(type) }
            }
        } else if !on, let monitor = dragMonitor {
            NSEvent.removeMonitor(monitor)
            dragMonitor = nil
        }
    }

    /// Whether a press at `point` (top-left origin) can take a snapped window
    /// off its place: it is on the band `unsnapCandidate` accepts, and the
    /// window has a frame from before to go back to.
    nonisolated static func pressesSnappedTitleBar(_ point: CGPoint, frames: [(original: CGRect, snapped: CGRect)]) -> Bool {
        frames.contains { frame in
            !WindowGeometry.close(frame.original, frame.snapped)
                && point.x >= frame.snapped.minX && point.x <= frame.snapped.maxX
                && point.y >= frame.snapped.minY && point.y - frame.snapped.minY <= SwishSnap.toolbarBand
        }
    }

    /// 9.2 (re-review 08-15): where apps are asked about their windows during a
    /// press. The main thread waited for them, up to a quarter of a second for
    /// each, while the pointer's events queued up behind it.
    private static let askQueue = DispatchQueue(label: "aom.title-bar-snap.frames", qos: .userInteractive)

    @MainActor
    private func readFrames(of windows: [String: WindowManager.Target], then use: @escaping @MainActor ([String: CGRect]) -> Void) {
        Self.askQueue.async {
            let frames = windows.compactMapValues { Self.boundedFrame(of: $0) }
            AOMMain.async { use(frames) }
        }
    }

    @MainActor
    private var pointerNow: CGPoint {
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x, y: primaryTop - mouse.y)
    }

    /// Down: note the snapped windows sharing an edge near the pointer. First
    /// drag: the one hit-test, for a snapped window's title bar. Later drags:
    /// once that window really moves, give it its old size under the pointer.
    /// Up: let neighbours follow a resized edge.
    @MainActor
    private func mouseEvent(_ type: NSEvent.EventType) {
        guard !history.entries.isEmpty else { drag = nil; return }
        switch type {
        case .leftMouseDown:
            drag = nil
            followDrag(false)
            guard mouseAllowedNow, !committing else { return }
            let point = pointerNow
            var state = DragState(down: point)
            let beside = Self.resizeAdjacentOn() ? neighbours(near: point) : [:]
            state.canUnsnap = Self.dragUnsnapOn() && Self.pressesSnappedTitleBar(
                point, frames: history.entries.values.filter { $0.place != nil }.map { ($0.original, $0.snapped) })
            guard state.canUnsnap || beside.count >= 2 else { return }
            drag = state
            followDrag(true)
            guard beside.count >= 2 else { return }
            readFrames(of: beside.mapValues { $0.target }) { [weak self, state] frames in
                guard let self, self.drag?.id == state.id else { return }
                // At least two still where they were snapped, or none.
                let inPlace = frames.filter { key, frame in beside[key].map { WindowGeometry.close(frame, $0.frame) } ?? false }
                if inPlace.count >= 2 {
                    self.drag?.neighbours = inPlace
                } else if !state.canUnsnap {
                    self.drag = nil
                    self.followDrag(false)
                }
            }
        case .leftMouseDragged:
            guard var state = drag else { return }
            if !state.probed {
                state.probed = true
                // Swish: "Use the secondary modifier to temporarily disable Drag to Unsnap."
                state.isAsking = state.canUnsnap && mouseAllowedNow
                    && SwishSnap.dragUnsnapApplies(enabled: Self.dragUnsnapOn(), held: SwishSnap.heldRoles())
                drag = state
                if state.isAsking { findUnsnap(for: state) }
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            guard let candidate = state.unsnap, !state.isAsking, now - state.lastProbe >= 0.05 else { return }
            state.lastProbe = now
            state.isAsking = true
            drag = state
            readFrames(of: [candidate.key: candidate.target]) { [weak self, state] frames in
                self?.dragged(candidate, to: frames[candidate.key], in: state.id)
            }
        case .leftMouseUp:
            let state = drag
            drag = nil
            followDrag(false)
            guard let state, state.probed, state.neighbours.count >= 2, mouseAllowedNow, !committing else { return }
            followResize(from: state.neighbours)
        default:
            break
        }
    }

    /// Where the window under the drag has got to: once it has really moved it
    /// gets its old size back.
    @MainActor
    private func dragged(_ candidate: DragState.Unsnap, to frame: CGRect?, in id: UUID) {
        guard let state = drag, state.id == id else { return }
        drag?.isAsking = false
        if let frame, WindowGeometry.windowActuallyMoved(from: candidate.snapped, to: frame) {
            drag?.unsnap = nil
            unsnapDrag(candidate, grab: state.down, pointer: pointerNow)
        } else if frame.map({ abs($0.width - candidate.snapped.width) > 4
                                || abs($0.height - candidate.snapped.height) > 4 }) ?? true {
            // Resized (its top edge sits in the title-bar band) or gone: no unsnap.
            drag?.unsnap = nil
        }
    }

    /// Looks for the snapped window whose title bar the drag started on.
    @MainActor
    private func findUnsnap(for state: DragState) {
        let mouse = CGPoint(x: state.down.x, y: primaryTop - state.down.y)
        let own = ProcessInfo.processInfo.processIdentifier
        // The window server names the window's owner; the hit-test goes to
        // that app, bounded (3.3.2 review), as for the title-bar swipe.
        guard let under = DockLookup.windowUnder(mouse), under.layer == 0, under.pid != own else {
            drag?.isAsking = false
            return
        }
        Self.askQueue.async {
            let hit = WindowManager.shared.titleBarTarget(atMousePoint: mouse, pid: under.pid)
            let frame = hit.flatMap { Self.boundedFrame(of: $0.target) }
            AOMMain.async {
                let service = TitleBarWindowSnap.shared
                guard service.drag?.id == state.id else { return }
                service.drag?.isAsking = false
                guard let hit, let frame, hit.target.pid != own else { return }
                service.drag?.unsnap = service.unsnapCandidate(hit, frame: frame, at: state.down, pointer: service.pointerNow)
            }
        }
    }

    /// That window, while it still sits where it was snapped (it may already
    /// have followed the pointer a few points, at its snapped size) and has a
    /// frame from before to go back to.
    @MainActor
    private func unsnapCandidate(_ hit: (target: WindowManager.Target, onTitleBar: Bool), frame: CGRect,
                                 at down: CGPoint, pointer: CGPoint) -> DragState.Unsnap? {
        let key = Self.key(hit.target)
        guard mayWriteBackground(hit.target), let entry = history.entries[key], entry.place != nil,
              !WindowGeometry.close(entry.original, entry.snapped),
              abs(frame.width - entry.snapped.width) <= 3, abs(frame.height - entry.snapped.height) <= 3,
              hypot(frame.minX - entry.snapped.minX, frame.minY - entry.snapped.minY)
                <= hypot(pointer.x - down.x, pointer.y - down.y) + 4,
              hit.onTitleBar || SwishSnap.titleBarHit(pointerTopLeft: down, windowFrame: entry.snapped),
              down.y >= entry.snapped.minY, down.y - entry.snapped.minY <= SwishSnap.toolbarBand else { return nil }
        return DragState.Unsnap(target: hit.target, key: key, snapped: entry.snapped, original: entry.original)
    }

    /// Swish and Windows: the dragged window gets its pre-snap size under the
    /// pointer, which keeps its place along the title bar; the window is no
    /// longer snapped, so its history entry goes.
    @MainActor
    private func unsnapDrag(_ candidate: DragState.Unsnap, grab: CGPoint, pointer: CGPoint) {
        let frame = SwishSnap.unsnapDragFrame(snapped: candidate.snapped, original: candidate.original.size,
                                              grab: grab, pointer: pointer)
        // Asked again right before the write (S03).
        guard mouseAllowedNow, mayWriteBackground(candidate.target) else { return }
        AXUIElementSetMessagingTimeout(candidate.target.window, 0.25)
        let resized = WindowManager.shared.setFrame(frame, of: candidate.target)
        AXUIElementSetMessagingTimeout(candidate.target.window, 0)
        history.forget(key: candidate.key)
        snapTargets.removeValue(forKey: candidate.key)
        // Not from inside the monitor's own callback.
        DispatchQueue.main.async { MainActor.assumeIsolated { TitleBarWindowSnap.shared.updateMouseMonitor() } }
        GestureLog.shared.logFromAnyThread(resized ? "Drag to unsnap: the window is back to its size from before the snap"
                                                   : "Drag to unsnap: the window refused its earlier size",
                                           level: resized ? .action : .error)
    }

    /// The snapped windows sharing an edge near the button going down, with
    /// the frames they were snapped to.
    @MainActor
    private func neighbours(near point: CGPoint) -> [String: (target: WindowManager.Target, frame: CGRect)] {
        guard history.entries.count >= 2 else { return [:] }
        let snapped = history.entries.compactMapValues { $0.place != nil ? $0.snapped : nil }
        var windows: [String: (target: WindowManager.Target, frame: CGRect)] = [:]
        for key in SwishSnap.edgeCandidates(at: point, frames: snapped, tolerance: Self.adjacencyTolerance(margin: margin)) {
            guard let target = snapTargets[key], let frame = snapped[key], mayWriteBackground(target) else { continue }
            windows[key] = (target, frame)
        }
        return windows
    }

    /// Swish's "Drag the divider to resize multiple windows at once", in one
    /// pass on mouse-up: if one of the windows was resized along an edge it
    /// shared with the others, they follow it. All of them stay snapped.
    @MainActor
    private func followResize(from before: [String: CGRect]) {
        readFrames(of: snapTargets.filter { before[$0.key] != nil }) { [weak self] after in
            guard let self, self.mouseAllowedNow, !self.committing else { return }
            self.followResize(from: before, to: after)
        }
    }

    @MainActor
    private func followResize(from before: [String: CGRect], to after: [String: CGRect]) {
        let moves = SwishSnap.adjacentMoves(before: before, after: after,
                                            tolerance: Self.adjacencyTolerance(margin: margin))
        guard !moves.isEmpty else { return }
        for (key, frame) in after where moves[key] == nil {
            if let old = before[key], !WindowGeometry.close(old, frame) { history.moveSnapped(key: key, to: frame) }
        }
        GestureLog.shared.logFromAnyThread("Resize adjacent: \(moves.count) window(s) follow the shared edge", level: .action)
        let screens = WindowManager.shared.screens()
        let writes: [(key: String, target: WindowManager.Target, frame: CGRect, anchor: CGRect?)] = moves.compactMap { key, frame in
            guard let target = snapTargets[key] else { return nil }
            let anchor = WindowGeometry.screenIndex(for: frame, screens: screens.map(\.frame)).map { index -> CGRect in
                let area = Self.snapArea(screens[index].visible)
                return margin > 0 ? area.insetBy(dx: margin, dy: margin) : area
            }
            return (key, target, frame, anchor)
        }
        // One at a time, the pause asked again right before each write (S03).
        SwishGatedBatch.run(writes.sorted { $0.key < $1.key }[...], mayWrite: { write in
            MainActor.assumeIsolated {
                let service = TitleBarWindowSnap.shared
                return service.mouseAllowedNow && service.mayWriteBackground(write.target)
            }
        }, apply: { write, done in
            MainActor.assumeIsolated {
                WindowManager.shared.applySnap(write.frame, target: write.target, visible: write.anchor) { actual in
                    MainActor.assumeIsolated {
                        if let actual { TitleBarWindowSnap.shared.history.moveSnapped(key: write.key, to: actual) }
                        done()
                    }
                }
            }
        })
    }

    // MARK: Re-snapping after display changes (3.3.2)

    /// A display change can be waiting for the Dock, reading frames off
    /// main, or applying a batch. Undo must win at all three boundaries
    /// without cancelling another window or changing the snap chain.
    struct ResnapQueue {
        private var keys = Set<String>()
        private var generation = UUID()
        private(set) var queued = false

        mutating func schedule(_ candidates: Set<String>) {
            generation = UUID()
            keys = candidates
            queued = true
        }

        mutating func take() -> (id: UUID, keys: Set<String>)? {
            guard queued else { return nil }
            queued = false
            return (generation, keys)
        }

        mutating func cancel(_ key: String) { keys.remove(key) }
        func allows(_ id: UUID, key: String) -> Bool {
            id == generation && !queued && keys.contains(key)
        }
    }

    @MainActor
    func cancelResnap(for target: WindowManager.Target) {
        resnapQueue.cancel(Self.key(target))
    }

    /// The displays are about to change (the reconfiguration callback's begin
    /// flag, before macOS moves windows off a display that goes away): note
    /// which snapped windows still sit where they were snapped.
    @MainActor
    func displaysWillChange() {
        guard !resnapQueue.queued, active, Self.resnapOn(), !history.entries.isEmpty else { return }
        resnapQueue.schedule(snappedInPlace())
        scheduleResnap()
    }

    /// The displays changed (also the Dock or a resolution change, which may
    /// not pass through the reconfiguration callback): re-snap once settled.
    @MainActor
    func displaysChanged() {
        guard active, Self.resnapOn(), !history.entries.isEmpty else { resnapQueue = ResnapQueue(); return }
        if !resnapQueue.queued { resnapQueue.schedule(snappedInPlace()) }
        scheduleResnap()
    }

    @MainActor
    private func scheduleResnap() {
        resnapWork?.cancel()
        let item = DispatchWorkItem { MainActor.assumeIsolated { TitleBarWindowSnap.shared.resnap() } }
        resnapWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, Self.resnapDelaySeconds()), execute: item)
    }

    /// The history windows still at the frame AOM snapped them to. This has to
    /// be known before macOS moves them, so it is waited for: all apps are
    /// asked at once, and one that doesn't answer in 0.15 s is left out.
    @MainActor
    private func snappedInPlace() -> Set<String> {
        let snapped = history.entries.compactMap { key, entry in
            entry.place == nil ? nil : snapTargets[key].map { (key: key, target: $0, frame: entry.snapped) }
        }
        let apps = Array(Dictionary(grouping: snapped, by: { $0.target.pid }).values)
        let keys = AOMLocked(Set<String>())
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            for window in apps[index] {
                let asked = ProcessInfo.processInfo.systemUptime
                guard let frame = Self.boundedFrame(of: window.target, timeout: 0.15) else {
                    // A closed window answers at once; an app that hangs doesn't.
                    if ProcessInfo.processInfo.systemUptime - asked > 0.1 { return }
                    continue
                }
                if WindowGeometry.close(frame, window.frame) { keys.withValue { $0.insert(window.key) } }
            }
        }
        return keys.value
    }

    struct Resnap {
        let key: String
        let target: WindowManager.Target
        let frame: CGRect
        let anchor: CGRect
    }

    /// Swish's "Resnapping after …": each window still snapped when the
    /// displays changed gets its place again on the display it is on now.
    @MainActor
    private func resnap() {
        resnapWork = nil
        guard let batch = resnapQueue.take(), !batch.keys.isEmpty, Self.resnapOn(), resnapAllowedNow else { return }
        let screens = WindowManager.shared.screens()
        let frames = screens.map(\.frame)
        let areas = screens.map { Self.snapArea($0.visible) }
        let margin = self.margin
        // 7.27: the windows' frames are read (Accessibility IPC, up to a
        // second for many windows) on a utility queue, not the main thread;
        // the moves are applied back on main.
        let candidates = batch.keys.sorted().compactMap { key -> (String, SwishSnap.Place, WindowManager.Target)? in
            guard let place = history.entries[key]?.place, let target = snapTargets[key], mayWriteBackground(target) else { return nil }
            return (key, place, target)
        }
        guard !candidates.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var moves: [Resnap] = []
            let deadline = ProcessInfo.processInfo.systemUptime + 1
            for (key, place, target) in candidates {
                guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                guard !Self.isMinimizedOrFullscreen(target),
                      let current = Self.boundedFrame(of: target),
                      let frame = SwishSnap.resnapFrame(place: place, current: current, screens: frames, areas: areas,
                                                        margin: margin),
                      let index = WindowGeometry.screenIndex(for: frame, screens: frames) else { continue }
                let anchor = margin > 0 ? areas[index].insetBy(dx: margin, dy: margin) : areas[index]
                moves.append(Resnap(key: key, target: target, frame: frame, anchor: anchor))
            }
            guard !moves.isEmpty else { return }
            AOMMain.async {
                let service = TitleBarWindowSnap.shared
                guard service.resnapAllowedNow else { return }
                GestureLog.shared.logFromAnyThread("Resnapping after display change: \(moves.count) window(s)", level: .action)
                service.applyResnaps(moves[...], request: batch.id)
            }
        }
    }

    /// One window at a time, each once the last has landed; right before each
    /// write the pause, AOM's own and the window's app's, is asked again (S03).
    @MainActor
    private func applyResnaps(_ moves: ArraySlice<Resnap>, request: UUID) {
        SwishGatedBatch.run(moves, mayWrite: { move in
            MainActor.assumeIsolated {
                let service = TitleBarWindowSnap.shared
                return service.resnapQueue.allows(request, key: move.key)
                    && Self.resnapOn() && service.resnapAllowedNow && service.mayWriteBackground(move.target)
            }
        }, apply: { move, done in
            MainActor.assumeIsolated {
                WindowManager.shared.applySnap(move.frame, target: move.target, visible: move.anchor) { actual in
                    MainActor.assumeIsolated {
                        if let actual { TitleBarWindowSnap.shared.history.moveSnapped(key: move.key, to: actual) }
                        done()
                    }
                }
            }
        }, finished: { written in
            if written < moves.count {
                GestureLog.shared.logFromAnyThread("Resnapping: \(moves.count - written) window(s) skipped (paused or superseded)",
                                                   level: .detect)
            }
        })
    }

    /// Whether AOM may write to a window it is not gesturing on (re-snapping,
    /// resizing a neighbour, drag to unsnap): never one of AOM's own, never
    /// one of an app paused in AOM (S03: these used the frontmost app's pause).
    @MainActor
    private func mayWriteBackground(_ target: WindowManager.Target) -> Bool {
        SwishSnap.mayWriteBackground(ownApp: target.pid == ProcessInfo.processInfo.processIdentifier,
                                     appPaused: Self.appPaused(target.pid))
    }

    /// The pause rules for the other inputs: hotkeys answer to keyboard
    /// pauses, the mouse handlers to pointer ones, re-snapping to a paused AOM.
    @MainActor var hotkeyAllowedNow: Bool {
        screenInUse && Self.mayMoveWindow(active: active, gateAllows: AutomationGate.allows(.keyboard))
    }
    @MainActor private var mouseAllowedNow: Bool {
        screenInUse && Self.mayMoveWindow(active: active, gateAllows: AutomationGate.allows(.mouse))
    }
    @MainActor private var resnapAllowedNow: Bool {
        Self.mayMoveWindow(active: active, gateAllows: AutomationGate.allows(.system))
    }

    @MainActor static func key(_ target: WindowManager.Target) -> String {
        "\(target.pid):\(CFHash(target.window))"
    }

    /// The per-app pause for the app that owns a window (main thread).
    @MainActor static func appPaused(_ pid: pid_t) -> Bool {
        TriggerSuppression.shared.isPaused(forApp: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier)
    }

    static func flag(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    @MainActor var hapticsOn: Bool { Self.flag(Self.hapticKey, default: true) }

    @MainActor var primaryTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    @MainActor
    var margin: CGFloat { Self.margin() }
}
