import AOMCore
import AppKit
import Foundation
import SwiftUI

enum AOMAutomationLink: Equatable {
    case trigger(String), showMenu(String), editMenus, hideMenus
    static func parse(_ url: URL) -> Self? {
        guard url.scheme?.lowercased() == "aom",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else { return nil }
        let items = parts.queryItems ?? []
        let host = parts.host?.lowercased()
        switch host {
        case "trigger", "trigger_named", "show-menu":
            guard items.count == 1, let item = items.first,
                  item.name == "name" || (host == "trigger_named" && item.name == "trigger_name"),
                  let value = item.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, value.count <= 128 else { return nil }
            return host == "show-menu" ? .showMenu(value) : .trigger(value)
        case "edit-menus" where items.isEmpty: return .editMenus
        case "hide-menus" where items.isEmpty: return .hideMenus
        default: return nil
        }
    }
}

/// 7.6 (Codex SEC04): an aom://trigger link comes from another app or a web
/// page, so it runs a Named Trigger only with the user's say: Run Once,
/// Always Allow (remembered for that trigger, not its name), or Don't Run.
/// A trigger renamed to an allowed name isn't allowed; "Forget Link
/// Permissions" in the launcher makes every link ask again.
@MainActor
enum AOMLinkConsent {
    static let allowedKey = "AOMLinkAllowedTriggers.v1"

    enum Answer: Equatable { case once, always, no }

    static var allowed: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: allowedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: allowedKey) }
    }

    /// Pure: whether `id` may run without asking.
    static func mayRun(_ id: UUID, allowed: Set<String>) -> Bool { allowed.contains(id.uuidString) }

    /// A question already on screen: another link waits for no second dialog.
    private static var asking = false

    /// Runs the Named Trigger a link names, asking first unless allowed.
    static func run(_ name: String, ask: @MainActor (Trigger) -> Answer = askUser) {
        // 7.27: a link obeys AOM's switch and pause like any trigger.
        guard AutomationGate.isOn, !TriggerSuppression.shared.isPaused else {
            GestureHUD.shared.show(title: "Link Ignored", detail: "All of MacOS automation is off or paused.")
            return
        }
        let candidates = ActionExecutor.namedTriggerCandidates(name)
        guard candidates.count == 1, let trigger = candidates.first else {
            GestureHUD.shared.show(title: candidates.isEmpty ? "No Named Trigger" : "Two Named Triggers Match",
                                   detail: candidates.isEmpty ? "A link asked for “\(name)”." : "Rename one of the triggers called “\(name)”.")
            return
        }
        if !mayRun(trigger.id, allowed: allowed) {
            guard !asking else {
                GestureHUD.shared.show(title: "Link Ignored", detail: "Another link is waiting for your answer.")
                return
            }
            asking = true
            let answer = ask(trigger)
            asking = false
            // The modal loop can process a preset switch, edit or pause.
            // Neither the old steps nor a permanent grant should survive it.
            guard AutomationGate.isOn, !TriggerSuppression.shared.isPaused,
                  ActionExecutor.triggersByID[trigger.id] == trigger else { return }
            switch answer {
            case .no: return
            case .always: allowed.insert(trigger.id.uuidString)
            case .once: break
            }
        }
        // The trigger that was checked runs, not whatever has the name now (Gemini 7.6).
        ActionExecutor.executeActions(trigger.actions, triggerID: trigger.id)
    }

    static func askUser(_ trigger: Trigger) -> Answer {
        let alert = NSAlert()
        alert.messageText = "A link asks to run “\(trigger.name)”"
        // 7.27: what it would do, with scripts and destructive steps called out.
        var own: Set<String> = []
        if case .namedTrigger(let name) = trigger.input { own = [name.trimmingCharacters(in: .whitespacesAndNewlines)] }
        let steps = Self.steps(trigger.actions, seen: own) { name in
            let found = ActionExecutor.namedTriggerCandidates(name)
            return found.count == 1 ? found[0].actions : []
        }
        alert.informativeText = "aom:// links can come from other apps and web pages. Run it only if you opened this link yourself. Always Allow is remembered for this automation; Forget Link Permissions in the launcher undoes it.\n\n"
            + summary(steps)
        if !steps.isEmpty {
            let list = NSHostingView(rootView: AOMLinkedSteps(steps: steps))
            list.frame.size = list.fittingSize
            alert.accessoryView = list
        }
        // Return means Don't Run: a link that steals focus while you type can't run anything (Gemini 7.6).
        alert.addButton(withTitle: "Don't Run")
        alert.addButton(withTitle: "Run Once").keyEquivalent = ""
        alert.addButton(withTitle: "Always Allow").keyEquivalent = ""
        switch AOMOverlayActivation.runModal(alert) {
        case .alertSecondButtonReturn: return .once
        case .alertThirdButtonReturn: return .always
        default: return .no
        }
    }

    /// One step of a linked automation; a risky one runs a script or cannot
    /// be undone.
    struct Step: Equatable {
        let name: String
        let risky: Bool
    }

    /// Pure: every step it runs, nested ones too, in order. `named`: the steps
    /// of a Named Trigger that one of them runs (9.3.1: a script in there was
    /// behind the words "Run Named Trigger"), each of those listed once.
    static func steps(_ actions: [TriggerAction], seen: Set<String> = [], named: (String) -> [TriggerAction] = { _ in [] }) -> [Step] {
        actions.filter(\.isEnabled).flatMap { action -> [Step] in
            let p = action.parameters
            var inside = steps(p.children ?? [], seen: seen, named: named) + steps(p.elseChildren ?? [], seen: seen, named: named)
            if action.actionType == .triggerNamedTrigger, let raw = p.namedTriggerName {
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !seen.contains(name) { inside += steps(named(name), seen: seen.union([name]), named: named) }
            }
            return [Step(name: action.displayName, risky: riskyTypes.contains(action.actionType) || action.actionType.isDestructive)] + inside
        }
    }

    /// Pure: the sentence over the list of steps.
    static func summary(_ steps: [Step]) -> String {
        if steps.isEmpty { return "It has no enabled steps." }
        let risky = steps.filter(\.risky).count
        if risky == 0 { return "Steps:" }
        if risky == steps.count { return steps.count == 1 ? "Its step runs a script or cannot be undone:" : "All \(risky) steps run a script or cannot be undone:" }
        return "\(risky) of \(steps.count) steps \(risky == 1 ? "runs" : "run") a script or cannot be undone:"
    }

    /// A step and its number.
    struct Place: Identifiable, Equatable {
        let id: Int
        let step: Step
    }

    /// Pure: the steps there is room for, in the order they run. The risky
    /// ones have the first claim to it.
    static func shown(_ steps: [Step], limit: Int) -> [Place] {
        let all = steps.enumerated().map { Place(id: $0.offset + 1, step: $0.element) }
        let risky = all.filter(\.step.risky).prefix(limit)
        let others = all.filter { !$0.step.risky }.prefix(limit - risky.count)
        return (risky + others).sorted { $0.id < $1.id }
    }

    /// With what `isDestructive` names. 9.3.1: a Swift script and a Shortcut,
    /// which can hold a script, passed for ordinary steps.
    static let riskyTypes: Set<ActionType> = [.runShellScript, .runAppleScript, .runJavaScript, .runSwiftScript, .runAppleShortcut]

    private static var lastWindowLink = Date.distantPast
    static func allowsWindowLink(now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(lastWindowLink) >= 1 else { return false }
        lastWindowLink = now
        return true
    }

    static func forgetAll() {
        let count = allowed.count
        allowed = []
        GestureHUD.shared.show(title: "Link Permissions Forgotten",
                               detail: count == 0 ? "No automation was allowed from links." : "\(count) automation\(count == 1 ? "" : "s") will ask again when a link runs \(count == 1 ? "it" : "them").")
    }
}

/// The steps under the question, numbered as they run, the risky ones with a
/// warning. 9.2: those came first, which was no longer the order they run in.
private struct AOMLinkedSteps: View {
    let steps: [AOMLinkConsent.Step]
    private static let limit = 8

    var body: some View {
        let shown = AOMLinkConsent.shown(steps, limit: Self.limit)
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ForEach(shown) { place in
                HStack(spacing: AOMSpace.x1) {
                    Text("\(place.id).").monospacedDigit().foregroundStyle(AOMColor.textGuide)
                        .frame(minWidth: AOMIcon.row, alignment: .trailing)
                    if place.step.risky { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AOMColor.warningText) }
                    Text(place.step.name)
                        .foregroundStyle(place.step.risky ? AOMColor.warningText : AOMColor.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(place.id), \(place.step.risky ? "careful: " : "")\(place.step.name)")
            }
            if steps.count > shown.count { Text("And \(steps.count - shown.count) more").foregroundStyle(AOMColor.textGuide) }
        }
        .font(AOMFont.callout)
        .frame(width: 260, alignment: .leading)
    }
}
