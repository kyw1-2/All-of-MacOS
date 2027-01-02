import AOMCore
import AppKit
import Combine

extension Notification.Name {
    /// userInfo: "selector" (String), "enabled" (Bool). Observed by AppState,
    /// which owns the preset and therefore the only authority to flip a trigger.
    static let aomSetTriggerEnabled = Notification.Name("AOMActionSetTriggerEnabled")
}

/// In-memory state for the stateful control-flow actions. Keyed by the action's
/// own id, so a cycle or toggle keeps its place between runs of the same trigger
/// and a duplicated action starts fresh. Never persisted: a relaunch restarts it.
enum ActionFlowState {
    private static let lock = NSLock()
    private static var cycle: [UUID: (index: Int, at: TimeInterval)] = [:]
    private static var toggles: [UUID: Bool] = [:]
    private static var debounces: [UUID: UInt64] = [:]
    private static var counter: UInt64 = 0
    static var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// The step a Cycle Through Actions run should execute, and remember it.
    static func nextCycleIndex(id: UUID, count: Int, resetAfter: Double?) -> Int {
        guard count > 0 else { return 0 }
        lock.lock(); defer { lock.unlock() }
        let time = now()
        var next = 0
        if let last = cycle[id], last.index + 1 < count {
            let idle = time - last.at
            if let reset = resetAfter, reset > 0, idle > reset { next = 0 } else { next = last.index + 1 }
        }
        cycle[id] = (next, time)
        return next
    }

    /// True for the "on" list. The first run is "on".
    static func nextToggle(id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let next = !(toggles[id] ?? false)
        toggles[id] = next
        return next
    }

    static func beginDebounce(_ id: UUID) -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        counter += 1; debounces[id] = counter
        return counter
    }
    static func hasDebounce(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return debounces[id] != nil
    }

    @discardableResult
    static func finishDebounce(_ id: UUID, token: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard debounces[id] == token else { return false }
        debounces.removeValue(forKey: id)
        return true
    }
}

/// Finds triggers named by Enable / Disable Trigger.
enum TriggerSelector {
    /// A UUID matches exactly one trigger; any other text matches every trigger
    /// with that name (case-insensitive), or that input's display name.
    static func matches(_ selector: String, trigger: Trigger) -> Bool {
        let text = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if let id = UUID(uuidString: text) { return trigger.id == id }
        let custom = trigger.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.caseInsensitiveCompare(text) == .orderedSame
            || (custom.isEmpty && trigger.input.displayName.caseInsensitiveCompare(text) == .orderedSame)
    }

    static func request(selector: String, enabled: Bool) {
        let post = {
            NotificationCenter.default.post(name: .aomSetTriggerEnabled, object: nil,
                                            userInfo: ["selector": selector, "enabled": enabled])
        }
        if Thread.isMainThread { post() } else { DispatchQueue.main.async(execute: post) }
    }
}

/// Environment a Wait For… step reads, off the main thread. Replaced in tests.
struct WaitProbe {
    var isRunning: (String) -> Bool
    var frontmostBundleID: () -> String?
    var fileExists: (String) -> Bool
    var clipboardChangeCount: () -> Int
    var now: () -> TimeInterval
    /// "bundleID|title" of the focused window, for the window conditions; nil
    /// when the app in front doesn't answer.
    var focusedWindow: () -> String? = { nil }

    static let live = WaitProbe(
        isRunning: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
        frontmostBundleID: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        fileExists: { FileManager.default.fileExists(atPath: ($0 as NSString).expandingTildeInPath) },
        clipboardChangeCount: { NSPasteboard.general.changeCount },
        now: { ProcessInfo.processInfo.systemUptime },
        focusedWindow: { WaitProbe.readFocusedWindow() })

    private static func readFocusedWindow() -> String? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier, name = app.bundleIdentifier ?? "\(pid)"
        // AOM's own windows belong to the main thread.
        if pid == getpid() { return DispatchQueue.main.sync { "\(name)|\(NSApp.keyWindow?.title ?? "")" } }
        let element = AOMAX.app(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var window: CFTypeRef?, title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) != .cannotComplete else { return nil }
        if let window = AOMAX.cast(window) {
            AXUIElementSetMessagingTimeout(window, 0.25)
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) != .cannotComplete else { return nil }
        }
        return "\(name)|\(title as? String ?? "")"
    }
}

enum WaitFor {
    /// Conditions that need no target text.
    static let targetless: Set<String> = ["clipboardChange", "windowChange"]

    /// The conditions as the form offers them, and as a step's row says them.
    struct Choice: Identifiable { let id: String; let title: String }
    static let choices = [
        Choice(id: "appRunning", title: "An app is running"), Choice(id: "appFrontmost", title: "An app is frontmost"),
        Choice(id: "appQuit", title: "An app quits"), Choice(id: "fileExists", title: "A file or folder exists"),
        Choice(id: "fileGone", title: "A file or folder is gone"), Choice(id: "clipboardChange", title: "The clipboard changes"),
        Choice(id: "windowChange", title: "The focused window changes"),
        Choice(id: "windowTitleContains", title: "The focused window's title contains")]

    /// How things were when the wait began.
    struct Baseline {
        var clipboard = 0
        var window: String?
    }

    /// `window`: the focused one as just read, for the window conditions. One
    /// that didn't answer is no other window.
    static func isSatisfied(condition: String, target: String, since baseline: Baseline, window: String?, probe: WaitProbe) -> Bool {
        switch condition {
        case "appRunning": return probe.isRunning(target)
        case "appFrontmost": return probe.frontmostBundleID() == target
        case "appQuit": return !target.isEmpty && !probe.isRunning(target)
        case "fileExists": return !target.isEmpty && probe.fileExists(target)
        case "fileGone": return !target.isEmpty && !probe.fileExists(target)
        case "clipboardChange": return probe.clipboardChangeCount() != baseline.clipboard
        // BTT's "wait for focused window change": another window, or a new title.
        case "windowChange": return window != nil && baseline.window != nil && window != baseline.window
        case "windowTitleContains":
            guard let window, let bar = window.firstIndex(of: "|") else { return false }
            return window[window.index(after: bar)...].localizedCaseInsensitiveContains(target)
        default: return false
        }
    }

    /// Looks every `interval` seconds until the condition holds (true), the
    /// timeout passes (`continueOnTimeout`), or `isCancelled` says stop.
    /// Answers on the main thread.
    static func run(_ p: ActionParameters, probe: WaitProbe = .live, interval: TimeInterval = 0.25,
                    isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void) {
        let condition = p.waitCondition ?? "appRunning"
        let target = (p.waitTarget ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard ActionParameterValidation.waitConditions.contains(condition),
              targetless.contains(condition) || !target.isEmpty else { completion(false); return }
        AOMMain.now {
            Waiting(condition: condition, target: target, probe: probe, interval: interval,
                    deadline: probe.now() + Double(p.waitTimeoutMs ?? 30_000) / 1000,
                    goesOnAfterTimeout: p.waitContinueOnTimeout == true, isCancelled: isCancelled, completion: completion).begin()
        }
    }

    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.wait-for", qos: .userInitiated, attributes: .concurrent)

    /// One wait. 9.2 (re-review 13-8): it looked ten times a second on the main
    /// thread, at a set of all running apps or with two questions to the app
    /// in front that had no limit. It looks in the background, and macOS tells
    /// when an app starts, ends or comes to the front.
    @MainActor
    private final class Waiting {
        private let condition: String, target: String
        private let probe: WaitProbe
        private let interval: TimeInterval, deadline: TimeInterval
        private let goesOnAfterTimeout: Bool
        private let isCancelled: () -> Bool
        private let completion: (Bool) -> Void
        private var baseline = Baseline()
        private var news: AnyCancellable?
        private var timer: Timer?
        private var timeout: Timer?
        private var isLooking = false, looksAgain = false
        private var isOver = false

        init(condition: String, target: String, probe: WaitProbe, interval: TimeInterval, deadline: TimeInterval,
             goesOnAfterTimeout: Bool, isCancelled: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
            self.condition = condition
            self.target = target
            self.probe = probe
            self.interval = interval
            self.deadline = deadline
            self.goesOnAfterTimeout = goesOnAfterTimeout
            self.isCancelled = isCancelled
            self.completion = completion
        }

        func begin() {
            // A file probe on an unavailable volume can outlive the entire wait.
            // Keep the deadline on main, independent of the outstanding probe.
            // Zero means try once. Allow that first background check to return.
            let left = deadline - probe.now()
            let alarm = Timer(timeInterval: left > 0 ? left : 1, repeats: false) { _ in
                MainActor.assumeIsolated { self.end(!self.isCancelled() && self.goesOnAfterTimeout) }
            }
            timeout = alarm
            RunLoop.main.add(alarm, forMode: .common)
            switch condition {
            case "clipboardChange": baseline.clipboard = probe.clipboardChangeCount()
            case "appRunning", "appQuit": news = follow(NSWorkspace.shared.publisher(for: \.runningApplications).map { _ in }.eraseToAnyPublisher())
            case "appFrontmost": news = follow(NSWorkspace.shared.publisher(for: \.frontmostApplication).map { _ in }.eraseToAnyPublisher())
            default: break
            }
            look()
        }

        private func follow(_ changes: AnyPublisher<Void, Never>) -> AnyCancellable {
            changes.dropFirst().sink { [weak self] in AOMMain.now { self?.look() } }
        }

        private func look() {
            guard !isOver else { return }
            if isCancelled() { end(false); return }
            guard !isLooking else { looksAgain = true; return }
            isLooking = true
            timer?.invalidate()
            timer = nil
            let report: @MainActor @Sendable (Bool, String?) -> Void = { [weak self] in self?.saw($0, window: $1) }
            WaitFor.queue.async { [condition, target, probe, baseline] in
                let window = condition.hasPrefix("window") ? probe.focusedWindow() : nil
                let holds = WaitFor.isSatisfied(condition: condition, target: target, since: baseline, window: window, probe: probe)
                AOMMain.async { report(holds, window) }
            }
        }

        private func saw(_ holds: Bool, window: String?) {
            isLooking = false
            guard !isOver else { return }
            if baseline.window == nil { baseline.window = window }
            if isCancelled() { end(false); return }
            if holds { end(true); return }
            let left = deadline - probe.now()
            if left <= 0 { end(goesOnAfterTimeout); return }
            if looksAgain { looksAgain = false; look(); return }
            let next = Timer(timeInterval: min(interval, left), repeats: false) { _ in MainActor.assumeIsolated { self.look() } }
            next.tolerance = next.timeInterval / 5
            RunLoop.main.add(next, forMode: .common)
            timer = next
        }

        private func end(_ held: Bool) {
            guard !isOver else { return }
            isOver = true
            timeout?.invalidate()
            timeout = nil
            news = nil
            timer?.invalidate()
            timer = nil
            completion(held)
        }
    }
}

/// Source of the text for Ask For Input. The default shows an NSAlert; tests
/// inject a provider so nothing is ever presented.
enum AskForInput {
    static var provider: ((_ prompt: String, _ initial: String, _ answer: @escaping (String?) -> Void) -> Void)?

    static func ask(prompt: String, initial: String, answer: @escaping (String?) -> Void) {
        if let provider { provider(prompt, initial, answer); return }
        let show = {
            let alert = NSAlert()
            alert.messageText = prompt.isEmpty ? "Enter a value" : prompt
            // 7.42 (U-08): the automation goes on with the value.
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.stringValue = initial
            field.setAccessibilityLabel(alert.messageText)
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            answer(AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn ? field.stringValue : nil)
        }
        if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
    }
}

/// Leaf control-flow actions: they have no nested steps, so the sequence runner
/// calls them like any other action. Container actions (Repeat, Cycle, Toggle,
/// Debounce, Break) live in `ActionSequenceRunner` because they own steps.
enum ControlFlowActions {
    static let handled: Set<ActionType> = [
        .increaseVariable, .decreaseVariable, .askForInput, .stopAllSequences,
        .enableTrigger, .disableTrigger, .waitFor, .disableTriggersForSeconds, .resumeTriggers]
    static func handles(_ type: ActionType) -> Bool { handled.contains(type) }

    /// Formats a variable so whole numbers stay whole ("3", not "3.0").
    static func format(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }

    /// Adds `delta` to a numeric variable; a missing or non-numeric value counts as 0.
    @discardableResult
    static func adjust(variable name: String, by delta: Double) -> Bool {
        guard delta.isFinite else { return false }
        let current = WorkflowVariables.value(name).flatMap { WorkflowVariables.number($0) } ?? 0
        let next = current + delta
        guard next.isFinite else { return false }
        return WorkflowVariables.set(name, value: format(next))
    }

    /// `testing` is true when an `onActionExecuted` hook is installed: the action is
    /// reported to the hook and any effect outside this process's memory is skipped.
    static func perform(_ action: TriggerAction, testing: Bool, isCancelled: @escaping () -> Bool,
                        completion: @escaping (Bool) -> Void) {
        let p = action.parameters
        let report = { ActionExecutor.onActionExecuted?(action) }
        switch action.actionType {
        case .increaseVariable, .decreaseVariable:
            let step = p.variableStep ?? 1
            let ok = adjust(variable: p.variableName ?? "", by: action.actionType == .increaseVariable ? step : -step)
            if ok { report() }
            completion(ok)
        case .askForInput:
            guard !isCancelled() else { completion(false); return }
            if testing && AskForInput.provider == nil { report(); completion(true); return }
            let name = p.variableName ?? ""
            guard !name.isEmpty else { completion(false); return }
            // 9.3.1: the default text takes the values of the steps before it.
            var answered = false
            AskForInput.ask(prompt: p.inputPrompt ?? "", initial: WorkflowVariables.interpolate(p.variableValue ?? "")) { value in
                // A restart can stop this run while the alert's nested event
                // loop is still open. Its eventual answer belongs to that run.
                guard !answered else { return }
                answered = true
                guard !isCancelled() else { completion(false); return }
                guard let value else { GestureLog.shared.logFromAnyThread("Ask For Input cancelled", level: .action); completion(false); return }
                let ok = WorkflowVariables.set(name, value: value)
                if ok { report() }
                completion(ok)
            }
        case .stopAllSequences:
            report()
            if !testing { ActionExecutor.cancelAllSequences() }
            completion(true)
        case .enableTrigger, .disableTrigger:
            let selector = (p.triggerSelector ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !selector.isEmpty else { completion(false); return }
            report()
            if !testing { TriggerSelector.request(selector: selector, enabled: action.actionType == .enableTrigger) }
            completion(true)
        case .disableTriggersForSeconds:
            report()
            if !testing {
                let seconds = p.pauseSeconds ?? 5
                DispatchQueue.main.async { TriggerSuppression.shared.pause(for: seconds) }
            }
            completion(true)
        case .resumeTriggers:
            report()
            if !testing { DispatchQueue.main.async { TriggerSuppression.shared.resume() } }
            completion(true)
        case .waitFor:
            if testing { report(); completion(true); return }
            WaitFor.run(p, isCancelled: isCancelled, completion: completion)
        default: completion(false)
        }
    }
}
