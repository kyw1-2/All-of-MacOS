import AOMCore
import SwiftUI

/// One step of an automation as an opaque card: a row in the shared row
/// style (step number, icon tile, name over one line of detail, item
/// menu, disclosure chevron), and the step's options as groups inside the
/// same card when it is expanded.
struct ActionCardView: View {
    let action: TriggerAction
    let index: Int
    let depth: Int
    let isElse: Bool
    let isExpanded: Bool
    let trigger: Trigger
    @ObservedObject var keyboardMonitor: KeyboardMonitor
    let onRunStep: () -> Void
    /// Nil for the first step, and for one inside another.
    var onRunToHere: (() -> Void)?
    let onToggleExpand: () -> Void
    let onChangeAction: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void
    let onToggleEnable: () -> Void
    var onCopy: () -> Void = {}
    var onAddInside: () -> Void = {}
    var onAddElse: () -> Void = {}
    /// 7.36 (UX-08): the list of an If/Else this step is in, and its moves
    /// to the other list and out of the If.
    var branch: ActionTree.Branch? = nil
    var onMoveToOtherBranch: () -> Void = {}
    var onMoveOut: () -> Void = {}
    var isInspected = false
    var total: Int
    @State private var isPointed = false

    /// 9.4: a list of switches that are all on says nothing. One shows where
    /// the pointer or the choice is, and wherever a step is off.
    private var showsSwitch: Bool { !action.isEnabled || isPointed || optionsVisible }
    private var optionsVisible: Bool { isExpanded || isInspected }
    private var lists: (then: String, otherwise: String, container: String) { ActionTree.listNames(around: action.id, in: trigger.actions) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded && !action.isRetired {
                ActionConfigView(keyboardMonitor: keyboardMonitor, trigger: trigger, action: action, runStep: onRunStep)
            }
        }
        .background {
            if isInspected { AOMRowPlate(selected: true) }
        }
        .accessibilityAddTraits(.aomSelected(isInspected))
        // 7.67 (redesign P1): one list of steps, no box inside a box. A step
        // in an If or a group sits 20 pt in per level with a guide line for
        // each level; Then and Else are words, so no colour tells them apart.
        .padding(.leading, CGFloat(min(depth, 5)) * AOMSpace.x5)
        .overlay(alignment: .leading) {
            HStack(spacing: 0) {
                ForEach(0..<min(depth, 5), id: \.self) { _ in
                    AOMColor.hairline.frame(width: 1).frame(width: AOMSpace.x5)
                }
            }
            .accessibilityHidden(true)
        }
        .animation(AOMMotion.panel, value: isExpanded)
    }

    private var header: some View {
        HStack(spacing: AOMSpace.x2) {
            if action.isRetired {
                Text(index.formatted()).aomText(AOMFont.metric, AOMColor.textGuide)
                    .frame(minWidth: AOMIcon.row)
                Text(action.displayName).aomText(AOMFont.headline, AOMColor.textGuide)
                    .frame(minHeight: AOMSize.rowDetail)
                Spacer(minLength: 0)
            } else {
                Button(action: onToggleExpand) {
                    HStack(spacing: AOMSpace.x2) {
                        Text(index.formatted())
                            .aomText(AOMFont.metric, AOMColor.textGuide)
                            .frame(minWidth: AOMIcon.row)
                        AOMIconTile(action.actionType.iconName, tint: action.actionType.category.tint,
                                    size: AOMIcon.launcherTile, active: action.isEnabled)
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            if let branch {
                                Label(branch == .then ? lists.then : lists.otherwise,
                                      systemImage: branch == .then ? "arrow.turn.down.right" : "arrow.triangle.branch")
                                    .aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
                            } else if isElse {
                                Text("Else").font(AOMFont.callout.weight(.semibold))
                            }
                            Text(action.displayName)
                                .font(AOMFont.headline)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            if let detail = actionDetail, !detail.isEmpty {
                                Text(detail).font(AOMFont.callout)
                                    .foregroundStyle(AOMColor.textGuide)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .help(detail)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: optionsVisible ? "chevron.down" : "chevron.right")
                            .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                    }
                    .foregroundStyle(action.isEnabled ? AOMColor.text : AOMColor.textGuide)
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
                    .padding(.vertical, AOMSpace.x2)
                    .frame(minHeight: AOMSize.rowDetail)
                }
                .buttonStyle(AOMRowButtonStyle())
                .help(optionsVisible ? "Close step options" : "Edit this step")
                .accessibilityLabel("Step \(index) of \(total), \(spokenName)")
                .accessibilityValue(optionsVisible ? "Expanded" : "Collapsed")
                .accessibilityAction(named: action.isEnabled ? "Turn This Step Off" : "Turn This Step On", onToggleEnable)
                Toggle("Enabled", isOn: Binding(get: { action.isEnabled }, set: { _ in onToggleEnable() }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .help(action.isEnabled ? "Turn this step off" : "Turn this step on")
                    .accessibilityLabel("Step \(index) enabled")
                    .opacity(showsSwitch ? 1 : 0)
            }
            AOMIconMenu(label: "Options for \(action.displayName)", help: "Step options") { stepMenuItems }
        }
        .padding(.horizontal, AOMSpace.x2)
        .onHover { isPointed = $0 }
        .contextMenu { stepMenuItems }
    }

    private var spokenName: String {
        let prefix = branch.map { ($0 == .then ? lists.then : lists.otherwise) + ", " } ?? ""
        return prefix + action.displayName + (actionDetail.map { ", " + $0 } ?? "")
    }

    /// The step's commands: the options button and the card's right-click menu.
    @ViewBuilder private var stepMenuItems: some View {
        Button("Change Action…", action: onChangeAction)
        if !action.isRetired, let onRunToHere {
            Button("Run to Here", action: onRunToHere).disabled(!action.isEnabled)
                .help("Runs this step, and those before it that didn't run well the last time")
        }
        if action.actionType.canContainChildren {
            Button(action.actionType == .toggleOnOff ? "Add to On…" : (action.actionType == .ifElse ? "Add to Then…" : "Add Inside…"), action: onAddInside)
        }
        if action.actionType.canContainElseChildren {
            Button(action.actionType == .toggleOnOff ? "Add to Off…" : "Add to Else…", action: onAddElse)
        }
        Divider()
        // 9.3.1: dimmed where there is nothing to move past; they did nothing.
        Button("Move Up", action: onMoveUp)
            .disabled(AutomationStepOrder.move(trigger.actions, source: action.id, offset: -1) == nil)
        Button("Move Down", action: onMoveDown)
            .disabled(AutomationStepOrder.move(trigger.actions, source: action.id, offset: 1) == nil)
        if let branch {
            Button("Move to " + (branch == .then ? lists.otherwise : lists.then), action: onMoveToOtherBranch)
            Button("Move Out of the " + lists.container, action: onMoveOut)
        }
        Button("Copy", action: onCopy)
        Button("Duplicate", action: onDuplicate)
        if !action.isRetired { Button(action.isEnabled ? "Disable" : "Enable", action: onToggleEnable) }
        Divider()
        Button("Delete", role: .destructive, action: onDelete)
    }

    private var actionDetail: String? {
        switch action.actionType {
        case .actionGroup: return ClipboardPreviewCache.counted(action.parameters.children?.count ?? 0, "action")
        case .ifElse:
            let p = action.parameters
            if p.conditionKind == "appName", let app = p.conditionValue, !app.isEmpty,
               let op = WorkflowBranchCondition.operators.first(where: { $0.id == (p.conditionOperator ?? "equals") }) {
                return "Frontmost app " + op.title + " “" + app + "”"
            }
            return "Then \(p.children?.count ?? 0), Else \(p.elseChildren?.count ?? 0)"
        case .setVariable: return "\(action.parameters.variableName ?? "") = \(action.parameters.variableValue ?? "")"
        case .customSnapWindow: return "\(ActionSummary.whole((action.parameters.snapWidth ?? 0.5) * 100))% × \(ActionSummary.whole((action.parameters.snapHeight ?? 1) * 100))%"
        case .wait: return "\(action.parameters.waitMs ?? 250) ms"
        case .typeText:
            // 9.3.1: its text is empty then, and the row said "0 characters".
            if let item = action.parameters.keychainItem, !item.isEmpty { return "Keychain item “\(item)”" }
            return ClipboardPreviewCache.counted(action.parameters.text?.count ?? 0, "character")
        case .runAppleScript, .runShellScript: return ActionSummary.script(action.parameters)
        case .launchApplication, .quitApplication, .forceQuitApplication, .hideApplication, .toggleApplication:
            return action.parameters.applicationName
        case .openURL: return action.parameters.url
        case .captureArea: return "drag a region"
        case .captureFullscreen: return "pointer display"
        case .captureWindow: return "choose from list"
        case .captureWindowUnderCursor: return "window under pointer"
        case .capturePreviousArea: return CaptureSettings.lastArea.map { "\(Int($0.width)) × \(Int($0.height))" } ?? "no previous area"
        case .captureScrolling: return "stitch a scrolling region"
        case .captureAllDisplays: return "every display"
        case .captureText, .captureTextWithLineBreaks, .captureTextWithoutLineBreaks: return "OCR to clipboard"
        case .captureTextPreviousArea: return CaptureSettings.lastArea.map { "OCR \(Int($0.width)) × \(Int($0.height))" } ?? "no previous area"
        case .captureSelfTimer: return "\(action.parameters.selfTimerSeconds ?? 5) s delay"
        case .annotateLastCapture, .pinLastCapture, .copyLastCapture, .saveLastCapture,
             .ocrLastCapture, .openCaptureHistory, .unpinAllCaptures, .toggleCaptureOverlay:
            return CaptureHistory.shared.mostRecent?.displayName ?? "no capture yet"
        default: return ActionSummary.detail(action)
        }
    }
}
