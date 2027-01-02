import AOMCore
import Foundation
import AppKit
import Carbon

/// Bounded, asynchronous ordered runner; delays never block the contact run loop.
final class ActionSequenceRunner {
    typealias Perform = (TriggerAction, @escaping (Bool) -> Void) -> Void
    private let perform: Perform
    private let matches: (TriggerAction) -> Bool
    private let branchMatches: (TriggerAction) -> Bool
    private var cancelled = false
    // Continue on Failure applies to failed steps, never to an older press
    // displaced by a newer one, even through enclosing groups or loops.
    private var superseded = false
    /// Set by Break Loop; the nearest Repeat N Times clears it and stops iterating.
    private var breakPending = false
    private var finish: ((Bool) -> Void)?
    /// 9.4 (U13): what became of each step, for the automation's history.
    var onStep: ((TriggerAction, AutomationRun.Outcome) -> Void)?
    private(set) var wasCancelled = false
    private var lastFailure = AutomationRun.Outcome.failed
    init(perform: @escaping Perform, matches: @escaping (TriggerAction) -> Bool = { _ in true },
         branchMatches: @escaping (TriggerAction) -> Bool = { _ in false }) {
        self.perform = perform; self.matches = matches; self.branchMatches = branchMatches
    }
    static func matches(_ action: TriggerAction, bundleID: String, windowTitle: String, system: SystemConditions? = nil) -> Bool {
        let app = action.parameters.onlyAppBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = action.parameters.windowTitleContains ?? ""
        let regex = action.parameters.windowTitleRegex ?? ""
        let regexMatches = regex.isEmpty || WorkflowBranchCondition.regexMatches(windowTitle, pattern: regex)
        return (app.isEmpty || app == bundleID) && (title.isEmpty || windowTitle.localizedCaseInsensitiveContains(title)) && regexMatches && SystemConditions.matches(action.parameters, snapshot: system)
    }
    private var delayedStep: (() -> Void)?
    private var delay: DispatchWorkItem?
    private var pendingDebounce: (id: UUID, token: UInt64)?

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        if let pendingDebounce {
            ActionFlowState.finishDebounce(pendingDebounce.id, token: pendingDebounce.token)
            self.pendingDebounce = nil
        }
        delay?.cancel()
        delay = nil
        delayedStep = nil
        wasCancelled = finish != nil
        complete(false)
    }
    private func complete(_ ok: Bool) { let callback = finish; finish = nil; callback?(ok) }
    /// `isChecked`: the caller looked for a problem in the steps already.
    func run(_ actions: [TriggerAction], isChecked: Bool = false, completion: @escaping (Bool) -> Void) {
        guard isChecked || ActionTree.problem(actions) == nil else { completion(false); return }
        finish = completion
        sequence(actions, index: 0) { [weak self] ok in self?.complete(ok) }
    }
    private func later(_ ms: Int, _ body: @escaping () -> Void) {
        guard !cancelled else { return }
        if ms == 0 { body(); return }
        delayedStep = body
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.cancelled else { return }
            let step = self.delayedStep
            self.delayedStep = nil
            self.delay = nil
            step?()
        }
        delay = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(ms) / 1000, execute: work)
    }
    /// `retries`: the group they are in is to be tried again.
    private func sequence(_ actions: [TriggerAction], index: Int, retries: Bool = false, completion: @escaping (Bool) -> Void) {
        guard !cancelled else { return }
        guard actions.indices.contains(index) else { completion(true); return }
        let action = actions[index]
        guard action.isEnabled else { sequence(actions, index: index + 1, retries: retries, completion: completion); return }
        later(action.parameters.delayBeforeMs ?? 0) {
            // Conditions are evaluated at execution time, after the requested delay.
            guard self.matches(action) else {
                self.onStep?(action, .noMatch)
                self.sequence(actions, index: index + 1, retries: retries, completion: completion)
                return
            }
            self.attempt(action, mayRetry: retries || action.parameters.retriesOnFailure == true) { ok in
                self.onStep?(action, ok ? .ran : self.outcome(ofFailed: action))
                guard !self.superseded, ok || action.parameters.continueOnFailure == true else { completion(false); return }
                // Break Loop skips the rest of every enclosing list up to its loop.
                if self.breakPending { completion(true); return }
                self.later(action.parameters.delayAfterMs ?? 0) {
                    self.sequence(actions, index: index + 1, retries: retries, completion: completion)
                }
            }
        }
    }
    /// Once more after two seconds, where the step says so. 9.6.2: of a group,
    /// the step in it that failed, and of a step that repeats, the turns that
    /// are left. All of it ran again: a window opened twice, and a toggle went
    /// the other way.
    private func attempt(_ action: TriggerAction, mayRetry: Bool, completion: @escaping (Bool) -> Void) {
        let isGroup = action.actionType.canContainChildren
        let turns = action.parameters.repeatCount ?? 1
        let check = mayRetry || turns > 1 ? inputDestination(action) : nil
        iteration(action, remaining: turns, retries: mayRetry && isGroup, check: check) { ok in
            guard !ok, mayRetry, !isGroup, self.outcome(ofFailed: action) != .stopped else { completion(ok); return }
            let left = self.turnsLeft
            self.later(ActionParameters.retryDelayMs) {
                guard check?() != false else { completion(false); return }
                self.iteration(action, remaining: left, check: check, completion: completion)
            }
        }
    }

    // Each invocation of Type Text or Paste otherwise captures a fresh app,
    // even when the preceding attempt failed because focus moved away.
    private func inputDestination(_ action: TriggerAction) -> (() -> Bool)? {
        guard action.actionType == .typeText || action.actionType == .pasteString else { return nil }
        let matches = self.matches
        if action.actionType == .typeText, action.parameters.keychainItem?.isEmpty == false {
            let target = TypingTarget.current()
            return { !ScreenLock.isLocked && matches(action) && target?.isSame == true }
        }
        let app = NSWorkspace.shared.frontmostApplication
        return { !ScreenLock.isLocked && matches(action) && app != nil && TypingTarget.isInFront(app) }
    }
    /// Of the step that failed last, that turn included.
    private var turnsLeft = 1

    /// A newer press took over, or the question was cancelled: that is no failure.
    /// A group failed as the step in it did.
    private func outcome(ofFailed action: TriggerAction) -> AutomationRun.Outcome {
        guard !action.actionType.canContainChildren else { return lastFailure }
        switch action.actionType {
        case .debounce: lastFailure = .stopped
        case .askForInput: lastFailure = action.parameters.variableName?.isEmpty == false ? .stopped : .failed
        default:
            let isBlind = ActionExecutor.onActionExecuted == nil && action.actionType.worksThroughAccessibility && !AXIsProcessTrusted()
            lastFailure = isBlind ? .noPermission : .failed
        }
        return lastFailure
    }

    private func iteration(_ action: TriggerAction, remaining: Int, retries: Bool = false,
                           check: (() -> Bool)? = nil, completion: @escaping (Bool) -> Void) {
        guard !cancelled else { return }
        var replied = false
        let done: (Bool) -> Void = { ok in
            guard !replied, !self.cancelled else { return }; replied = true
            guard ok else { self.turnsLeft = remaining; completion(false); return }
            guard remaining > 1, !self.breakPending else { completion(true); return }
            // Yield even for a zero interval to avoid deep synchronous recursion.
            DispatchQueue.main.async {
                self.later(action.parameters.repeatIntervalMs ?? 0) {
                    guard check?() != false else {
                        self.turnsLeft = remaining - 1
                        completion(false)
                        return
                    }
                    self.iteration(action, remaining: remaining - 1, retries: retries, check: check, completion: completion)
                }
            }
        }
        if action.actionType == .actionGroup {
            sequence(action.parameters.children ?? [], index: 0, retries: retries, completion: done)
        } else if action.actionType == .ifElse {
            let branch = branchMatches(action) ? action.parameters.children : action.parameters.elseChildren
            sequence(branch ?? [], index: 0, retries: retries, completion: done)
        } else if action.actionType == .wait {
            later(action.parameters.waitMs ?? 250) { done(true) }
        } else if action.actionType == .repeatLoop {
            loop(action.parameters.children ?? [], remaining: action.parameters.loopCount ?? 2, retries: retries, completion: done)
        } else if action.actionType == .breakLoop {
            ActionExecutor.onActionExecuted?(action)
            breakPending = true; done(true)
        } else if action.actionType == .cycleActions {
            // 9.3.1: a step that is off isn't a turn of its own, in which the
            // shortcut did nothing.
            let steps = (action.parameters.children ?? []).filter(\.isEnabled)
            guard !steps.isEmpty else { done(true); return }
            let step = ActionFlowState.nextCycleIndex(id: action.id, count: steps.count, resetAfter: action.parameters.cycleResetSeconds)
            sequence([steps[step]], index: 0, retries: retries, completion: done)
        } else if action.actionType == .toggleOnOff {
            let on = ActionFlowState.nextToggle(id: action.id)
            sequence((on ? action.parameters.children : action.parameters.elseChildren) ?? [], index: 0, retries: retries, completion: done)
        } else if action.actionType == .debounce {
            ActionExecutor.onActionExecuted?(action)
            // Only the newest run with this action's id continues; older ones stop.
            guard !cancelled else { return }
            let token = ActionFlowState.beginDebounce(action.id)
            pendingDebounce = (action.id, token)
            later(action.parameters.waitMs ?? 500) {
                self.pendingDebounce = nil
                self.superseded = !ActionFlowState.finishDebounce(action.id, token: token)
                done(!self.superseded)
            }
        } else {
            // 9.3.1: some steps answer from a thread of macOS's own (an app that
            // was opened). The steps after it, and the list of what is running,
            // which has no lock, belong to the main thread.
            perform(action) { ok in AOMMain.now { done(ok) } }
        }
    }
    /// Repeat N Times. Yields between passes so a long loop never recurses deeply
    /// or starves the main queue.
    private func loop(_ steps: [TriggerAction], remaining: Int, retries: Bool, completion: @escaping (Bool) -> Void) {
        guard !cancelled else { return }
        guard remaining > 0 else { completion(true); return }
        sequence(steps, index: 0, retries: retries) { [weak self] ok in
            guard let self, !self.cancelled else { return }
            guard ok else { completion(false); return }
            if self.breakPending { self.breakPending = false; completion(true); return }
            DispatchQueue.main.async { self.loop(steps, remaining: remaining - 1, retries: retries, completion: completion) }
        }
    }
}
