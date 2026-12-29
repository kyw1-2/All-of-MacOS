import AOMCore
import Foundation
import AppKit
import Carbon
import os

class ActionExecutor {
    // Hook for testing — when set, actions call this instead of performing real work
    static var onActionExecuted: ((TriggerAction) -> Void)?

    // Bind workflow actions to the real frontmost app, including AOM itself.
    // Previously AOM activation redirected input/window actions to the last external app.
    private static func executionWindow() -> WindowManager.Target? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        return WindowManager.shared.captureTarget(pid: front.processIdentifier)
    }
    private final class ExecutionContext {
        let id = UUID()
        var cancelled = false
        var remainingCalls = 1000
        /// 7.46: the run came from a mouse (its buttons, or the keys its side
        /// buttons send): Back/Forward act on the window under the pointer.
        var pointerOrigin = false
        var held = HeldInputs()
        /// Steps of the run itself that are left as the last run did them.
        var kept: [UUID] = []
    }
    private struct Invocation {
        let triggerID: UUID
        let context: ExecutionContext
        let runner: ActionSequenceRunner
    }
    private static var sequences: [UUID: Invocation] = [:]
    // A cancellation from Last Runs belongs to this root invocation only.
    // A subsequent press of the same shortcut gets a different key.
    struct VisibleRun: Identifiable {
        let id: UUID
        let trigger: UUID
        let started: Date
    }
    private static var visibleRuns: [UUID: VisibleRun] = [:]
    static let runsChanged = Notification.Name("AOMCancellableRunsChanged")
    static func runningRuns(for trigger: UUID) -> [VisibleRun] {
        visibleRuns.values.filter { $0.trigger == trigger }.sorted { $0.started < $1.started }
    }
    static func stopRun(_ key: UUID, of trigger: UUID) {
        guard visibleRuns[key]?.trigger == trigger, let current = sequences[key] else { return }
        current.context.cancelled = true
        let group = Array(sequences.values).filter { $0.context.id == current.context.id }
        for item in group { item.runner.cancel() }
    }

    private(set) static var registeredTriggers: [Trigger] = []
    /// The same by id: each run asks for its trigger three times.
    private(set) static var triggersByID: [UUID: Trigger] = [:]
    // Keep tombstones so queued callbacks cannot turn a deleted/disabled binding
    // into an ad-hoc invocation using stale fallback actions.
    private(set) static var inactiveTriggerIDs = Set<UUID>()
    private static var activationGroups: [ActivationGroup] = []
    private static var holds: [UUID: HoldRepeater] = [:]

    /// Open URL's target (Codex F16): a value with a scheme keeps it — https,
    /// mailto:, tel:, sms:, facetime:, an app's own scheme — and a bare web
    /// address ("apple.com") gets https://. Empty is nil.
    ///
    /// 9.3.1: a server on this Mac ("localhost:8080/x", "127.0.0.1:3000")
    /// gets http://, as Text Actions' Open Link and the browsers do. It got
    /// https://, and the browser said it can't connect.
    static func openURLTarget(_ value: String) -> URL? {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if let colon = raw.firstIndex(of: ":") {
            let scheme = raw[..<colon]
            let rest = raw[raw.index(after: colon)...]
            // "apple.com:8080" or "localhost:8080" is a host and port, not a
            // scheme; "sms:010" and "raycast://x" are schemes.
            let port = rest.prefix(while: { $0 != "/" })
            let looksLikePort = !port.isEmpty && port.allSatisfy(\.isNumber)
                && (scheme.contains(".") || scheme.lowercased() == "localhost")
            if !looksLikePort, let first = scheme.first, first.isLetter,
               scheme.allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) }),
               let url = URL(string: raw), url.scheme != nil {
                return url
            }
        }
        return URL(string: (isPlainLocalServer(raw) ? "http://" : "https://") + raw)
    }

    /// Pure: an address without a scheme that names this Mac. The two ports
    /// that mean https keep it.
    private static func isPlainLocalServer(_ address: String) -> Bool {
        let host = address.prefix(while: { !"/?#:".contains($0) })
        let rest = address[host.endIndex...]
        let port: Substring = rest.hasPrefix(":") ? rest.dropFirst().prefix(while: \.isNumber) : ""
        guard port != "443", port != "8443" else { return false }
        if host.lowercased() == "localhost" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    static func registerTriggers(_ triggers: [Trigger], groups: [ActivationGroup] = []) {
        let next = triggers.filter(\.isEnabled)
        inactiveTriggerIDs.formUnion(triggersByID.keys)
        inactiveTriggerIDs.formUnion(triggers.map(\.id))
        inactiveTriggerIDs.subtract(next.map(\.id))
        let groupsChanged = activationGroups.map(\.unnamed) != groups.map(\.unnamed)
        // Registration changes invalidate delayed starts and ordinary sequences,
        // not only repeat-while-held loops.
        // One dictionary per side (Codex F19): the two linear searches per
        // ID made every save O(n²), up to 2,000 triggers after a BTT import.
        let before = triggersByID
        let after = Dictionary(next.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in Set(before.keys).union(after.keys) where groupsChanged || before[id] != after[id] {
            cancelSequence(id)
        }
        activationGroups = groups
        registeredTriggers = next
        triggersByID = after
    }
    // Historical API name; this now returns the actual frontmost bundle ID (also AOM).
    static var externalBundleID: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
    static func cheatSheetTriggers() -> [Trigger] {
        let front = externalBundleID
        return registeredTriggers.filter { trigger in
            TriggerResolver.resolve(registeredTriggers, payload: trigger.input, frontBundleID: front,
                payloadOf: { $0.input }, appBundleIDOf: { $0.appBundleID },
                modifiers: trigger.requiredModifiers ?? 0, requiredModifiersOf: { $0.requiredModifiers },
                groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
                .contains { $0.id == trigger.id }
        }.sorted { $0.order < $1.order }
    }

    /// 7.27: whether one trigger is among `cheatSheetTriggers()`, resolving
    /// only its own input (O(N), where filtering every trigger was O(N²)).
    static func isTriggerActive(_ trigger: Trigger) -> Bool {
        TriggerResolver.resolve(registeredTriggers, payload: trigger.input, frontBundleID: externalBundleID,
            payloadOf: { $0.input }, appBundleIDOf: { $0.appBundleID },
            modifiers: trigger.requiredModifiers ?? 0, requiredModifiersOf: { $0.requiredModifiers },
            groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
            .contains { $0.id == trigger.id }
    }

    static func releaseHold(_ id: UUID) { if holds[id] != nil { cancelSequence(id) } }
    static func cancelSequence(_ id: UUID) {
        TriggerGate.cancel(id)
        holds.removeValue(forKey: id)?.cancel()
        cancelInvocations(id)
    }
    private static func cancelInvocations(_ id: UUID) {
        let contexts = sequences.values.filter { $0.triggerID == id }.map(\.context)
        for context in contexts {
            context.cancelled = true
            Array(sequences.values).filter { $0.context.id == context.id }.forEach { $0.runner.cancel() }
        }
    }
    static func cancelAllSequences() {
        TriggerGate.cancelAll()
        Array(holds.values).forEach { $0.cancel() }; holds.removeAll()
        let active = Array(sequences.values)
        active.forEach { $0.context.cancelled = true }
        active.forEach { $0.runner.cancel() }
        if onActionExecuted == nil {
            ExtendedActions.releaseHeldModifiers()
            releaseDrag()
            ExtendedActions.silence()
            WindowDragController.shared.stop()
        }
    }

    /// Start Drag pressed the left button and nothing has let it go.
    private static var dragIsHeld = false
    /// 9.3.1: nothing but Stop Drag let the button go; with AOM paused, or
    /// quit, that step never came and the Mac kept dragging.
    private static func releaseDrag() {
        guard dragIsHeld else { return }
        dragIsHeld = false
        // A click of the person's own ended it already.
        guard CGEventSource.buttonState(.combinedSessionState, button: .left) else { return }
        SyntheticInput.post(CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .leftMouseUp,
                                    mouseCursorPosition: CGEvent(source: nil)?.location ?? .zero, mouseButton: .left))
    }

    /// 9.3.1: a run that failed or was stopped after Hold Modifier Key Down
    /// left ⌘ down for every app: the step that lets it go came after.
    private static func letGo(_ held: HeldInputs) {
        guard onActionExecuted == nil else { return }
        if !held.modifiers.isEmpty { ExtendedActions.releaseHeldModifiers(held.modifiers) }
        if held.isDragging { releaseDrag() }
    }
    /// Physical inputs enter here; editor tests and Named Trigger calls never start a hold loop.
    static func fire(triggerID: UUID, fallbackActions: [TriggerAction], fromTrackpad: Bool = false,
                     isHeld: (() -> Bool)? = nil, pointerOrigin: Bool = false) {
        guard TriggerGate.admit(triggerID: triggerID, trigger: nil, redispatch: { fire(triggerID: triggerID, fallbackActions: fallbackActions, fromTrackpad: fromTrackpad, isHeld: isHeld, pointerOrigin: pointerOrigin) }) else { return }
        let trigger = triggersByID[triggerID]
        // Keyboard, mouse-button, drawing and system inputs all funnel through
        // here, so their runs are counted once at dispatch. The trackpad
        // monitor keeps its own detect/fire statistics and passes
        // fromTrackpad, which must not be counted twice.
        if !fromTrackpad, let trigger {
            // 7.37 (D1, F4): the run names its trigger, in one hop.
            GestureStatistics.shared.recordRunFromAnyThread(trigger.input.displayName, triggerID: trigger.id)
        }
        let startApp = externalBundleID
        let startModifiers = NSEvent.modifierFlags.rawValue & TriggerResolver.modifierMask
        let run: (@escaping (Bool) -> Void) -> Void = { done in
            executeActions(trigger?.actions ?? fallbackActions, fromTrackpad: fromTrackpad, triggerID: triggerID,
                           pointerOrigin: pointerOrigin, completion: done)
        }
        // 9.3.1: a short press can be over before the main thread gets here. The
        // key was kept from the app in front, so it runs once; it did nothing.
        guard let trigger, trigger.repeatWhileHeld, trigger.supportsHold, let isHeld,
              isHeld() || trigger.delayBeforeTriggeringMs > 0 else {
            run { _ in }; return
        }
        guard holds[triggerID] == nil, holds.count < 16 else { return }
        let repeater = HoldRepeater(delayMs: trigger.holdDelayMs, intervalMs: trigger.holdIntervalMs,
            isHeld: {
                isHeld() && TriggerSuppression.shared.allows(trigger) && externalBundleID == startApp &&
                NSEvent.modifierFlags.rawValue & TriggerResolver.modifierMask == startModifiers &&
                (AutomationGate.isOn)
            }, perform: run)
        holds[triggerID] = repeater
        repeater.start { holds.removeValue(forKey: triggerID); cancelSequence(triggerID) }
    }
    static func executeActions(_ actions: [TriggerAction], fromTrackpad: Bool = false,
                               triggerID: UUID? = nil, pointerOrigin: Bool = false, kept: [UUID] = [], completion: ((Bool) -> Void)? = nil) {
        let id = triggerID ?? UUID()
        let context = ExecutionContext()
        context.pointerOrigin = pointerOrigin
        context.kept = kept
        execute(actions, fromTrackpad: fromTrackpad, triggerID: id, context: context, path: [id], completion: completion)
    }
    static func executeNamedTrigger(_ name: String, completion: ((Bool) -> Void)? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { completion?(false); return }
        let candidates = namedTriggerCandidates(trimmed)
        guard candidates.count == 1, let named = candidates.first else {
            GestureLog.shared.logFromAnyThread("Named Trigger '\(trimmed)' missing or ambiguous", level: .error)
            completion?(false); return
        }
        executeActions(named.actions, triggerID: named.id, completion: completion)
    }

    /// The Named Triggers called `name` that apply in the frontmost app now;
    /// one of them runs only when there is exactly one.
    static func namedTriggerCandidates(_ name: String) -> [Trigger] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return TriggerResolver.resolve(registeredTriggers, payload: trimmed, frontBundleID: externalBundleID,
            payloadOf: { if case .namedTrigger(let n) = $0.input { return n.trimmingCharacters(in: .whitespacesAndNewlines) }; return nil },
            appBundleIDOf: { $0.appBundleID }, groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
    }
    /// Queue the exact trigger selected by the caller. The immediate result
    /// is admission only. The steps can still fail later.
    static func enqueueNamedTrigger(_ trigger: Trigger) -> Bool {
        guard trigger.isEnabled, case .namedTrigger = trigger.input, triggersByID[trigger.id] == trigger else { return false }
        return execute(trigger.actions, fromTrackpad: false, triggerID: trigger.id, context: ExecutionContext(),
                       path: [trigger.id], completion: nil)
    }

    @discardableResult
    private static func execute(_ actions: [TriggerAction], fromTrackpad: Bool, triggerID: UUID,
                                context: ExecutionContext, path: [UUID], completion: ((Bool) -> Void)?) -> Bool {
        guard !context.cancelled, context.remainingCalls > 0, path.count <= 16 else { completion?(false); return false }
        context.remainingCalls -= 1
        let policy = triggersByID[triggerID]?.executionPolicy ?? .ignoreWhileRunning
        let active = sequences.values.filter { $0.triggerID == triggerID }
        if !active.isEmpty {
            switch policy {
            case .ignoreWhileRunning:
                if path.count == 1 { AutomationRuns.missed([triggerID], .busy) }
                completion?(false)
                return false
            case .restart: cancelInvocations(triggerID)
            case .parallel: guard active.count < 4 else { completion?(false); return false }
            }
        }
        guard sequences.count < 32 else { completion?(false); return false }
        if let problem = ActionTree.problem(actions) ?? ActionTree.missing(actions) {
            GestureLog.shared.logFromAnyThread(problem, level: .error); completion?(false); return false
        }
        // The runs of an automation the person made; a menu's or a button's own
        // steps have no history.
        let record = triggersByID[triggerID].map { _ in
            AutomationRunRecorder(trigger: triggerID, app: NSWorkspace.shared.frontmostApplication?.localizedName, kept: path.count == 1 ? context.kept : [])
        }
        let key = UUID() // Invocation identity prevents old completions removing a replacement run.
        let target = onActionExecuted == nil && ActionTree.rows(actions).contains { $0.action.actionType.category == .windowManagement }
            ? executionWindow() : nil
        let runner = ActionSequenceRunner(perform: { action, done in
            guard !context.cancelled else { done(false); return }
            if action.actionType == .triggerNamedTrigger {
                let name = action.parameters.namedTriggerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let candidates = TriggerResolver.resolve(registeredTriggers, payload: name, frontBundleID: externalBundleID,
                    payloadOf: { if case .namedTrigger(let name) = $0.input { return name.trimmingCharacters(in: .whitespacesAndNewlines) }; return nil },
                    appBundleIDOf: { $0.appBundleID }, groups: activationGroups, activationGroupIDOf: { $0.activationGroupID })
                guard !name.isEmpty, candidates.count == 1, let named = candidates.first,
                      !path.contains(named.id), path.count < 16 else {
                    GestureLog.shared.logFromAnyThread("Named Trigger missing, ambiguous, or recursive", level: .error)
                    done(false); return
                }
                execute(named.actions, fromTrackpad: fromTrackpad, triggerID: named.id, context: context, path: path + [named.id], completion: done)
                return
            }
            if action.actionType == .setVariable {
                let name = action.parameters.variableName ?? ""
                // 9.3.1: with the values of the steps before it, like the other
                // texts of a step: {{var:name}} itself was stored.
                let value = WorkflowVariables.interpolate(action.parameters.variableValue ?? "")
                let ok = WorkflowVariables.set(name, value: value)
                if ok { onActionExecuted?(action) }
                else { GestureLog.shared.logFromAnyThread("“\(name)” could not be stored: a value has at most 512 characters, and there are at most 128 variables", level: .error) }
                done(ok)
                return
            }
            if ControlFlowActions.handles(action.actionType) {
                ControlFlowActions.perform(action, testing: onActionExecuted != nil,
                                           isCancelled: { context.cancelled }, completion: done)
                return
            }
            let selected = action.parameters.useCurrentWindow == true ? executionWindow() : target
            if onActionExecuted == nil, action.actionType.needsFocusedWindow,
               action.parameters.windowTarget != "underCursor", selected == nil {
                GestureLog.shared.logFromAnyThread("No accessible window for this step", level: .error); done(false); return
            }
            context.held.note(action)
            executeAction(action, windowTarget: selected, fromTrackpad: fromTrackpad, underPointer: context.pointerOrigin,
                          isCancelled: { context.cancelled }, completion: done)
        }, matches: { action in
            let p = action.parameters
            let app = NSWorkspace.shared.frontmostApplication
            let bundleID = app?.bundleIdentifier ?? ""
            var title = ""
            if !(p.windowTitleContains ?? "").isEmpty || !(p.windowTitleRegex ?? "").isEmpty { title = frontWindowTitle(app) }
            let needsSystem = p.minimumBatteryPercent != nil || p.maximumBatteryPercent != nil || p.powerSource != nil || p.minimumDisplayCount != nil || p.maximumDisplayCount != nil
            return ActionSequenceRunner.matches(action, bundleID: bundleID, windowTitle: title, system: needsSystem ? SystemConditions.current() : nil)
        }, branchMatches: { action in
            let p = action.parameters
            let app = NSWorkspace.shared.frontmostApplication
            let kind = p.conditionKind ?? "variable"
            var title = ""
            if kind == "window" { title = frontWindowTitle(app) }
            let location = WorkflowBranchCondition.cursorFraction()
            return WorkflowBranchCondition.matches(p, app: app?.bundleIdentifier ?? "", title: title,
                mouseX: location.x, mouseY: location.y, variable: { WorkflowVariables.value($0) },
                clipboard: { NSPasteboard.general.string(forType: .string) },
                appName: app?.localizedName ?? "")
        })
        sequences[key] = Invocation(triggerID: triggerID, context: context, runner: runner)
        if let record {
            runner.onStep = record.step
            if path.count == 1 {
                visibleRuns[key] = VisibleRun(id: key, trigger: triggerID, started: Date())
                DispatchQueue.main.async {
                    if visibleRuns[key] != nil { NotificationCenter.default.post(name: runsChanged, object: triggerID) }
                }
            }
        }
        runner.run(actions, isChecked: true) { [weak runner] ok in
            sequences.removeValue(forKey: key)
            if visibleRuns.removeValue(forKey: key) != nil {
                NotificationCenter.default.post(name: runsChanged, object: triggerID)
            }
            let wasCancelled = context.cancelled || runner?.wasCancelled == true
            if let run = record?.finished(ok: ok, cancelled: wasCancelled, power: SystemConditions.current().powerSource) {
                AOMMain.now { AutomationRuns.shared.add(run, steps: actions) }
            }
            // The run itself; a Named Trigger it called is one of its steps.
            if !ok, path.count == 1 { letGo(context.held) }
            completion?(ok)
        }
        return true
    }

    /// The front window's title for a step's condition, for a moment: several
    /// steps ask one after the other. 9.2: with a limit. A front app that hangs
    /// held AOM's main thread for macOS's own seconds, with every step.
    private static func frontWindowTitle(_ app: NSRunningApplication?) -> String {
        guard let pid = app?.processIdentifier else { return "" }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastTitle, last.pid == pid, now - last.time < 0.1 { return last.title }
        let title = AOMAX.focusedWindowTitle(pid: pid) ?? ""
        lastTitle = (pid, title, ProcessInfo.processInfo.systemUptime)
        return title
    }
    private static var lastTitle: (pid: pid_t, title: String, time: TimeInterval)?

    // MARK: - Force quit

    /// One candidate for force-quitting. Kept as a plain value so the target
    /// rule below can be tested without launching or killing anything.
    struct ForceQuitCandidate: Equatable {
        let pid: pid_t
        let bundleID: String?
    }

    /// Which processes to SIGKILL, given the running apps, the configured
    /// target, the frontmost app and this process's own identity.
    ///
    /// Extracted from the executor so the two rules that matter can be tested
    /// directly: an empty target means "the frontmost app", and this process is
    /// never among the results. Getting the second one wrong kills the gesture
    /// engine from inside itself.
    static func forceQuitTargets(
        candidates: [ForceQuitCandidate],
        configuredBundleID: String?,
        frontmostBundleID: String?,
        ownPID: pid_t,
        ownBundleID: String?
    ) -> [ForceQuitCandidate] {
        let selected: [ForceQuitCandidate]
        if let configuredBundleID, !configuredBundleID.isEmpty {
            selected = candidates.filter { $0.bundleID == configuredBundleID }
        } else if let frontmostBundleID {
            selected = candidates.filter { $0.bundleID == frontmostBundleID }
        } else {
            selected = []
        }
        return selected.filter { $0.pid != ownPID && $0.bundleID != ownBundleID }
    }

    /// SIGKILL the configured app, or the frontmost one when nothing is named.
    ///
    /// SIGKILL rather than terminate(): terminate() is the polite request
    /// `quitApplication` already sends, and a hung app ignores it. This is the
    /// gesture you reach for when something has stopped responding.
    @discardableResult
    private static func forceQuit(bundleID: String?) -> Bool {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier

        let running = NSWorkspace.shared.runningApplications
        let candidates = running.map {
            ForceQuitCandidate(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier)
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        let targets = forceQuitTargets(
            candidates: candidates,
            configuredBundleID: bundleID,
            frontmostBundleID: frontmost,
            ownPID: ownPID,
            ownBundleID: ownBundleID
        )

        guard !targets.isEmpty else {
            GestureLog.shared.logFromAnyThread("Force Quit: no matching app is running", level: .error)
            return false
        }
        var allKilled = true
        for target in targets {
            let name = running.first { $0.processIdentifier == target.pid }?.localizedName ?? "?"
            GestureLog.shared.logFromAnyThread(
                "forceQuit: SIGKILL \(name) (pid \(target.pid))",
                level: .action
            )
            if kill(target.pid, SIGKILL) != 0 { allKilled = false }
        }
        return allKilled
    }

    static func executeAction(_ action: TriggerAction) {
        executeActions([action])
    }

    private static func executeAction(_ action: TriggerAction, windowTarget: WindowManager.Target?, fromTrackpad: Bool = false,
                                      underPointer: Bool = false,
                                      isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void) {
        guard !isCancelled() else { completion(false); return }
        guard !action.isRetired else { completion(true); return }
        let action = WorkflowVariables.interpolated(action)
        ActionExecutor.log.debug("Executing \(action.actionType.rawValue, privacy: .public)")
        GestureLog.shared.logFromAnyThread("Executing: \(action.actionType.rawValue)\(actionDetail(action))", level: .action)

        // If test hook is set, call it and return
        if let hook = onActionExecuted {
            hook(action)
            completion(true)
            return
        }

        // Destructive actions ask first unless the step explicitly opts out.
        if action.actionType.isDestructive, action.parameters.requiresConfirmation != false {
            // 7.59 (line audit W05): Force Quit with no app named means the app
            // in front when it was asked; the question itself can bring AOM
            // forward, so the answer must not pick whatever is in front then.
            var asked = action
            if action.actionType == .forceQuitApplication, asked.parameters.applicationName?.isEmpty != false {
                guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { completion(false); return }
                asked.parameters.applicationName = front
            }
            let pinned = asked
            ActionConfirmation.confirm(action.actionType) { confirmed in
                guard confirmed else {
                    GestureLog.shared.logFromAnyThread("\(action.actionType.rawValue) cancelled", level: .action)
                    completion(false); return
                }
                var approved = pinned
                approved.parameters.requiresConfirmation = false
                executeAction(approved, windowTarget: windowTarget, fromTrackpad: fromTrackpad, underPointer: underPointer,
                              isCancelled: isCancelled, completion: completion)
            }
            return
        }
        if [.pressAccessibilityElement, .setAccessibilityValue].contains(action.actionType) {
            AccessibilityAutomation.perform(action, isCancelled: isCancelled, completion: completion); return
        }
        if action.actionType == .sendKeyStroke, action.parameters.targetApplicationBundleID?.isEmpty == false {
            completion(AccessibilityAutomation.sendShortcut(action.parameters)); return
        }
        if action.actionType == .sendKeyStroke, let keyCode = action.parameters.shortcutKeyCode {
            let flags = NSEvent.ModifierFlags(rawValue: action.parameters.shortcutModifiers ?? 0)
            if ShortcutMenuPress.isNavigationShortcut(keyCode, flags) {
                sendNavigationShortcut(keyCode: keyCode, flags: flags, underPointer: underPointer,
                                       isCancelled: isCancelled, completion: completion)
                return
            }
        }
        if ExtendedActions.handles(action.actionType) {
            ExtendedActions.perform(action, isCancelled: isCancelled, completion: completion)
            return
        }
        if ParityActions.handles(action.actionType) {
            ParityActions.perform(action, isCancelled: isCancelled, completion: completion)
            return
        }
        if Actions728.handles(action.actionType) {
            Actions728.perform(action, completion: completion)
            return
        }

        if action.actionType == .sendKeyStroke, action.parameters.shortcutKeyCode == nil {
            GestureLog.shared.logFromAnyThread("Record a keyboard shortcut before running this step", level: .error)
            completion(false); return
        }
        if action.actionType == .toggleDoNotDisturb {
            // A named Shortcut runs without a shell, so the name needs no quoting.
            if let name = action.parameters.shortcutName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                DispatchQueue.main.async { MainActor.assumeIsolated { RecordingFocus.run(name) { ok, _ in completion(ok) } } }
                return
            }
            let script = "/usr/bin/shortcuts run \"Toggle Focus\" 2>/dev/null || /usr/bin/shortcuts run \"방해금지 모드 켜기/끄기\" 2>/dev/null"
            ScriptRunnerClient.shared.run(kind: "shell", source: script, timeout: 5) { code, _, _ in
                completion(code == 0)
            }
            return
        }
        if action.actionType == .openURL {
            guard let url = Self.openURLTarget(action.parameters.url ?? "") else { completion(false); return }
            completion(NSWorkspace.shared.open(url)); return
        }
        if [.quitApplication, .hideApplication, .toggleApplication].contains(action.actionType) {
            controlApplication(action.actionType, identifier: action.parameters.applicationName, completion: completion)
            return
        }
        if [.showFloatingMenu, .hideFloatingMenus, .editFloatingMenus].contains(action.actionType) {
            switch action.actionType {
            case .showFloatingMenu: completion(FloatingMenuController.shared.show(action.parameters.floatingMenuName ?? ""))
            case .hideFloatingMenus: FloatingMenuController.shared.hideAll(); completion(true)
            default: FloatingMenuController.shared.edit(); completion(true)
            }
            return
        }
        if [.runShellScript, .runAppleScript, .runJavaScript, .runSwiftScript].contains(action.actionType) {
            let kind: String
            switch action.actionType {
            case .runShellScript: kind = "shell"
            case .runAppleScript: kind = "applescript"
            case .runSwiftScript: kind = "swift"
            default: kind = "javascript"
            }
            ScriptRunnerClient.shared.run(kind: kind,
                source: action.parameters.scriptContent ?? "", timeout: action.parameters.scriptTimeoutSeconds ?? 30) { code, output, timedOut in
                    ScriptActionResults.record(name: action.parameters.scriptResultVariable, output: output, code: code, timedOut: timedOut)
                    // 9.3.1: -1 is AOM's own word ("Two scripts are already running"),
                    // not the script's.
                    let ending = code == -1 && !output.isEmpty ? "Script did not run: \(output.prefix(200))" : "Script completed (exit \(code))"
                    GestureLog.shared.logFromAnyThread(timedOut ? "Script timed out" : ending, level: code == 0 && !timedOut ? .action : .error)
                    // Say when Apple Events were the reason (-1743, -600).
                    if code != 0, !timedOut { AppleEventScripts.explain(kind: kind, output: output) }
                    completion(code == 0 && !timedOut)
                }
            return
        }
        if WindowPinningService.actionTypes.contains(action.actionType) {
            onMain { WindowPinningService.shared.perform(action.actionType, target: windowTarget,
                                                         isCancelled: isCancelled, completion: completion) }
            return
        }
        if action.actionType == .showWindowSwitcher {
            onMain { WindowSwitcherController.shared.show(); completion(true) }
            return
        }
        if [.setAppVolume, .toggleAppMute, .setAppAudioOutput, .toggleMuteAllApps, .muteFrontAppAudio].contains(action.actionType) {
            onMain { completion(AppAudioMixerService.shared.perform(action)) }
            return
        }
        if action.actionType == .muteVolume {
            onMain { AudioOutputService.shared.toggleOutputMute(completion: completion) }
            return
        }
        if action.actionType.category == .windowManagement {
            WindowManager.shared.execute(action.actionType, target: windowTarget,
                parameters: action.parameters, completion: completion)
            return
        }
        if action.actionType == .setSoundOutput {
            AudioOutputService.shared.select(name: action.parameters.audioOutputName ?? "",
                uid: action.parameters.audioOutputUID, completion: completion)
            return
        }
        if Self.mouseActionTypes.contains(action.actionType) {
            performMouseAction(action, completion: completion)
            return
        }
        if action.actionType == .activateApplication || action.actionType == .launchApplication {
            activateApplication(action.parameters, completion: completion)
            return
        }
        if action.actionType == .typeText {
            if let item = action.parameters.keychainItem?.trimmingCharacters(in: .whitespacesAndNewlines), !item.isEmpty {
                typeKeychainItem(item, requiresAuth: action.parameters.keychainRequiresAuth ?? false,
                                 intervalMs: action.parameters.typingIntervalMs, isCancelled: isCancelled, completion: completion)
                return
            }
            typeText(action.parameters.text ?? "", intervalMs: action.parameters.typingIntervalMs, isCancelled: isCancelled, completion: completion)
            return
        }
        if action.actionType == .volumeUp || action.actionType == .volumeDown {
            let step = action.parameters.volumeStepPercent ?? 6
            guard step.isFinite, step > 0, step <= 100 else { completion(false); return }
            AudioOutputService.shared.adjustVolume(percentagePoints: action.actionType == .volumeUp ? step : -step, completion: completion)
            return
        }
        switch action.actionType {
        case .captureAllInOne: onMain { CaptureCoordinator.shared.captureAllInOne(completion: completion) }; return
        case .captureActiveWindow: onMain { CaptureCoordinator.shared.captureActiveWindow(completion: completion) }; return
        case .captureScrollingHorizontal: onMain { CaptureCoordinator.shared.captureScrollingHorizontal(completion: completion) }; return
        case .recordFullscreen: onMain { ScreenRecordingService.shared.recordFullscreenUnderPointer(completion: completion) }; return
        case .pauseRecording, .resumeRecording:
            onMain {
                let service = ScreenRecordingService.shared
                guard service.isRecording else { completion(false); return }
                if action.actionType == .pauseRecording { service.pauseRecording() } else { service.resumeRecording() }
                completion(service.isPaused == (action.actionType == .pauseRecording))
            }; return
        case .stopRecording:
            onMain {
                Task { @MainActor in
                    do { completion(try await ScreenRecordingService.shared.stopRecording() != nil) }
                    catch { completion(false) }
                }
            }; return
        case .restoreRecentlyClosedOverlay:
            onMain {
                let service = CaptureCoordinator.shared
                guard service.canRestoreQuickAccess else { completion(false); return }
                service.restoreRecentlyClosedOverlay(); completion(true)
            }; return
        case .captureArea: onMain { CaptureCoordinator.shared.captureArea(completion: completion) }; return
        case .captureFullscreen: onMain { CaptureCoordinator.shared.captureFullscreen(completion: completion) }; return
        case .captureWindow: onMain { CaptureCoordinator.shared.captureWindowFromPicker(completion: completion) }; return
        case .captureWindowUnderCursor: onMain { CaptureCoordinator.shared.captureWindowUnderCursor(completion: completion) }; return
        case .capturePreviousArea: onMain { CaptureCoordinator.shared.capturePreviousArea(completion: completion) }; return
        case .captureScrolling: onMain { CaptureCoordinator.shared.captureScrolling(completion: completion) }; return
        case .captureAllDisplays: onMain { CaptureCoordinator.shared.captureAllDisplays(completion: completion) }; return
        case .captureSelfTimer:
            onMain { CaptureCoordinator.shared.captureWithSelfTimer(seconds: action.parameters.selfTimerSeconds ?? 5, completion: completion) }; return
        case .captureText, .captureTextWithLineBreaks, .captureTextWithoutLineBreaks:
            let breaks: Bool? = action.actionType == .captureText ? nil : action.actionType == .captureTextWithLineBreaks
            onMain { CaptureCoordinator.shared.captureText(keepsLineBreaks: breaks, completion: completion) }; return
        case .captureTextPreviousArea: onMain { CaptureCoordinator.shared.captureTextFromPreviousArea(completion: completion) }; return
        case .copyLastCapture: onMain { CaptureActions.copyLastCapture(completion: completion) }; return
        case .saveLastCapture: onMain { CaptureActions.saveLastCapture(completion: completion) }; return
        case .pinLastCapture: onMain { CaptureActions.pinLastCapture(completion: completion) }; return
        case .ocrLastCapture:
            onMain { CaptureActions.copyTextFromLastCapture(keepsLineBreaks: action.parameters.ocrKeepsLineBreaks, completion: completion) }; return
        default: break
        }

        if action.actionType == .toggleDarkMode {
            // Needs Automation permission for System Events; a denied or
            // timed-out script used to be reported as success. 3.4.0: the
            // failure is explained (-1743 and friends) and a System Events
            // that was not running (-600) is asked once more.
            let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to not (get dark mode)"
            // The system change propagates to AOM by itself; forcing
            // NSApp.appearance here pinned AOM and ignored "Follow System".
            AppleEventScripts.run(script, action: "Dark Mode", timeout: 5) { success in
                if success {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        let isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
                        GestureHUD.shared.show(title: "Dark Mode", detail: isDark ? "ON (Dark)" : "OFF (Light)", kind: .completed)
                    }
                }
                completion(success)
            }
            return
        }
        if action.actionType == .recordScreen {
            onMain {
                // Starting without Screen Recording permission cannot succeed
                // (it used to be reported as success); stopping always can.
                let service = ScreenRecordingService.shared
                guard service.isRecording || ActionPermissions.canRecordScreen else {
                    GestureLog.shared.logFromAnyThread(ActionPermissions.screenRecordingDeniedMessage, level: .error)
                    ActionPermissions.screenRecordingDenied()
                    completion(false); return
                }
                service.toggleRecording()
                completion(true)
            }
            return
        }
        // Cases below report what they could verify; the default stays true
        // only for actions that complete elsewhere or cannot fail visibly.
        var result = true
        defer { completion(result) }
        switch action.actionType {
        case .showPinnedWindowPicker, .selectWindowToPin, .togglePinFrontWindow, .togglePinWindowUnderCursor, .unpinAllWindows:
            break // Completed asynchronously above.
        case .showHUD:
            let text = action.parameters.hudText ?? action.displayName
            GestureHUD.shared.show(text, kind: .explicit)
        case .showCheatSheet:
            if Thread.isMainThread { GestureHUD.shared.toggleCheatSheet() }
            else { DispatchQueue.main.async { GestureHUD.shared.toggleCheatSheet() } }
        case .triggerNamedTrigger: break // Dispatched with the caller's recursion and cancellation context.
        case .actionGroup, .ifElse, .wait: break // Handled by ActionSequenceRunner.
        case .setVariable: break // Handled before the test hook by workflow execution.
        case .maximizeWindow, .minimizeWindow, .snapWindowLeft, .snapWindowRight,
             .snapWindowTopLeft, .snapWindowTopRight, .snapWindowBottomLeft, .snapWindowBottomRight,
             .centerWindow, .moveWindowNextMonitor, .moveWindowPreviousMonitor,
             .moveWindowNextMonitorAndMaximize, .restoreWindowSize, .customSnapWindow, .undoWindowPlacement, .saveWindowLayout, .restoreWindowLayout, .setSoundOutput,
             .snapWindowLeftThird, .snapWindowCenterThird, .snapWindowRightThird,
             .snapWindowLeftTwoThirds, .snapWindowRightTwoThirds,
             .snapWindowTopLeftSixth, .snapWindowTopCenterSixth, .snapWindowTopRightSixth,
             .snapWindowBottomLeftSixth, .snapWindowBottomCenterSixth, .snapWindowBottomRightSixth,
             .moveWindowLeft, .moveWindowRight, .moveWindowUp, .moveWindowDown,
             .bringWindowToFront, .focusWindowLeft, .focusWindowRight, .focusWindowUp, .focusWindowDown, .maximizeWindowUnderCursor, .minimizeWindowUnderCursor, .closeWindowUnderCursor:
            break // Completed above; these actions must finish before the next step.

        // Mouse & Trackpad: all completed above, like the window actions.
        case .leftClick, .rightClick, .middleClick, .doubleLeftClick, .commandLeftClick,
             .moveMouseToPosition, .saveMousePosition, .restoreMousePosition,
             .startDrag, .stopDrag, .scrollUp, .scrollDown, .scrollLeft, .scrollRight:
            break

        // Keyboard
        case .sendKeyStroke:
            if let keyCode = action.parameters.shortcutKeyCode {
                let flags = NSEvent.ModifierFlags(rawValue: action.parameters.shortcutModifiers ?? 0)
                result = sendKeyStroke(keyCode: keyCode, flags: flags)
            } else { result = false }
        case .typeText, .activateApplication:
            break // Completed asynchronously above.

        // Application Control
        case .launchApplication:
            break // Completed above (activate/launch report their own result).
        case .quitApplication, .hideApplication, .toggleApplication:
            break // Dispatched above (controlApplication reports its own result).
        case .forceQuitApplication:
            result = forceQuit(bundleID: action.parameters.applicationName)

        // System Actions
        case .sleepComputer:
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            task.arguments = ["sleepnow"]
            do { try task.run() } catch {
                GestureLog.shared.logFromAnyThread("Sleep: \(error.localizedDescription)", level: .error)
                result = false
            }
        case .toggleKeepAwake:
            // Imported JSON/MCP values can be fractional or absurd; clamp to
            // the same 1...1440 range the form offers.
            let minutes = action.parameters.keepAwakeMinutes.flatMap { $0.isFinite ? Int(min(max($0, 1), 1440)) : nil }
            let keepDisplay = action.parameters.keepDisplayOn ?? false
            // 7.27: assumeIsolated trapped when a later step of a sequence ran
            // this off the main thread; off main it hops there instead.
            if Thread.isMainThread {
                result = MainActor.assumeIsolated {
                    KeepAwakeService.shared.toggle(minutes: minutes, keepDisplay: keepDisplay)
                }
            } else {
                onMain { _ = KeepAwakeService.shared.toggle(minutes: minutes, keepDisplay: keepDisplay) }
            }
        case .showWindowSwitcher, .setAppVolume, .toggleAppMute, .setAppAudioOutput, .toggleMuteAllApps, .muteFrontAppAudio:
            break // Handled above with completion reporting (Codex F21: copies here never ran).
        case .showAudioMixer:
            onMain { AppAudioMixerService.shared.showPanel() } // 7.27: was assumeIsolated from any thread
        case .lockScreen:
            // 7.27: resolved once (each lock opened the framework again and never closed it).
            if let lock = lockScreenFunction {
                lock()
                return
            }
            result = SyntheticInput.key(12, flags: [.maskControl, .maskCommand])
        case .toggleDarkMode:
            break // Completed asynchronously above with the script's result.
        case .toggleDoNotDisturb:
            break
        case .volumeUp, .volumeDown:
            break // Absolute percentage-point adjustment completed above.
        case .muteVolume:
            break // Completed above with the output device's mute result.
        case .brightnessUp:
            result = sendMediaKey(keyCode: NX_KEYTYPE_BRIGHTNESS_UP)
        case .brightnessDown:
            result = sendMediaKey(keyCode: NX_KEYTYPE_BRIGHTNESS_DOWN)

        // Scripts and Open URL finish above, with completion reporting.
        case .runAppleScript, .runShellScript, .openURL:
            break

        // Media Controls
        case .playPause:
            result = sendMediaKey(keyCode: NX_KEYTYPE_PLAY)
        case .nextTrack:
            result = sendMediaKey(keyCode: NX_KEYTYPE_NEXT)
        case .previousTrack:
            result = sendMediaKey(keyCode: NX_KEYTYPE_PREVIOUS)

        // Capture actions above complete only after their output is ready.
        case .captureArea, .captureFullscreen, .captureWindow, .captureWindowUnderCursor,
             .capturePreviousArea, .captureScrolling, .captureText, .captureTextWithLineBreaks,
             .captureTextWithoutLineBreaks, .captureTextPreviousArea, .captureAllDisplays, .captureSelfTimer, .ocrLastCapture,
             .copyLastCapture, .saveLastCapture, .pinLastCapture:
            break
        case .recordScreen:
            break // Completed on the main actor above.
        case .annotateLastCapture:
            onMain { AnnotationEditorController.shared.openMostRecent() }
        case .openCaptureHistory:
            onMain { CaptureShelfController.shared.toggle() }
        case .unpinAllCaptures:
            onMain { PinnedScreenshotController.shared.unpinAll() }
        case .showClipboardHistory:
            onMain { ClipboardPanelController.shared.toggle() }
        case .showPasteStack:
            onMain { ClipboardPanelController.shared.showStack() }
        case .pasteNextClipboardItem:
            onMain { ClipboardPanelController.shared.pasteNext() }
        case .toggleClipboardRecording:
            onMain { ClipboardStore.shared.paused.toggle() }
        case .toggleCaptureOverlay:
            onMain { CaptureSettings.overlayEnabled.toggle() }
        default:
            // 1.1.4 actions are dispatched above (ExtendedActions, WindowManager,
            // ControlFlowActions, runner) and return there. 8.10 (analysis
            // report P2-1): one that reaches here has no handler, which is a
            // failure, not a silent success.
            GestureLog.shared.logFromAnyThread("No handler for \(action.actionType.rawValue)", level: .error)
            result = false
        }
    }

    /// Quit / Hide / Toggle / Force Quit by bundle identifier, app name or
    /// path — the parameter used to be matched as a bundle ID only, so
    /// "Safari" silently did nothing.
    private static func controlApplication(_ type: ActionType, identifier: String?, completion: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            guard let raw = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { completion(false); return }
            let name = (raw as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            let apps = NSWorkspace.shared.runningApplications.filter {
                $0.bundleIdentifier == raw || $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame
                    || $0.bundleURL?.path == raw
            }
            switch type {
            case .quitApplication: apps.forEach { $0.askToQuit() }; completion(!apps.isEmpty)
            case .hideApplication: apps.forEach { $0.hide() }; completion(!apps.isEmpty)
            default:
                if let app = apps.first {
                    if app.isHidden || !app.isActive { app.unhide(); app.activate() } else { app.hide() }
                    completion(true)
                } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: raw)
                            ?? (raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : nil)
                            ?? applicationURL(named: name) {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, error in
                        if let error { GestureLog.shared.logFromAnyThread("Could not open \(name): \(error.localizedDescription)", level: .error) }
                        completion(app != nil)
                    }
                } else {
                    completion(false)
                }
            }
        }
    }

    private typealias LockScreenFunction = @convention(c) () -> Void
    private static let lockScreenFunction: LockScreenFunction? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let symbol = dlsym(lib, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: LockScreenFunction.self)
    }()

    /// Runs `work` on the main actor from whatever thread the executor is on.
    ///
    /// The capture path is main-actor isolated, but actions can be dispatched
    /// from an event tap thread, so every capture case hops rather than assuming.
    private static func onMain(_ work: @escaping @MainActor () -> Void) { AOMMain.now(work) }

    // MARK: - Key Stroke Sending (tries multiple strategies)

    // MARK: - Mouse & Trackpad

    static let mouseActionTypes: Set<ActionType> = [
        .leftClick, .rightClick, .middleClick, .doubleLeftClick, .commandLeftClick,
        .moveMouseToPosition, .saveMousePosition, .restoreMousePosition,
        .startDrag, .stopDrag, .scrollUp, .scrollDown, .scrollLeft, .scrollRight]

    /// Synthesises pointer events at the session tap, the same source the
    /// keyboard path uses. Coordinates are normalized to the visible frame of
    /// the pointer's display so a saved position survives a resolution change.
    private static func performMouseAction(_ action: TriggerAction, completion: @escaping (Bool) -> Void) {
        let source = CGEventSource(stateID: .hidSystemState)
        let type = action.actionType
        let point = CGEvent(source: nil)?.location ?? .zero

        func post(_ event: CGEvent?) -> Bool {
            guard let event else { return false }
            return SyntheticInput.post(event)
        }
        func click(_ button: CGMouseButton, count: Int64, flags: CGEventFlags = []) {
            let down = CGEvent(mouseEventSource: source, mouseType: button == .right ? .rightMouseDown : (button == .center ? .otherMouseDown : .leftMouseDown),
                               mouseCursorPosition: point, mouseButton: button)
            let up = CGEvent(mouseEventSource: source, mouseType: button == .right ? .rightMouseUp : (button == .center ? .otherMouseUp : .leftMouseUp),
                             mouseCursorPosition: point, mouseButton: button)
            if !flags.isEmpty { down?.flags = flags; up?.flags = flags }
            // Each press carries its own click number (1, then 2…), the way
            // real hardware reports a double click.
            var ok = true
            for number in 1...max(1, count) where count > 1 || number == 1 {
                down?.setIntegerValueField(.mouseEventClickState, value: number)
                up?.setIntegerValueField(.mouseEventClickState, value: number)
                // Both halves are always posted: `&&` would skip the release
                // after a false reading and leave the button held.
                let pressed = post(down), released = post(up)
                ok = pressed && released && ok
            }
            completion(ok)
        }

        switch type {
        case .leftClick: click(.left, count: 1)
        case .doubleLeftClick: click(.left, count: 2)
        case .rightClick: click(.right, count: 1)
        case .middleClick: click(.center, count: 1)
        case .commandLeftClick: click(.left, count: 1, flags: .maskCommand)
        case .moveMouseToPosition:
            guard let x = action.parameters.mouseX, let y = action.parameters.mouseY,
                  x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else {
                completion(false); return
            }
            // 7.25: a recorded click names its window or display; otherwise
            // the display under the pointer.
            let visible = (action.parameters.mouseRelativeToWindow == true ? MacroGeometry.frontWindowFrame() : nil)
                ?? action.parameters.mouseDisplayID.flatMap { MacroGeometry.visibleFrame(display: $0) }
                ?? pointerVisibleFrame(at: point)
            // y is measured from the top so it reads like the snap zones.
            let target = globalPoint(normalized: CGPoint(x: x, y: y), in: visible)
            let move = CGEvent(mouseEventSource: source, mouseType: ClickPlan.moveNow,
                               mouseCursorPosition: target, mouseButton: .left)
            completion(post(move))
        case .saveMousePosition:
            guard let normalized = normalizedPoint(point, in: pointerVisibleFrame(at: point)) else {
                completion(false); return
            }
            savedMousePosition = normalized
            completion(true)
        case .restoreMousePosition:
            guard let saved = savedMousePosition else { completion(false); return }
            let target = globalPoint(normalized: saved, in: pointerVisibleFrame(at: point))
            completion(post(CGEvent(mouseEventSource: source, mouseType: ClickPlan.moveNow,
                                    mouseCursorPosition: target, mouseButton: .left)))
        case .startDrag, .stopDrag:
            let dragging = type == .startDrag
            dragIsHeld = dragging
            completion(post(CGEvent(mouseEventSource: source, mouseType: dragging ? .leftMouseDown : .leftMouseUp,
                                    mouseCursorPosition: point, mouseButton: .left)))
        case .scrollUp, .scrollDown, .scrollLeft, .scrollRight:
            let amount = action.parameters.scrollAmount ?? 3
            guard amount != 0 else { completion(false); return }
            let step = Int32(amount)
            let vertical: Int32 = type == .scrollUp ? step : (type == .scrollDown ? -step : 0)
            // Left is the positive way, as up is (ScrollPlan).
            let horizontal: Int32 = type == .scrollLeft ? step : (type == .scrollRight ? -step : 0)
            completion(post(CGEvent(scrollWheelEvent2Source: source, units: .line,
                                    wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0)))
        default:
            completion(false)
        }
    }

    /// Normalized to the pointer display's visible frame; nil until saved.
    private static var savedMousePosition: CGPoint?

    /// Quartz pointer coordinates must be matched against converted screen frames.
    private static func pointerVisibleFrame(at point: CGPoint) -> CGRect {
        PointerGeometry.visibleFrame(at: point, screens: WindowManager.shared.screens())
    }

    /// Converts a normalized position (y from the top, as the snap zones use)
    /// into the CG coordinate the event system expects.
    private static func globalPoint(normalized: CGPoint, in visible: CGRect) -> CGPoint {
        CGPoint(x: visible.minX + visible.width * normalized.x,
                y: visible.minY + visible.height * normalized.y)
    }

    /// Inverse of `globalPoint`. Both screens are required: the display the
    /// point is on decides the frame, so a cursor parked on the built-in
    /// display is normalized against the built-in display's visible area.
    private static func normalizedPoint(_ point: CGPoint, in visible: CGRect) -> CGPoint? {
        guard visible.width > 0, visible.height > 0 else { return nil }
        return CGPoint(x: (point.x - visible.minX) / visible.width,
                       y: (point.y - visible.minY) / visible.height)
    }

    /// Debug-level only: these lines describe what the user triggers.
    nonisolated static let log = AOMApp.log("actions")
    private static let navigationMenuQueue = DispatchQueue(label: "com.kyw.allofmacos.navigation-menu", qos: .userInitiated)

    /// Back/Forward (⌘[ / ⌘]). 7.46: no longer refused while Secure Event
    /// Input is on. That switch is global — a password field in any app,
    /// Terminal's Secure Keyboard Entry, a Korean banking keyboard guard — so
    /// the mouse's Back ran, logged, and did nothing, while the same keys
    /// from the keyboard worked. Posted keys reach the front app under Secure
    /// Input (see Type Text); ⌘[ types nothing into a password field.
    private static func sendNavigationShortcut(keyCode: UInt16, flags: NSEvent.ModifierFlags, underPointer: Bool = false,
                                               isCancelled: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        onMain {
            guard !isCancelled() else { completion(false); return }
            guard underPointer else {
                sendNavigationToFront(keyCode: keyCode, flags: flags, isCancelled: isCancelled, completion: completion); return
            }
            // 7.46: a mouse's Back acts on the window under the pointer, as the
            // side button of a mouse does in a browser — not on the app that
            // happened to be in front (the chat window beside the browser, a
            // pinned KakaoTalk the cursor crossed).
            guard let point = CGEvent(source: nil)?.location,
                  let owner = PointerNavigationTarget.owner(at: point) else { completion(false); return }
            navigationMenuQueue.async {
                let target = PointerNavigationTarget.resolve(at: point, expected: owner)
                DispatchQueue.main.async {
                    guard !isCancelled(), let target else { completion(false); return }
                    PointerNavigationTarget.bringForward(target) { ready in
                        DispatchQueue.main.async {
                            guard ready, !isCancelled() else { completion(false); return }
                            sendPointerNavigation(to: target, keyCode: keyCode, flags: flags,
                                                  isCancelled: isCancelled, completion: completion)
                        }
                    }
                }
            }
        }
    }

    /// Keep the resolved window across the menu lookup. A menu may take time to
    /// enumerate; if focus changed, neither a menu action nor a fallback key is safe.
    private static func sendPointerNavigation(to target: PointerNavigationTarget, keyCode: UInt16,
                                              flags: NSEvent.ModifierFlags, isCancelled: @escaping () -> Bool,
                                              completion: @escaping (Bool) -> Void) {
        navigationMenuQueue.async {
            var lostFocus = false
            let pressed = ShortcutMenuPress.pressIfTyping(keyCode: keyCode, flags: flags, expectedPID: target.pid) {
                if !target.isFocused() { lostFocus = true }
                return !lostFocus
            }
            let cancelledByFocus = lostFocus
            DispatchQueue.main.async {
                if pressed { completion(true); return }
                guard !cancelledByFocus, !isCancelled() else { completion(false); return }
                navigationMenuQueue.async {
                    let sent = target.isFocused() && sendViaCGEvent(keyCode: keyCode, flags: flags,
                                                                  tapPoint: .cgSessionEventTap,
                                                                  label: "pointer-navigation", pid: target.pid)
                    DispatchQueue.main.async { completion(sent) }
                }
            }
        }
    }

    /// The front app's menu command when a text field has the focus (7.11),
    /// otherwise the keys.
    private static func sendNavigationToFront(keyCode: UInt16, flags: NSEvent.ModifierFlags,
                                              isCancelled: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        guard NSApp.keyWindow == nil, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            completion(sendViaCGEvent(keyCode: keyCode, flags: flags, tapPoint: .cgSessionEventTap, label: "navigation")); return
        }
        navigationMenuQueue.async {
            let pressed = ShortcutMenuPress.pressIfTyping(keyCode: keyCode, flags: flags, expectedPID: pid)
            DispatchQueue.main.async {
                if pressed { completion(true); return }
                guard !isCancelled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                    completion(false); return
                }
                completion(sendViaCGEvent(keyCode: keyCode, flags: flags, tapPoint: .cgSessionEventTap, label: "navigation"))
            }
        }
    }

    @discardableResult
    private static func sendKeyStroke(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        GestureLog.shared.logFromAnyThread("sendKeyStroke keyCode=\(keyCode) mods=\(flags.rawValue)", level: .action)
        // 7.11: a text field in the front app would take a ⌘ shortcut such as
        // ⌘[ (Back) for itself; its menu command is chosen instead when it has
        // one. AOM's own windows (the launcher) get the keys as before.
        let aomHasKeyboard: Bool = Thread.isMainThread
            ? MainActor.assumeIsolated { NSApp.keyWindow != nil }
            : AOMKeyWindowState.hasKeyWindow // 7.27: no main.sync from an action thread
        if !aomHasKeyboard, ShortcutMenuPress.pressIfTyping(keyCode: keyCode, flags: flags) { return true }

        return sendViaCGEvent(keyCode: keyCode, flags: flags, tapPoint: .cgSessionEventTap, label: "cgSessionEventTap")
    }

    @discardableResult
    private static func sendViaCGEvent(keyCode: UInt16, flags: NSEvent.ModifierFlags, tapPoint: CGEventTapLocation, label: String,
                                       pid: pid_t? = nil) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            GestureLog.shared.logFromAnyThread("CGEvent[\(label)] creation failed", level: .error)
            return false
        }

        var cgFlags = CGEventFlags()
        if flags.contains(.command) { cgFlags.insert(.maskCommand) }
        if flags.contains(.option) { cgFlags.insert(.maskAlternate) }
        if flags.contains(.shift) { cgFlags.insert(.maskShift) }
        if flags.contains(.control) { cgFlags.insert(.maskControl) }
        if flags.contains(.function) { cgFlags.insert(.maskSecondaryFn) }

        // Add fn flag for function keys (F1-F15) — required on Mac laptops
        if functionKeyCodes.contains(keyCode) {
            cgFlags.insert(.maskSecondaryFn)
        }

        keyDown.flags = cgFlags
        keyUp.flags = cgFlags

        // Tag events so our own CGEventTap in KeyboardMonitor skips them
        let selfTag = SyntheticInput.selfTag // "AOM"
        keyDown.setIntegerValueField(.eventSourceUserData, value: selfTag)
        keyUp.setIntegerValueField(.eventSourceUserData, value: selfTag)

        // Do not steal focus from AOM; CGEvent targets the real active app.
        // Generated events retain the AOM tag above to prevent recursive triggers.
        if let pid {
            keyDown.postToPid(pid)
            keyUp.postToPid(pid)
        } else {
            keyDown.post(tap: tapPoint)
            // Posting order is preserved by the event queue; no UI-thread sleep.
            keyUp.post(tap: tapPoint)
        }
        // 7.40: was NSLog, which wrote every synthesized key code, its
        // modifiers and the app in front to the persistent system log.
        ActionExecutor.log.debug("CGEvent[\(label, privacy: .public)] posted keyCode=\(keyCode, privacy: .private) flags=\(cgFlags.rawValue, privacy: .private)")
        GestureLog.shared.logFromAnyThread("CGEvent[\(label)] posted keyCode=\(keyCode)", level: .fire)
        guard ActionPermissions.canPostEvents else {
            GestureLog.shared.logFromAnyThread(ActionPermissions.postEventsDenied, level: .error)
            return false
        }
        return true
    }

    private static let functionKeyCodes: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113]

    private static func keyCodeToCharacter(_ keyCode: UInt16) -> String? { keyCharacters[keyCode] }
    private static let keyCharacters: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
        8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
        16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p",
        37: "l", 38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "n", 46: "m", 47: ".", 49: " ",
    ]

    // MARK: - Other helpers

    /// The folders apps are installed in, for a lookup by name.
    static let applicationFolders: [URL] = [
        "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
    ].map { URL(fileURLWithPath: $0, isDirectory: true) }
        + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]

    /// An app by its name ("Safari" or "Safari.app"): the folders apps are
    /// installed in first, then Launch Services for one elsewhere. 3.4.0
    /// audit: Toggle Application looked a name up among the apps that open a
    /// folder (Finder, Terminal…), so an app given by name that was not
    /// running never launched.
    static func applicationURL(named name: String, in folders: [URL] = applicationFolders,
                               fileManager: FileManager = .default,
                               elsewhere: (String) -> URL? = launchServicesURL(named:)) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else { return nil }
        let file = trimmed.lowercased().hasSuffix(".app") ? trimmed : trimmed + ".app"
        var isFolder: ObjCBool = false
        return folders.lazy.map { $0.appendingPathComponent(file, isDirectory: true) }
            .first { fileManager.fileExists(atPath: $0.path, isDirectory: &isFolder) && isFolder.boolValue }
            ?? elsewhere(trimmed)
    }

    /// AppKit has no other lookup by name (deprecated in macOS 11 in favour
    /// of bundle identifiers, still answering on macOS 27); only reached for
    /// an app outside the standard folders.
    static func launchServicesURL(named name: String) -> URL? {
        NSWorkspace.shared.fullPath(forApplication: name).map { URL(fileURLWithPath: $0) }
    }

    private static func activateApplication(_ parameters: ActionParameters, completion: @escaping (Bool) -> Void) {
        let url = parameters.applicationPath.map { URL(fileURLWithPath: $0) }
            ?? parameters.applicationName.flatMap {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) ?? applicationURL(named: $0)
            }
        guard let url, let bundleID = Bundle(url: url)?.bundleIdentifier else {
            GestureLog.shared.logFromAnyThread("Application not found", level: .error); completion(false); return
        }
        func activate(_ app: NSRunningApplication) {
            app.unhide()
            // ignoringOtherApps has no effect since macOS 14 (deprecated).
            guard app.activate(options: [.activateAllWindows]) else { completion(false); return }
            func verify(_ left: Int) {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { completion(true) }
                else if left > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { verify(left - 1) } }
                else {
                    GestureLog.shared.logFromAnyThread("Application activation timed out", level: .error)
                    completion(false)
                }
            }
            verify(40)
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            // Activate existing windows without sending a reopen event.
            activate(app)
        } else {
            let config = NSWorkspace.OpenConfiguration(); config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
                DispatchQueue.main.async {
                    if let app { activate(app) }
                    else { GestureLog.shared.logFromAnyThread("Application launch failed: \(error?.localizedDescription ?? "unknown")", level: .error); completion(false) }
                }
            }
        }
    }

    private(set) static var activeTextTypingSessions = 0

    /// One key pair for a typed character (`AOMSyntheticKeys.textEvents`,
    /// which the Files dialog helper in AOMCore uses too).
    static func textEvents(_ units: [UInt16], keyCode: CGKeyCode = 0, shifted: Bool = false) -> (CGEvent, CGEvent)? {
        AOMSyntheticKeys.textEvents(units, keyCode: keyCode, shifted: shifted)
    }

    /// Public entry for the text-expansion engine: types the replacement of a
    /// matched abbreviation into the frontmost app. Same delivery rules as the
    /// Type Text action (lock screen, Secure Event Input, focus tracking).
    /// `app`: the one it is meant for; another one in front gets nothing.
    static func typeReplacementText(_ text: String, into app: NSRunningApplication? = nil, completion: ((Bool) -> Void)? = nil) {
        typeText(text, into: app, intervalMs: nil, isCancelled: { false }) { success in
            completion?(success)
        }
    }

    /// 8.18 (spec U05): reads the Keychain item off the main thread (macOS
    /// may ask for the login password after an update and block meanwhile),
    /// optionally after Touch ID, then types it like any Type Text. The value
    /// is never logged; a failure says only why.
    private static func typeKeychainItem(_ name: String, requiresAuth: Bool, intervalMs: Int?,
                                         isCancelled: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        guard let target = TypingTarget.current() else { completion(false); return }
        let read = {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = TypeTextSecrets.read(name)
                DispatchQueue.main.async {
                    switch result {
                    case .success(let value):
                        guard !isCancelled() else { completion(false); return }
                        MainActor.assumeIsolated {
                            target.whenBack { isBack in
                                guard isBack, !isCancelled() else {
                                    if !isBack {
                                        GestureHUD.shared.show(title: "Nothing Typed", detail: "The field it was meant for isn't in front any more")
                                    }
                                    completion(false)
                                    return
                                }
                                typeText(value, into: target.app, intervalMs: intervalMs, isCancelled: isCancelled, completion: completion)
                            }
                        }
                    case .failure(let failure):
                        GestureLog.shared.logFromAnyThread("Type Text skipped: \(failure.localizedDescription)", level: .error)
                        GestureHUD.shared.show(title: "Nothing Typed", detail: failure.localizedDescription)
                        completion(false)
                    }
                }
            }
        }
        guard requiresAuth else { read(); return }
        TypeTextAuth.confirm(reason: "type “\(name)”") { allowed in
            guard allowed else { completion(false); return }
            read()
        }
    }

    private static func typeText(_ text: String, into wanted: NSRunningApplication? = nil, intervalMs: Int?, isCancelled: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        // Input-source lookups and the session counter belong to the main thread;
        // trackpad and event-tap triggers arrive on their own threads.
        guard Thread.isMainThread else {
            DispatchQueue.main.async { typeText(text, into: wanted, intervalMs: intervalMs, isCancelled: isCancelled, completion: completion) }
            return
        }
        guard !text.isEmpty else { completion(true); return }
        // The lock screen owns keyboard focus while it is up: typed text, and a
        // stored password above all, would land in its password field.
        guard !ScreenLock.isLocked else {
            GestureLog.shared.logFromAnyThread("Type Text skipped: the screen is locked", level: .error)
            completion(false); return
        }
        guard AXIsProcessTrusted() else {
            GestureLog.shared.logFromAnyThread(ActionPermissions.postEventsDenied, level: .error)
            completion(false); return
        }
        guard let target = NSWorkspace.shared.frontmostApplication, !target.isTerminated,
              wanted == nil || wanted?.processIdentifier == target.processIdentifier else { completion(false); return }
        let shortcutFlags: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift, .maskControl]
        // Password fields, including the SecurityAgent authorization dialog,
        // accept posted keystrokes while Secure Event Input is on (verified on
        // macOS 27.2: every character lands, exactly). What they need is a clean
        // delivery: the shortcut's own modifiers released first, a private event
        // source so no modifier latches in the HID system state, and one session
        // that stops rather than retries if focus moves. Nothing touches the
        // pasteboard, so a password never reaches clipboard history or Handoff.
        let secureInput = IsSecureEventInputEnabled()
        let keyboardLayout = TextTypingKeyboardLayout()
        activeTextTypingSessions += 1
        let finish: (Bool) -> Void = { success in
            activeTextTypingSessions = max(0, activeTextTypingSessions - 1)
            if !success && secureInput {
                // Never log the payload; say only why delivery stopped.
                GestureLog.shared.logFromAnyThread("Typing into the password field stopped: release the shortcut keys and keep the field focused", level: .error)
            }
            completion(success)
        }
        let session = TextTypingSession(text: text, intervalMs: secureInput ? max(20, intervalMs ?? 20) : intervalMs, environment: .init(
            isCancelled: isCancelled,
            targetIsReady: {
                !target.isTerminated && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
                    && IsSecureEventInputEnabled() == secureInput && !ScreenLock.isLocked
            },
            // Only physical modifier state matters here. A suppressed shortcut key-up
            // can leave the combined session state stuck even after release.
            modifiersAreReleased: { CGEventSource.flagsState(.hidSystemState).intersection(shortcutFlags).isEmpty },
            now: { ProcessInfo.processInfo.systemUptime },
            send: { stroke in
                // Recheck focus immediately before global delivery. Never retry an
                // uncertain delivery: a retry can duplicate password characters.
                guard !isCancelled(), !target.isTerminated,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else { return false }
                let key = keyboardLayout.key(for: stroke.units)
                guard let (down, up) = textEvents(stroke.units, keyCode: key?.code ?? stroke.keyCode,
                                                 shifted: key?.shifted ?? stroke.shifted) else { return false }
                // Secure text controls need normal WindowServer keyboard routing;
                // posting directly to a PID skips that route. The Unicode payload
                // is authoritative (Hangul, emoji, symbols); the layout-matched
                // keycode serves receivers that read key codes.
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
                return true
            },
            schedule: { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) }), completion: finish)
        DispatchQueue.main.async { session.start() }
    }

    static func mediaKeyEvents(keyCode: Int32) -> [NSEvent] {
        [0xa00, 0xb00].compactMap { state in
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                               modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: Int(keyCode) << 16 | state, data2: -1)
        }
    }

    @discardableResult
    private static func sendMediaKey(keyCode: Int32) -> Bool {
        #if DEBUG
        // Test hosts can inspect both events without sending them to the desktop.
        guard !PresetManager.isRunningTests else { return false }
        #endif
        guard ActionPermissions.canPostEvents else {
            GestureLog.shared.logFromAnyThread(ActionPermissions.postEventsDenied, level: .error)
            return false
        }
        let events = mediaKeyEvents(keyCode: keyCode).compactMap(\.cgEvent)
        guard events.count == 2 else { return false }
        events.forEach { $0.post(tap: .cghidEventTap) }
        return true
    }

    private static func actionDetail(_ action: TriggerAction) -> String {
        let p = action.parameters
        switch action.actionType {
        case .sendKeyStroke:
            guard let keyCode = p.shortcutKeyCode else { return "" }
            var parts: [String] = []
            let mods = NSEvent.ModifierFlags(rawValue: p.shortcutModifiers ?? 0)
            if mods.contains(.command) { parts.append("⌘") }
            if mods.contains(.option) { parts.append("⌥") }
            if mods.contains(.shift) { parts.append("⇧") }
            if mods.contains(.control) { parts.append("⌃") }
            let key = keyCodeToCharacter(keyCode)?.uppercased() ?? "key\(keyCode)"
            parts.append(key)
            return " [\(parts.joined())]"
        case .typeText:
            if let item = p.keychainItem, !item.isEmpty { return " [Keychain item]" }
            if let text = p.text { return " [\(text.count) characters]" }
            return ""
        case .activateApplication, .launchApplication, .quitApplication, .forceQuitApplication, .hideApplication, .toggleApplication:
            return " [\(p.applicationName ?? p.applicationPath ?? "frontmost")]"
        case .runAppleScript, .runShellScript:
            if let s = p.scriptContent { return " [\(s.utf8.count) bytes]" }
            return ""
        case .openURL:
            // 8.10 (analysis report P3-2): scheme and host only. A token in a
            // path or query stayed in the log panel with the first 40 characters.
            if let u = p.url { return " [\(redactedURL(u))]" }
            return ""
        default:
            return ""
        }
    }
}

extension ActionExecutor {
    /// 8.10 (analysis report P3-2): what the action log keeps of a URL —
    /// its scheme and host, never its path, query, fragment or user info.
    nonisolated static func redactedURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), let scheme = components.scheme, !scheme.isEmpty else {
            return "URL"
        }
        guard let host = components.host, !host.isEmpty else { return scheme + ":" }
        let hasMore = !(components.path.isEmpty || components.path == "/") || components.query != nil || components.fragment != nil
        return scheme + "://" + host + (hasMore ? "/…" : "")
    }
}
