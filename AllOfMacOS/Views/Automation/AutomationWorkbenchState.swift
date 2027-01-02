import Foundation

/// Identity includes the preset. An imported preset can contain the same UUIDs.
struct AutomationEditorID: Hashable {
    let preset: UUID
    let trigger: UUID

    func latest(in preset: Preset) -> Trigger? {
        guard preset.id == self.preset else { return nil }
        return preset.triggers.first { $0.id == trigger }
    }

    /// Recording finishes asynchronously. Only append to the original preset
    /// and its live trigger, retaining any edits made while recording.
    func appendingRecording(_ steps: [TriggerAction], in preset: Preset) -> Trigger? {
        guard !steps.isEmpty, var target = latest(in: preset) else { return nil }
        target.actions.append(contentsOf: steps)
        guard ActionTree.problem(target.actions) == nil else { return nil }
        return target
    }
}

/// Keep the edited rule, its execution history and advanced options as
/// separate explicit workspaces. The choice belongs to the selected identity,
/// not a global filter or another preset's automation.
enum AutomationEditorArea: String, CaseIterable, Hashable {
    case workflow = "Workflow", runs = "Runs & History", options = "Options"

    var description: String {
        switch self {
        case .workflow: "Choose what starts this automation, where it applies, and what it does."
        case .runs: "Inspect recorded outcomes or stop a currently running invocation."
        case .options: "Configure execution policy, input-specific behavior, and other advanced settings."
        }
    }

    func visibleStep(_ inspected: UUID?) -> UUID? { self == .workflow ? inspected : nil }

    static func automaticState(enabled: Bool) -> String {
        enabled ? "Automatic trigger enabled. Scope and AOM's global state still apply."
                : "Automatic trigger off. You can still run the steps manually."
    }

    static let manualMeaning = "Run Steps Now performs actual actions in the current context. It is not a simulation."
}

struct AutomationEditorDraft {
    var area: AutomationEditorArea = .workflow
    var expandedSteps: Set<UUID> = []
    var showsInput = false
    var showsOptions = false
    var name: String?
    var restoreNameFocus = false
    var scrollAnchor: String?
    var inspectedStep: UUID?

    /// A single step is open from the start.
    static func opening(_ steps: [TriggerAction]) -> AutomationEditorDraft {
        guard steps.count == 1, let only = steps.first, only.parameters.children?.isEmpty != false,
              only.parameters.elseChildren?.isEmpty != false else { return AutomationEditorDraft() }
        return AutomationEditorDraft(expandedSteps: [only.id])
    }

    mutating func reconcileSteps(_ live: Set<UUID>) {
        expandedSteps.formIntersection(live)
        if let inspectedStep, !live.contains(inspectedStep) { self.inspectedStep = nil }
    }
}

/// Reorder siblings only; a drag cannot silently change a step's condition
/// by moving it across the THEN/OTHERWISE boundary. The destination row's
/// upper/lower half determines the edge, including after the final step.
enum AutomationStepOrder {
    static func move(_ actions: [TriggerAction], source: UUID, target: UUID, after: Bool) -> [TriggerAction]? {
        guard source != target else { return nil }
        var reordered = actions
        let found = ActionTree.edit(&reordered, id: source) { siblings, index in
            guard let destination = siblings.firstIndex(where: { $0.id == target }) else { return }
            let step = siblings.remove(at: index)
            let edge = destination - (index < destination ? 1 : 0) + (after ? 1 : 0)
            siblings.insert(step, at: edge)
        }
        guard found, reordered != actions else { return nil }
        return reordered
    }

    static func move(_ actions: [TriggerAction], source: UUID, offset: Int) -> [TriggerAction]? {
        var reordered = actions
        guard ActionTree.edit(&reordered, id: source, change: { siblings, index in
            let next = index + offset
            if siblings.indices.contains(next) { siblings.swapAt(index, next) }
        }), reordered != actions else { return nil }
        return reordered
    }
}
