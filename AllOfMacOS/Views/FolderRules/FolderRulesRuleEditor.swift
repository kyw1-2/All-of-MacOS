import AOMCore
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Task boundaries: a draft, a folder inspection, and the existing file
/// test/history inspector. Editing and matching are not executable actions.
enum FolderRuleEditorArea: String, Hashable, CaseIterable {
    case rule = "Rule & Settings", matches = "Preview Matches"

    static func initial(incomplete: Bool, newRule: Bool, prefersEdit: Bool, readOnly: Bool) -> Self {
        readOnly ? .matches : (incomplete || newRule || prefersEdit ? .rule : .matches)
    }

    static func previewSelection(picked: Int, ready: Int) -> String {
        picked > 0 ? "\(picked) selected. Review only those eligible files; nothing changes until you confirm."
                   : "No files selected. Review all \(ready) matching files before confirming changes."
    }
}

/// The rule editor: rows that read like sentences ("If all of the following
/// are true · Kind is Screenshot", then "Move to Folder ~/Pictures ·
/// Screenshots/{year}-{month}"), the rule's switch in its header, and the
/// preview in place before it turns on.
struct FolderRulesRuleEditor: View {
    @ObservedObject var model: FolderRulesPageModel
    @ObservedObject var engine: FolderRulesEngine
    let inspectorOpen: Bool
    let toggleInspector: () -> Void
    /// 7.36 (spec §09): the conditions, actions and options open under Edit
    /// Rule; a rule that can't run yet keeps them open.
    @AppStorage("AOMFolderRulesEditorOpen") private var editorOpen = false
    @State private var area = FolderRuleEditorArea.matches

    var body: some View {
        if let rule = model.draft {
            AOMPage(maxWidth: AOMSize.readableWidth) {
                AOMPageHeader(rule.name.isEmpty ? "Untitled rule" : rule.name, subtitle: subtitle(rule), status: status(rule), identity: false) {
                    Toggle("Automatic Rule", isOn: Binding(get: { savedEnabled(rule) }, set: { model.setEnabled($0) }))
                        .toggleStyle(.switch)
                        .help(savedEnabled(rule) ? "Turns this rule off" : "Shows what the rule would do, then turns it on")
                        .accessibilityLabel(rule.name.isEmpty ? "Automatic rule" : "Automatic rule: " + rule.name)
                        .accessibilityHint(savedEnabled(rule) ? "Turns this rule off" : "Review matching items before turning this rule on")
                }
                if let preview = model.turnOnPreview, preview.ruleID == rule.id {
                    FolderRulesTurnOnPreview(model: model, preview: preview)
                }
                if model.hasConflict {
                    AOMNotice(.warning, "The saved rule changed", detail: "Your edits are still here. Reloading discards them and shows the current permissions.") {
                        Button("Reload Saved Rule") { model.revertChanges() }
                    }
                } else if savedEnabled(rule) && model.hasUnappliedChanges {
                    AOMNotice(.info, "Changes take effect when you apply them", detail: applyDetail(rule)) {
                        Button("Revert") { model.revertChanges() }
                        Button("Apply Changes") { model.applyChanges() }.aomPrimaryButton()
                    }
                }
                if let stopped = engine.stoppedRules[rule.id] {
                    AOMNotice(.warning, "Turned off to stop a loop", detail: "It \(stopped). Check its actions, then turn it on again.") {
                        Button("Check Its Actions") { show(.rule, rule: rule) }
                    }
                }
                if !rule.problems.isEmpty {
                    AOMNotice(.warning, "This rule can't run yet", detail: rule.problems.joined(separator: " ")) {
                        ForEach(rule.repairs, id: \.self) { repair in
                            Button(repair.title) { model.edit { $0.apply(repair) } }
                        }
                    }
                }
                // These destinations are visible regardless of how many
                // conditions, actions or matches a rule has.
                ruleNavigation(rule)
                if model.turnOnPreview == nil {
                    if model.showsInlinePreview {
                        FolderRulesInspector(model: model, engine: engine, inline: true)
                    }
                    if area == .rule && !FolderRulesPageSamples.enabled {
                        AOMSettingRow("Name", showsDivider: false) {
                            TextField("Rule name", text: model.binding(\.name, fallback: rule.name))
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Rule name")
                        }.aomCard(padding: 0)
                        conditions(rule)
                        actions(rule)
                        options(rule)
                        HStack {
                            Spacer()
                            Button("Preview Matches", systemImage: "eye") { show(.matches, rule: rule) }
                                .aomPrimaryButton()
                                .help("Checks the folder without moving or modifying any item")
                        }
                    } else {
                        if FolderRulesPageSamples.enabled {
                            Text(AutomationSentence.text(FolderRuleSentence.parts(rule, folder: model.config.folder(rule.folderID)?.name)))
                                .aomText(AOMFont.body, AOMColor.text)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            AutomationSentenceView(parts: FolderRuleSentence.parts(rule, folder: model.config.folder(rule.folderID)?.name),
                                                   stepHelp: "Change this", open: { id in
                                if id == rule.folderID { model.selection = .folder(id) }
                                else { show(.rule, rule: rule) }
                            }, scopes: { EmptyView() })
                        }
                        Text("This check does not change files. Manual runs require confirmation; automatic watching can still run enabled rules.")
                            .aomText(AOMFont.body, AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                        FolderRulesResultTable(model: model, engine: engine, rule: rule)
                    }
                }
            }
            .onChange(of: rule.id, initial: true) { _, id in
                area = FolderRuleEditorArea.initial(incomplete: !rule.problems.isEmpty,
                    newRule: model.editingNewRule == id, prefersEdit: editorOpen, readOnly: FolderRulesPageSamples.enabled)
            }
            .onChange(of: model.editingNewRule) { _, id in
                if id == rule.id { area = .rule }
            }
        }
    }

    private func show(_ next: FolderRuleEditorArea, rule: FolderRule) {
        guard model.turnOnPreview == nil else { return }
        area = next
        editorOpen = next == .rule
        if next == .matches {
            model.editingNewRule = nil
            if model.preview == nil || model.isPreviewStale {
                if !model.previewLoading { model.refreshPreview() }
            }
        }
    }

    private func ruleNavigation(_ rule: FolderRule) -> some View {
        let selection = Binding(get: { area }, set: { next in show(next, rule: rule) })
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    areaPicker(selection)
                    fileTestButton
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    areaPicker(selection)
                    fileTestButton
                }
            }
            Text(inspectorOpen ? "File testing and rule history are open. A test doesn't change the file."
                               : "Use File Test & History to check one file without changing it and review earlier results.")
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(model.turnOnPreview != nil)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("folderRules.workspace", ["area": area.rawValue, "inspectorOpen": inspectorOpen,
                        "turnOnReview": model.turnOnPreview != nil])
#endif
    }

    private func areaPicker(_ selection: Binding<FolderRuleEditorArea>) -> some View {
        Picker("Folder rule detail", selection: selection) {
            ForEach(FolderRuleEditorArea.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .accessibilityLabel("Folder rule detail")
    }

    private var fileTestButton: some View {
        Button(action: toggleInspector) {
            Label(inspectorOpen ? "Hide File Test & History" : "File Test & History", systemImage: "doc.text.magnifyingglass")
        }
        .buttonStyle(AOMSoftButtonStyle())
        .accessibilityHint("Test one file without changing it; see this rule's history")
    }

    private func savedEnabled(_ rule: FolderRule) -> Bool { model.draftBase?.isEnabled ?? rule.isEnabled }

    private func subtitle(_ rule: FolderRule) -> String {
        let folder = model.config.folder(rule.folderID)?.name ?? "No folder"
        return rule.includeSubfolders ? "In \(folder) and its subfolders" : "In \(folder), not its subfolders"
    }

    private func status(_ rule: FolderRule) -> AOMStatus? {
        if !rule.problems.isEmpty { return AOMStatus(model.hasUnappliedChanges ? "Draft incomplete" : "Incomplete", tone: .warning) }
        if savedEnabled(rule) {
            if !engine.moduleOn || !engine.config.isEnabled || !engine.gateIsOpen() { return AOMStatus("Paused", tone: .neutral) }
        }
        return AOMStatus(savedEnabled(rule) ? "Automatic on" : "Automatic off", tone: .neutral)
    }

    // MARK: Conditions

    private func conditions(_ rule: FolderRule) -> some View {
        AOMSection("1. Conditions", help: "Each item in the folder is tested against these. Names ignore upper and lower case; dates count back from now.") {
            AOMConditionGroupHeader(match: Binding(get: { AOMConditionMatch(rawValue: rule.match.rawValue) ?? .all },
                                                   set: { value in model.edit { $0.match = FolderRuleMatch(rawValue: value.rawValue) ?? .all } }))
            ForEach(rule.conditions) { condition in
                // One line when it fits ("Kind is PDF"); in a narrow window the
                // value moves under the pop-ups instead of being squeezed.
                ViewThatFits(in: .horizontal) {
                    conditionRow(rule, condition, inline: true)
                    conditionRow(rule, condition, inline: false)
                }
            }
            if rule.conditions.isEmpty {
                AOMInlineEmpty(symbol: "line.3.horizontal.decrease", message: "No conditions yet.",
                               actionTitle: "Add Condition") { addCondition(after: nil) }
            }
        }
    }

    private func conditionRow(_ rule: FolderRule, _ condition: FolderRuleCondition, inline: Bool) -> some View {
        let binding = conditionBinding(condition.id, fallback: condition)
        return VStack(alignment: .leading, spacing: 0) {
            AOMConditionRow(canRemove: rule.conditions.count > 1,
                            add: { addCondition(after: condition.id) },
                            remove: { model.edit { $0.conditions.removeAll { $0.id == condition.id } } }) {
                FolderRuleConditionSubject(condition: binding)
            } value: {
                if inline { FolderRuleConditionValue(condition: binding) } else { Spacer(minLength: 0) }
            }
            if !inline {
                FolderRuleConditionValue(condition: binding)
                    .labelsHidden()
                    .padding(.leading, FolderRulesEditorMetrics.optionsInset)
                    .padding(.trailing, AOMSpace.rowInset)
                    .padding(.bottom, AOMSpace.x2)
            }
        }
    }

    private func conditionBinding(_ id: UUID, fallback: FolderRuleCondition) -> Binding<FolderRuleCondition> {
        Binding(get: { model.draft?.conditions.first { $0.id == id } ?? fallback },
                set: { value in
                    model.edit { rule in
                        if let index = rule.conditions.firstIndex(where: { $0.id == id }) { rule.conditions[index] = value }
                    }
                })
    }

    private func addCondition(after id: UUID?) {
        model.edit { rule in
            let condition = FolderRuleCondition(attribute: .name, values: [])
            if let id, let index = rule.conditions.firstIndex(where: { $0.id == id }) {
                rule.conditions.insert(condition, at: index + 1)
            } else {
                rule.conditions.append(condition)
            }
        }
    }

    // MARK: Actions

    private func actions(_ rule: FolderRule) -> some View {
        AOMSection("2. Actions", footer: "Actions run in order on the matching item. If one fails, the rest wait for the next check.") {
            AOMReorderStack(items: rule.actions, name: \.kind.title, move: { from, to in
                model.edit { $0.actions = AOMReorderPlan.moved($0.actions, from: from, to: to) }
            }) { action, _, handle in
                let binding = actionBinding(action.id, fallback: action)
                VStack(alignment: .leading, spacing: 0) {
                    AOMConditionRow(handle: handle, canRemove: rule.actions.count > 1, addLabel: "Add Action", removeLabel: "Remove Action",
                                    add: { addAction(after: action.id) },
                                    remove: { model.edit { $0.actions.removeAll { $0.id == action.id } } }) {
                        FolderRuleActionSubject(action: binding)
                    } value: {
                        FolderRuleActionValue(action: binding)
                    }
                    // The action's settings under its row, at the full width of the card.
                    FolderRuleActionOptions(action: binding)
                }
                .aomActionMenu(ring: AOMRadius.well) {
                    rule.actions.count < 2 ? [] : handle.actions(remove: "Remove Action") { model.edit { $0.actions.removeAll { $0.id == action.id } } }
                }
            }
            if rule.actions.isEmpty {
                AOMInlineEmpty(symbol: "bolt", message: "No actions yet.", actionTitle: "Add Action") { addAction(after: nil) }
            }
        }
    }

    private func actionBinding(_ id: UUID, fallback: FolderRuleAction) -> Binding<FolderRuleAction> {
        Binding(get: { model.draft?.actions.first { $0.id == id } ?? fallback },
                set: { value in
                    model.edit { rule in
                        if let index = rule.actions.firstIndex(where: { $0.id == id }) { rule.actions[index] = value }
                    }
                })
    }

    private func addAction(after id: UUID?) {
        model.edit { rule in
            let action = FolderRuleAction(kind: .addTags, tags: [])
            if let id, let index = rule.actions.firstIndex(where: { $0.id == id }) {
                rule.actions.insert(action, at: index + 1)
            } else {
                rule.actions.append(action)
            }
        }
    }

    /// 7.69 (7.66 review #2): Apply names the rule and, when the switch
    /// changed, what stops (or starts) asking first — Run without asking
    /// waits for Apply like every other edit to a rule that is on.
    private func applyDetail(_ rule: FolderRule) -> String {
        let waits = "“\(model.draftBase?.name ?? rule.name)” is on, so edits wait until you apply them."
        guard rule.runWithoutAsking != model.draftBase?.runWithoutAsking else { return waits }
        let steps = rule.actionsNeedingApproval.map(\.stepTitle).joined(separator: ", then ")
        guard !steps.isEmpty else { return waits + " These steps don't require approval." }
        return waits + (rule.runWithoutAsking
            ? " Future matches will run without asking: \(steps)."
            : " Future matches will ask first: \(steps).")
    }

    // MARK: Options

    private func options(_ rule: FolderRule) -> some View {
        AOMSection("3. Rule Behavior") {
            AOMToggleRow("Look inside subfolders", detail: "Also checks items in folders inside \(engine.config.folder(rule.folderID)?.name ?? "the folder"), never inside apps or other packages",
                         isOn: model.binding(\.includeSubfolders, fallback: rule.includeSubfolders))
            AOMToggleRow("Run without asking",
                         detail: "Trash, optimization and installs won't ask first. Neither will compression or extraction that trashes the original. Replacing an installed app always asks.",
                         isOn: model.binding(\.runWithoutAsking, fallback: rule.runWithoutAsking))
            // 7.12 (Codex NEW-2): only rules that read a PDF's text show this.
            if (model.draft ?? rule).readsPDFText {
                AOMToggleRow("Recognize scanned PDFs",
                             detail: "When a PDF's first page has no text, that one page is read on this Mac (Korean and English). Nothing is written into the PDF. Off: such PDFs wait for review.",
                             isOn: model.binding(\.recognizesScans, fallback: rule.recognizesScans))
            }
            AOMSettingRow("Handled items", detail: "The rule leaves items it already handled alone, like Hazel. This lets it look at them again.") {
                Button("Check Them Again") {
                    engine.forgetHandledItems(of: rule.id)
                    model.toast.show("“\(rule.name)” will check every matching item again")
                    model.refreshPreview()
                }
            }
        }
    }
}

// MARK: - Turn on

/// The dry run shown in place before a rule turns on (design-3.4.0 #198).
struct FolderRulesTurnOnPreview: View {
    @ObservedObject var model: FolderRulesPageModel
    let preview: FolderRulePreview
    @State private var expanded = false

    var body: some View {
        let ready = preview.willRun
        AOMSection("Before Turning On", detail: ready.isEmpty ? nil : "\(ready.count) now",
                   footer: footer) {
            if let problem = preview.folderState.problem {
                FolderRulesFolderProblem(state: preview.folderState, problem: problem) { model.setEnabled(true) }
            } else if ready.isEmpty {
                AOMInlineEmpty(symbol: "checkmark.circle", message: "Nothing is ready to run right now.")
            } else {
                ForEach(ready.prefix(expanded ? ready.count : 8)) { item in
                    FolderRulesPreviewRow(item: item)
                }
                if ready.count > 8 {
                    Button(expanded ? "Show Fewer" : "Show All \(ready.count) Items") { expanded.toggle() }
                        .buttonStyle(AOMSoftButtonStyle())
                        .padding(.horizontal, AOMSpace.rowInset)
                        .padding(.vertical, AOMSpace.x2)
                }
            }
            HStack(spacing: AOMSpace.x2) {
                Spacer()
                Button("Cancel") { model.cancelTurnOn() }
                Button(ready.isEmpty ? "Turn On" : "Turn On and Run") { model.confirmTurnOn() }
                    .aomPrimaryButton()
                    .disabled(preview.folderState.problem != nil)
            }
            .padding(AOMSpace.rowInset)
            .overlay(alignment: .top) { AOMRowDivider() }
        }
    }

    private var footer: String {
        var parts: [String] = []
        if preview.inProgress > 0 {
            parts.append("\(preview.inProgress) unfinished \(preview.inProgress == 1 ? "download is" : "downloads are") left alone.")
        }
        let waiting = preview.items.filter { $0.state == .waiting }.count
        if waiting > 0 { parts.append("\(waiting) still changing, handled once \(waiting == 1 ? "it settles" : "they settle").") }
        let earlier = preview.items.filter { if case .earlierRule = $0.state { return true } else { return false } }.count
        if earlier > 0 { parts.append("\(earlier) \(earlier == 1 ? "goes" : "go") to an earlier rule.") }
        let uncertain = preview.items.filter { if case .needsReview = $0.state { return true } else { return false } }.count
        if uncertain > 0 { parts.append("\(uncertain) \(uncertain == 1 ? "needs" : "need") review.") }
        let cloud = preview.items.filter { if case .cloudOnly = $0.state { return true } else { return false } }.count
        if cloud > 0 { parts.append("\(cloud) cloud-only.") }
        if !preview.willRun.isEmpty { parts.append("Turning it on approves the listed items.") }
        if let rule = model.draft, !rule.actionsNeedingApproval.isEmpty {
            parts.append(rule.needsApproval ? "Future matches ask first." : "Future matches run without asking. Replacing an installed app still asks.")
        }
        return parts.joined(separator: " ")
    }
}

/// Two subfolders can contain different files with the same name. Keep the
/// parent visible and spoken without touching the file or resolving links.
struct FolderPreviewSource {
    let name: String
    let parent: String?

    init(_ info: FolderRuleFileInfo) {
        name = info.name
        parent = info.depth > 0 ? FolderRulesSafety.display(info.url.deletingLastPathComponent()) : nil
    }

    var checkboxLabel: String {
        if let parent { return "Include “\(name)” from \(parent) in review" }
        return "Include “\(name)” in review"
    }
}

/// In either layout the file itself labels the native checkbox. Keyboard
/// focus and VoiceOver can reach it even in the narrow stacked row.
private struct FolderPreviewFile: View {
    let item: FolderRulePreviewItem
    let picked: Bool?
    let onPick: () -> Void

    var body: some View {
        let source = FolderPreviewSource(item.info)
        if let picked, item.state == .willRun, !FolderRulesPageSamples.enabled {
            Toggle(isOn: Binding(get: { picked }, set: { next in if next != picked { onPick() } })) {
                label(source)
            }
            .toggleStyle(.checkbox)
            .accessibilityLabel(source.checkboxLabel)
            .accessibilityHint("Checking an item does not run the rule")
        } else {
            label(source)
        }
    }

    private func label(_ source: FolderPreviewSource) -> some View {
        HStack(alignment: .top, spacing: AOMSpace.x2) {
            Image(nsImage: AppMetadataCache.shared.fileIcon(for: item.info.url))
                .resizable()
                .interpolation(.high)
                .frame(width: AOMIcon.row, height: AOMIcon.row)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(source.name)
                    .font(AOMFont.body)
                    .lineLimit(2)
                    .truncationMode(.middle)
                if let parent = source.parent {
                    Text(parent)
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .frame(minHeight: AOMIcon.hitArea, alignment: .leading)
        .contentShape(Rectangle())
        .help(item.info.url.path)
    }
}

/// One item of a preview: its icon and name, then what would happen.
struct FolderRulesPreviewRow: View {
    let item: FolderRulePreviewItem
    var showsDivider = true
    /// nil hides the checkbox for read-only and non-runnable items.
    var picked: Bool? = nil
    var onPick: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            FolderPreviewFile(item: item, picked: picked, onPick: onPick)
            FolderPreviewOutcome(item: item, compact: true)
                .padding(.leading, AOMIcon.row + AOMSpace.x2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .overlay(alignment: .top) { if showsDivider { AOMRowDivider(inset: AOMSpace.rowSymbolInset) } }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.info.url]) }
        }
        .accessibilityElement(children: picked == nil ? .combine : .contain)
    }

    /// The runner also produces a hypothetical plan for skipped items.
    /// Do not present that plan as an operation that is about to run.
    static func visibleSteps(_ item: FolderRulePreviewItem) -> [String] {
        item.state == .willRun ? item.steps : []
    }

    /// Pure: what an item's state says beside it (nil: it will run).
    static func stateText(_ state: FolderRulePreviewItem.State) -> (text: String, tone: AOMTone)? {
        switch state {
        case .willRun: return nil
        case .waiting: return ("Still changing", .neutral)
        case .handled: return ("Already handled", .neutral)
        case .earlierRule(let name): return ("Goes to “\(name)”", .neutral)
        case .noMatch: return ("Doesn't match", .neutral)
        case .needsReview(let reason): return ("Needs review — \(reason)", .warning)
        case .cloudOnly(let policy): return (policy == .skip ? "Cloud-only — left as it is" : "Cloud-only — downloads first", .neutral)
        }
    }
}

/// Skipped and blocked items must never show a hypothetical operation.
private struct FolderPreviewOutcome: View {
    let item: FolderRulePreviewItem
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            if let state = FolderRulesPreviewRow.stateText(item.state) {
                Text(state.text)
                    .aomText(AOMFont.callout, state.tone == .warning ? AOMColor.warningText : AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if item.state == .willRun, let words = item.change?.words {
                // 9.4: what it becomes, beside what it is.
                Label {
                    VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                        Text(words.first).foregroundStyle(AOMColor.text).lineLimit(2).truncationMode(.middle)
                        if let rest = words.rest {
                            Text(rest).aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } icon: {
                    Image(systemName: "arrow.right").foregroundStyle(AOMColor.textGuide)
                }
                .font(AOMFont.body)
                .help(item.steps.joined(separator: "\n"))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.steps.joined(separator: ", then "))
            } else {
                ForEach(Array(FolderRulesPreviewRow.visibleSteps(item).enumerated()), id: \.offset) { _, step in
                    Text(step)
                        .aomText(compact ? AOMFont.callout : AOMFont.body, compact ? AOMColor.textGuide : AOMColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Condition rows

struct FolderRuleConditionSubject: View {
    @Binding var condition: FolderRuleCondition

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            AOMPopUp("Attribute", selection: Binding(get: { condition.attribute }, set: { attribute in
                guard attribute != condition.attribute else { return }
                condition = FolderRuleCondition(id: condition.id, attribute: attribute,
                                                values: attribute == condition.attribute ? condition.values : [],
                                                kind: condition.kind, amount: condition.amount,
                                                timeUnit: condition.timeUnit, sizeUnit: condition.sizeUnit)
            })) {
                ForEach(FolderRuleAttribute.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityLabel("Attribute")
            AOMPopUp("Comparison", selection: $condition.comparison, condition.attribute.comparisons) { Text($0.title).tag($0) }
            .accessibilityLabel("Comparison")
        }
    }
}

struct FolderRuleConditionValue: View {
    @Binding var condition: FolderRuleCondition

    var body: some View {
        switch condition.attribute {
        case .name:
            if condition.comparison == .matchesRegex {
                TextField("Regular expression, such as invoice|receipt", text: $condition.pattern)
                    .textFieldStyle(.roundedBorder)
                    .font(AOMFont.mono)
                    .accessibilityLabel("Pattern")
            } else {
                AOMTokenField(tokens: $condition.values, placeholder: "Add a word")
            }
        case .fileExtension:
            AOMTokenField(tokens: $condition.values, placeholder: "Add an extension",
                          suggestions: ["dmg", "pkg", "zip", "pdf", "png", "jpg", "heic", "mov", "mp4", "docx", "hwp"],
                          normalize: { raw in
                              var value = raw.trimmingCharacters(in: .whitespaces).lowercased()
                              while value.hasPrefix(".") { value.removeFirst() }
                              return value.isEmpty || value.contains("/") ? nil : value
                          })
        case .kind:
            AOMPopUp("Kind", selection: $condition.kind, FolderRuleKind.allCases) { Text($0.title).tag($0) }
            .fixedSize()
            .accessibilityLabel("Kind")
        case .dateAdded, .dateCreated, .dateModified, .dateLastOpened:
            HStack(spacing: AOMSpace.x1) {
                TextField("Amount", value: $condition.amount, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .accessibilityLabel("Amount")
                AOMPopUp("Unit", selection: $condition.timeUnit, FolderRuleTimeUnit.allCases) { Text($0.title(condition.amount)).tag($0) }
                .fixedSize()
                .accessibilityLabel("Unit")
                if condition.comparison == .olderThan {
                    Text("ago").font(AOMFont.body).foregroundStyle(AOMColor.text)
                }
            }
        case .size:
            HStack(spacing: AOMSpace.x1) {
                TextField("Size", value: $condition.amount, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .accessibilityLabel("Size")
                AOMPopUp("Unit", selection: $condition.sizeUnit, FolderRuleSizeUnit.allCases) { Text($0.rawValue).tag($0) }
                .fixedSize()
                .accessibilityLabel("Unit")
            }
        case .downloadedFrom:
            AOMTokenField(tokens: $condition.values, placeholder: "Add a site, such as github.com",
                          normalize: { raw in
                              let value = raw.trimmingCharacters(in: .whitespaces).lowercased()
                              if value.contains("://"), let host = URLComponents(string: value)?.host { return host }
                              return value.isEmpty ? nil : value
                          })
        case .tags:
            AOMTokenField(tokens: $condition.values, placeholder: "Add a tag")
        case .pdfText:
            AOMTokenField(tokens: $condition.values, placeholder: "Add words on the page, such as 청구서")
        }
    }
}

// MARK: - Action rows

struct FolderRuleActionSubject: View {
    @Binding var action: FolderRuleAction

    var body: some View {
        AOMPopUp("Action", selection: Binding(get: { action.kind }, set: { kind in
            guard kind != action.kind else { return }
            action.kind = kind
            if (kind == .move || kind == .copy), action.folderPath.isEmpty {
                action.folderPath = FolderRulesLocations.documents.path
            }
            if kind == .rename, action.pattern.isEmpty { action.pattern = "{name}" }
        })) {
            ForEach(FolderRuleActionKind.allCases) { kind in
                Label(kind.title, systemImage: kind.symbol).tag(kind)
            }
        }
        .accessibilityLabel("Action")
    }
}

/// Spacing shared by the rows' second lines (values and options under a row).
enum FolderRulesEditorMetrics {
    static let optionsInset: CGFloat = AOMSpace.rowInset + AOMSpace.x6
}

/// The part of an action that sits in its row: the folder, the pattern, the
/// tags, a short summary for actions whose settings sit under the row.
struct FolderRuleActionValue: View {
    @Binding var action: FolderRuleAction

    var body: some View {
        switch action.kind {
        case .move, .copy:
            FolderRulesChooseButton(path: action.folderPath, placeholder: "Choose Folder…", choosesApps: false) { url in
                action.folderPath = url.path
            }
        case .rename:
            HStack(spacing: AOMSpace.x1) {
                TextField("New name, such as {name} {date:yyyy-MM-dd}", text: $action.pattern)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Name pattern")
                FolderRulesTokenMenu(tokens: ["{name}", "{ext}", "{date:yyyy-MM-dd}", "{counter}", "{counter:3}", "{kind}", "{after:공급자}", "{pdfdate}"]) {
                    action.pattern += $0
                }
                AOMInfoButton("Without {ext} the file keeps its extension. {counter} counts up each time the rule renames a file. For PDFs, {after:공급자} is the text after “공급자” on its line and {pdfdate} the one date on the first page — a PDF without them waits for review.", topic: "name placeholders")
            }
            .help("Name placeholders: {ext}, {counter}, {after:…}, {pdfdate}")
        case .addTags:
            AOMTokenField(tokens: $action.tags, placeholder: "Add a tag")
        case .setColorLabel:
            AOMPopUp("Color", selection: $action.colorLabel) {
                ForEach(FolderRuleColorLabel.allCases) { label in
                    Text(label.title).tag(label)
                }
            }
            .fixedSize()
            .accessibilityLabel("Color label")
        case .moveToTrash:
            summary("Undo puts it back.")
        case .compress:
            summary("Like Finder's Compress")
        case .extract:
            summary("Into the same folder")
        case .optimizeImage:
            summary(optimizeSummary)
        case .installApp:
            summary("From the disk image to Applications")
        case .openWith:
            FolderRulesChooseButton(path: action.appPath, placeholder: "Default App", choosesApps: true,
                                    clear: { action.appPath = "" }) { url in action.appPath = url.path }
        case .notify:
            TextField("Text, such as {name} is ready", text: $action.message)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Notification text")
        case .runAutomation:
            AOMAutomationPicker(id: $action.automationID, name: $action.automationName)
        case .runShortcut:
            TextField("Shortcut name", text: $action.shortcutName)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Shortcut name")
        }
    }

    private func summary(_ text: String) -> some View {
        Text(text)
            .aomText(AOMFont.callout, AOMColor.textGuide)
            .lineLimit(2)
    }

    private var optimizeSummary: String {
        let image = action.image
        var parts: [String] = []
        if image.maxDimension > 0 { parts.append("up to \(image.maxDimension) px") }
        parts.append("\(Int((image.clampedQuality * 100).rounded()))%")
        if image.stripLocation { parts.append("no location") }
        return parts.aomMetaLine()
    }

}

/// An action's settings, under its row.
struct FolderRuleActionOptions: View {
    @Binding var action: FolderRuleAction

    var body: some View {
        switch action.kind {
        case .move, .copy:
            container {
                HStack(spacing: AOMSpace.x1) {
                    Text("Subfolders").font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                    TextField("Optional, such as {year}-{month}", text: $action.subfolderPattern)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Subfolders")
                    FolderRulesTokenMenu(tokens: ["{year}", "{month}", "{day}", "{kind}", "{ext}", "/"]) { action.subfolderPattern += $0 }
                }
            }
        case .compress:
            container {
                Toggle("Then move the original to the Trash", isOn: $action.trashOriginal).toggleStyle(.checkbox)
            }
        case .extract:
            container {
                Toggle("Then move the archive to the Trash", isOn: $action.trashOriginal).toggleStyle(.checkbox)
            }
        case .optimizeImage:
            container { FolderRulesImageOptionsEditor(options: $action.image) }
        case .installApp:
            container {
                Toggle("Then move the disk image to the Trash", isOn: $action.install.trashDiskImage).toggleStyle(.checkbox)
                Toggle("Open the app after installing", isOn: $action.install.openAfterInstall).toggleStyle(.checkbox)
                note("Asks before replacing an app that is already installed; the old copy goes to the Trash.")
            }
        case .runAutomation:
            container {
                note("The automation can read the file as {{var:\(FolderRulesLive.fileVariable)}} and {{var:\(FolderRulesLive.fileNameVariable)}}.")
            }
        case .runShortcut:
            container { note("The Shortcuts app gets the file as its input.") }
        default:
            EmptyView()
        }
    }

    private func container<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, FolderRulesEditorMetrics.optionsInset)
            .padding(.trailing, AOMSpace.rowInset)
            .padding(.bottom, AOMSpace.x2)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .aomText(AOMFont.callout, AOMColor.textGuide)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Optimize Image's settings.
struct FolderRulesImageOptionsEditor: View {
    @Binding var options: FolderRuleImageOptions

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: AOMSpace.x2, verticalSpacing: AOMSpace.x1) {
            GridRow {
                label("Longest side")
                HStack(spacing: AOMSpace.x1) {
                    TextField("Pixels", value: $options.maxDimension, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                        .accessibilityLabel("Longest side in pixels")
                    Text("px").font(AOMFont.body).foregroundStyle(AOMColor.textGuide)
                }
                .help("Larger images are scaled down to this; 0 keeps every size")
            }
            GridRow {
                label("Quality")
                HStack(spacing: AOMSpace.x1) {
                    Slider(value: $options.quality, in: 0.1...1, step: 0.05)
                        .frame(minWidth: 100, maxWidth: 180)
                        .accessibilityLabel("JPEG and HEIC quality")
                        .accessibilityValue("\(Int((options.clampedQuality * 100).rounded())) percent")
                    Text("\(Int((options.clampedQuality * 100).rounded()))%")
                        .font(AOMFont.body)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            GridRow {
                label("PNG screenshots")
                AOMPopUp("PNG screenshots", selection: $options.screenshotOutput, FolderRuleImageOptions.Output.allCases) { Text($0.title).tag($0) }
                .labelsHidden()
                .fixedSize()
            }
            GridRow {
                label("Original")
                AOMPopUp("Original", selection: $options.original, FolderRuleImageOptions.Original.allCases) { Text($0.title).tag($0) }
                .labelsHidden()
                .fixedSize()
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Toggle("Remove location", isOn: $options.stripLocation)
                    .toggleStyle(.checkbox)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(AOMFont.body).foregroundStyle(AOMColor.textGuide).fixedSize()
    }
}

/// A button that shows the chosen folder or app and opens a panel.
struct FolderRulesChooseButton: View {
    let path: String
    let placeholder: String
    let choosesApps: Bool
    var clear: (() -> Void)?
    let choose: (URL) -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            Button(action: openPanel) {
                HStack(spacing: AOMSpace.x1) {
                    if !path.isEmpty {
                        Image(nsImage: AOMIconCache.file(path))
                            .resizable()
                            .frame(width: AOMIcon.tileGlyph, height: AOMIcon.tileGlyph)
                            .accessibilityHidden(true)
                    }
                    Text(path.isEmpty ? placeholder : label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .help(path.isEmpty ? (choosesApps ? "Opens with the app macOS uses for it" : "Choose a folder") : path)
            .accessibilityLabel(choosesApps ? "App" : "Folder")
            .accessibilityValue(path.isEmpty ? placeholder : label)
            if let clear, !path.isEmpty {
                AOMIconButton("xmark.circle", label: "Use the Default App", action: clear)
            }
        }
    }

    private var label: String {
        let url = URL(fileURLWithPath: path)
        return choosesApps ? url.deletingPathExtension().lastPathComponent : FolderRulesSafety.display(url)
    }

    private func openPanel() {
        let panel = AOMFilePicker.open(files: choosesApps, folders: !choosesApps, multiple: false, createsFolders: !choosesApps)
        if choosesApps {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
            panel.prompt = "Choose App"
        } else {
            panel.prompt = "Choose Folder"
            if !path.isEmpty { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        }
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            choose(url)
        }
        AOMOverlayActivation.beginSheet(panel, finish)
    }
}

/// A pull-down that inserts a pattern token.
struct FolderRulesTokenMenu: View {
    let tokens: [String]
    let insert: (String) -> Void

    var body: some View {
        Menu {
            ForEach(tokens, id: \.self) { token in
                Button(token == "/" ? "/ (a deeper folder)" : token) { insert(token) }
            }
        } label: {
            Image(systemName: "curlybraces")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Insert a token")
        .accessibilityLabel("Insert a token")
    }
}

// MARK: - The rule at a glance (7.36, spec §09)

/// Cap the number of Finder icons loaded at once. Every item remains
/// reachable and selection persists across pages.
enum FolderRulesPreviewPage {
    static let size = 8
    static func range(page: Int, count: Int) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let lower = min(max(page, 0), (count - 1) / size) * size
        return lower..<(lower + min(count - lower, size))
    }

    static func offPageCount(_ picked: Set<String>, visible: [FolderRulePreviewItem]) -> Int {
        let here = Set(visible.lazy.filter { $0.state == .willRun }.map(\.id))
        return picked.count - here.lazy.filter { picked.contains($0) }.count
    }

    enum Scope: String, CaseIterable {
        case all = "All"
        case ready = "Ready"
        case other = "Not Eligible"
        case picked = "Selected"

        func count(total: Int, tally: FolderPreviewTally) -> Int {
            switch self {
            case .all: total
            case .ready: tally.ready
            case .other: total - tally.ready
            case .picked: tally.pickedReady
            }
        }

        /// Never allocate a second copy of a large preview just to show
        /// eight icons. Keep the unfiltered path a direct array slice.
        func items(in preview: FolderRulePreview, range: Range<Int>, picked: Set<String>) -> [FolderRulePreviewItem] {
            if self == .all { return Array(preview.items[range]) }
            var results: [FolderRulePreviewItem] = []
            var index = 0
            for item in preview.items {
                if index >= range.upperBound { break }
                if self == .other {
                    guard item.state != .willRun else { continue }
                } else {
                    guard item.state == .willRun, self != .picked || picked.contains(item.id) else { continue }
                }
                if index >= range.lowerBound { results.append(item) }
                index += 1
            }
            return results
        }
    }
}

struct FolderRulesResultTable: View {
    @ObservedObject var model: FolderRulesPageModel
    @ObservedObject var engine: FolderRulesEngine
    let rule: FolderRule
    @State private var page = 0
    @State private var scope = FolderRulesPreviewPage.Scope.all
    @State private var confirmation: FolderRulesPageModel.RunReview?
    /// 8.11 (UX-06): the item whose conditions are shown ✓/✗.
    @State private var inspected: String?

    var body: some View {
        let stale = model.isPreviewStale
        let current = model.previewLoading || stale ? nil : model.preview
        let tally: FolderPreviewTally? = current.flatMap { preview in
            preview.folderState.problem == nil ? FolderPreviewTally(preview, picked: model.pickedPreviewItems) : nil
        }
        // Eligibility for presentation only. Review and confirmation both
        // still ask the model for the live items and the precise review ticket.
        let currentPicks = FolderRulesPreviewFreshness.canRun(
            picked: tally?.pickedReady ?? 0, loading: model.previewLoading, stale: stale)
        return AOMSection("Matching Items", detail: tally.map { "\($0.ready) would run" }) {
            if !FolderRulesPageSamples.enabled {
                Button("Check Folder", systemImage: "arrow.clockwise") { model.refreshPreview() }
                    .help("Checks the folder without changing its contents")
                    .disabled(model.previewLoading)
            }
        } content: {
            if model.previewLoading {
                ProgressView("Checking the folder…")
                    .controlSize(.small)
                    .padding(AOMSpace.rowInset)
            } else if stale {
                AOMInlineEmpty(symbol: "clock.arrow.circlepath", message: "The rule changed. Refresh to see the new results.",
                               actionTitle: "Refresh") { model.refreshPreview() }
            } else if let preview = current {
                if let problem = preview.folderState.problem {
                    FolderRulesFolderProblem(state: preview.folderState, problem: problem) { model.refreshPreview() }
                } else if preview.items.isEmpty {
                    AOMInlineEmpty(symbol: "checkmark.circle", message: "Checked \(preview.scanned) \(preview.scanned == 1 ? "item" : "items"). Nothing will change.")
                } else if let tally {
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text(tally.summary).aomText(AOMFont.headline, AOMColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let observed = model.previewObservedAt, !FolderRulesPageSamples.enabled {
                            Text("Checked at \(observed.aomTimeSeconds). Files may change after this check.")
                                .aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(AOMSpace.rowInset)
                    results(preview, tally: tally, currentPicks: currentPicks)
                }
            } else {
                AOMInlineEmpty(symbol: "eye", message: "Refresh to check the folder without changing any files.",
                               actionTitle: "Refresh") { model.refreshPreview() }
            }
        }
        .onChange(of: model.previewLoading) { _, loading in
            if loading { show(.all) }
        }
        .onChange(of: rule) { _, _ in show(.all) }
        .onChange(of: tally?.pickedReady) { _, n in
            if scope == .picked && (n ?? 0) == 0 { show(.all) }
        }
    }

    private func show(_ next: FolderRulesPreviewPage.Scope) {
        scope = next
        page = 0
        confirmation = nil
    }

    @ViewBuilder private func results(_ preview: FolderRulePreview, tally: FolderPreviewTally, currentPicks: Bool) -> some View {
        let total = preview.items.count
        let count = scope.count(total: total, tally: tally)
        let range = FolderRulesPreviewPage.range(page: page, count: count)
        let items = scope.items(in: preview, range: range, picked: model.pickedPreviewItems)
        previewControls(tally: tally, total: total, items: items, currentPicks: currentPicks)
        if let id = inspected, let item = preview.items.first(where: { $0.id == id }) {
            FolderRuleConditionsReport(rule: rule, item: item) { inspected = nil }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.bottom, AOMSpace.x2)
        }
        ViewThatFits(in: .horizontal) {
            table(items)
            VStack(spacing: 0) {
                ForEach(items) { item in
                    FolderRulesPreviewRow(item: item,
                                          picked: item.state == .willRun ? model.pickedPreviewItems.contains(item.id) : nil,
                                          onPick: { model.togglePicked(item) })
                        .overlay(alignment: .topTrailing) {
                            conditionsButton(item).padding(.trailing, AOMSpace.rowInset).padding(.top, AOMSpace.x2)
                        }
                }
            }
        }
        if let stay = FolderRulesText.staying(preview) {
            Text(stay)
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.bottom, AOMSpace.rowInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if count > FolderRulesPreviewPage.size {
            HStack(spacing: AOMSpace.x2) {
                Text("\(range.lowerBound + 1)–\(range.upperBound) of \(count)")
                    .font(AOMFont.callout.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
                Spacer()
                Button("Previous") { page = range.lowerBound / FolderRulesPreviewPage.size - 1 }.disabled(range.lowerBound == 0)
                Button("Next") { page = range.upperBound / FolderRulesPreviewPage.size }.disabled(range.upperBound == count)
            }
            .padding(AOMSpace.rowInset)
        }
    }

    @ViewBuilder private func previewControls(tally: FolderPreviewTally, total: Int,
                                              items: [FolderRulePreviewItem], currentPicks: Bool) -> some View {
        if (tally.ready > 0 && tally.ready < total) || (total > FolderRulesPreviewPage.size && tally.pickedReady > 0) {
            AOMPopUp("Show", selection: Binding(get: { scope }, set: show)) {
                ForEach(FolderRulesPreviewPage.Scope.allCases, id: \.self) { choice in
                    let n = choice.count(total: total, tally: tally)
                    if n > 0 && (choice != .ready || n != total) {
                        Text("\(choice.rawValue) (\(n))").tag(choice)
                    }
                }
            }
            .accessibilityLabel("Filter preview results")
            #if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("folderRules.scope", [
                "scope": scope.rawValue, "total": total, "ready": tally.ready, "other": total - tally.ready,
                "picked": tally.pickedReady, "pageSize": items.count
            ])
            #endif
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.top, AOMSpace.rowInset)
            .help("Filter this preview without changing the rule or your selection.")
        }
        if scope == .other {
            // There is deliberately no way to select all or run files
            // while every eligible target is outside the current filter.
            if tally.pickedReady > 0 {
                Button("Show \(tally.pickedReady) Selected") { show(.picked) }
                    .buttonStyle(AOMSoftButtonStyle())
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.top, AOMSpace.x2)
            }
        } else if tally.ready > 0 && !FolderRulesPageSamples.enabled {
            selectionBar(tally.ready, currentPicks: currentPicks, offPage: FolderRulesPreviewPage.offPageCount(model.pickedPreviewItems, visible: items))
            let other = FolderRulesPreviewPage.offPageCount(model.pickedPreviewItems, visible: items)
            if other > 0 && tally.pickedReady > 0 {
                HStack {
                    Label("\(other) selected on other pages", systemImage: "checklist")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                    if scope != .picked {
                        Button("Show Selected") { show(.picked) }.buttonStyle(AOMSoftButtonStyle())
                    }
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.bottom, AOMSpace.x2)
            }
        }
    }

    @ViewBuilder private func selectionBar(_ readyCount: Int, currentPicks: Bool, offPage: Int) -> some View {
        let count = model.pickedPreviewItems.count
        let all = count == readyCount
        let gateOpen = engine.gateIsOpen()
        // With none checked it is for all of them.
        let available = gateOpen && (currentPicks || count == 0) && !FolderRulesPageSamples.enabled
            && !model.hasConflict && !engine.isRunning && rule.problems.isEmpty
        let guidance = reviewGuidance(count: count, available: available, gateOpen: gateOpen)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if scope == .picked {
                Button("Show All Results") { show(.all) }.buttonStyle(AOMSoftButtonStyle())
            } else {
                Button(all ? "Deselect All" : "Select All (\(readyCount))") { model.pickAll(!all) }
                    .buttonStyle(AOMSoftButtonStyle())
                    .disabled(FolderRulesPageSamples.enabled)
                    .monospacedDigit()
                    .accessibilityLabel(all ? "Deselect all eligible items" :
                        "Select \(readyCount) eligible \(readyCount == 1 ? "item" : "items") across all pages")
                    .help("Select or clear all files that would run, including other pages")
            }
            // 7.67 (redesign P1): the preview is the review; running is its
            // own step, with a last look that gives the counts and the clashes.
            Button(count == 0 ? "Review All Matches (\(readyCount))…" : "Review Selected (\(count))…") {
                confirmation = model.reviewPicked(allWhenEmpty: true)
            }
            .aomPrimaryButton()
            .disabled(!available)
            .monospacedDigit()
            .help(guidance ?? "Shows the changes once more, then makes them")
            .accessibilityHint(guidance ?? "Confirm the changes before this one-time run")
            .aomSheet(isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })) {
                if let review = confirmation {
                    AOMFolderReview(name: review.rule.name, offPage: offPage,
                                    summary: Self.runReview(review.items, approves: !review.rule.actionsNeedingApproval.isEmpty),
                                    rows: Self.reviewRows(review.items, in: engine.config.folder(review.rule.folderID)?.url),
                                    blocked: model.previewLoading || model.isPreviewStale || !engine.gateIsOpen(),
                                    cancel: { confirmation = nil }) {
                        confirmation = nil
                        model.runPicked(review)
                    }
                }
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.top, AOMSpace.rowInset)
        Text(FolderRuleEditorArea.previewSelection(picked: count, ready: readyCount))
            .aomText(AOMFont.body, AOMColor.textGuide)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.top, AOMSpace.x1)
        if let guidance {
            Text(guidance)
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.top, AOMSpace.x1)
                .padding(.bottom, AOMSpace.x2)
        }
    }

    /// An off rule can still be run by hand. Explain the difference between
    /// checking an item in Preview and confirming a one-time run.
    private func reviewGuidance(count: Int, available: Bool, gateOpen: Bool) -> String? {
        if FolderRulesPageSamples.enabled { return "This example is read-only. You can’t select or run items." }
        if model.hasConflict { return "Resolve the rule conflict before reviewing items." }
        if !rule.problems.isEmpty { return "Complete the rule before reviewing items." }
        if engine.isRunning { return "Review is available when the current run finishes." }
        if !gateOpen { return "Resume AOM before running the checked items." }
        if !available { return "Refresh the preview and check the items again." }
        if !savedRuleIsOn { return "Running once leaves automatic checks off." }
        return nil
    }

    private var savedRuleIsOn: Bool {
        engine.moduleOn && engine.config.isEnabled && (model.draftBase?.isEnabled ?? rule.isEnabled)
    }

    /// 9.5.9: a file in a folder below says where it is, so two of one name are
    /// two; and one that will share its name on the way says so in its own row. Pure.
    static func reviewRows(_ items: [FolderRulePreviewItem], in folder: URL?) -> [(name: String, steps: String)] {
        let key = { (item: FolderRulePreviewItem) in item.steps.joined(separator: "\n") + "\n" + item.info.name.lowercased() }
        let counts = Dictionary(items.map { (key($0), 1) }, uniquingKeysWith: +)
        let root = folder.map { $0.standardizedFileURL.path + "/" }
        return items.map { item in
            let path = item.info.url.standardizedFileURL.path
            let name = root.flatMap { path.hasPrefix($0) ? String(path.dropFirst($0.count)) : nil } ?? item.info.name
            let steps = item.steps.joined(separator: " → ")
            return (name, (counts[key(item)] ?? 0) > 1 ? steps + " (same name as another; gets a number)" : steps)
        }
    }

    /// The last look before a run: what happens to how many, the names that
    /// clash on the way (numbered, as in Finder) and the check each item
    /// gets again. Pure.
    static func runReview(_ items: [FolderRulePreviewItem], approves: Bool) -> String {
        let groups = Dictionary(grouping: items) { $0.steps.joined(separator: ", then ") }
            .sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }
        var lines = groups.prefix(4).map { steps, group in
            "\(group.count == 1 ? "1 item" : "\(group.count) items"): \(steps.isEmpty ? "no change" : steps)"
        }
        if groups.count > 4 { lines.append("And \(groups.count - 4) more kinds of change.") }
        let clashes = Dictionary(grouping: items) { $0.steps.joined(separator: "\n") + "\n" + $0.info.name.lowercased() }
            .values.filter { $0.count > 1 }.reduce(0) { $0 + $1.count }
        if clashes > 0 { lines.append("\(clashes) share a name on the way and get a number, as in Finder.") }
        lines.append("Each item is checked again first; one that changed since the preview is left alone.")
        if approves { lines.append("This approves the rule’s actions for these files.") }
        return lines.joined(separator: "\n")
    }

    /// 8.11 (UX-06): shows why the rule takes this item or leaves it.
    private func conditionsButton(_ item: FolderRulePreviewItem) -> some View {
        let open = inspected == item.id
        return Button {
            inspected = open ? nil : item.id
        } label: {
            Label(open ? "Hide Conditions" : "Check Conditions", systemImage: "checklist")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(AOMSoftButtonStyle())
        .controlSize(.regular)
        .help(open ? "Hide the conditions for \(item.info.name)" : "Show which conditions \(item.info.name) meets")
        .accessibilityLabel(open ? "Hide conditions for \(item.info.name)" : "Check conditions for \(item.info.name)")
    }

    private func table(_ items: [FolderRulePreviewItem]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: AOMSpace.x4, verticalSpacing: AOMSpace.x2) {
            GridRow {
                Text("Current File").font(AOMFont.headline)
                Text("After the Rule").font(AOMFont.headline)
            }
            .foregroundStyle(AOMColor.textGuide)
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(items) { item in
                if item.id != items.first?.id {
                    Divider().gridCellUnsizedAxes(.horizontal)
                }
                GridRow(alignment: .center) {
                    FolderPreviewFile(item: item,
                                      picked: item.state == .willRun ? model.pickedPreviewItems.contains(item.id) : nil,
                                      onPick: { model.togglePicked(item) })
                        .frame(minWidth: 180, alignment: .leading)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.info.url]) }
                        }
                    HStack(alignment: .top, spacing: AOMSpace.x2) {
                        FolderPreviewOutcome(item: item)
                            .frame(minWidth: 190, minHeight: AOMIcon.hitArea, alignment: .leading)
                        Spacer(minLength: 0)
                        conditionsButton(item)
                    }
                }
            }
        }
        .padding(AOMSpace.cardPadding)
    }
}

/// 8.11 (spec UX-06, R-90): each If line for one file — ✓ or ✗ and the
/// value it has — then the rule's answer. Read only: nothing runs here.
struct FolderRuleConditionsReport: View {
    let rule: FolderRule
    let item: FolderRulePreviewItem
    let onClose: () -> Void

    static func symbol(_ verdict: FolderRuleConditionCheck.Verdict) -> (name: String, color: Color, word: String) {
        switch verdict {
        case .pass: return ("checkmark.circle.fill", AOMColor.successText, "matches")
        case .fail: return ("xmark.circle.fill", AOMColor.dangerText, "doesn’t match")
        case .unknown: return ("questionmark.circle", AOMColor.warningText, "can’t check")
        }
    }

    static func overallText(_ rule: FolderRule, _ overall: FolderRuleConditionCheck.Overall) -> String {
        let how: String
        switch rule.match {
        case .all: how = "All conditions must match"
        case .any: how = "Any condition can match"
        case .none: how = "No condition may match"
        }
        switch overall {
        case .matches: return "\(how): the rule takes this item"
        case .doesNotMatch: return "\(how): the rule leaves this item"
        case .cannotCheck(let why): return "Can’t check: \(why)"
        }
    }

    var body: some View {
        let checks = FolderRuleConditionCheck.checks(rule, item.info, now: Date())
        let overall = FolderRuleConditionCheck.overall(rule, checks)
        let compact = checks.count > 3
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "checklist").aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
                    .accessibilityHidden(true)
                Text(item.info.name)
                    .aomText(AOMFont.callout.weight(.semibold), AOMColor.text)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: AOMSpace.x2)
                Text("Read only. Nothing runs.")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .fixedSize()
                Button("Done", action: onClose)
                    .buttonStyle(AOMSoftButtonStyle())
                    .controlSize(.small)
            }
            ForEach(checks) { check in
                let mark = Self.symbol(check.verdict)
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Image(systemName: mark.name).aomText(AOMFont.callout.weight(.semibold), mark.color)
                        .accessibilityHidden(true)
                    Text(check.condition)
                        .aomText(AOMFont.callout, AOMColor.text)
                        .lineLimit(compact ? 1 : 2)
                        .help(check.condition)
                    Spacer(minLength: AOMSpace.x2)
                    Text(Self.valueText(check))
                        .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                        .lineLimit(1).truncationMode(.middle)
                        .help(Self.valueText(check))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(check.condition), \(mark.word), \(Self.valueText(check))")
            }
            Text(Self.overallText(rule, overall))
                .aomText(AOMFont.callout.weight(.medium), overall == .matches ? AOMColor.successText : AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AOMSpace.x3)
        .aomCardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conditions for \(item.info.name)")
    }

    static func valueText(_ check: FolderRuleConditionCheck) -> String {
        if case .unknown(let why) = check.verdict { return why }
        return check.actual.isEmpty ? "—" : check.actual
    }
}

/// Why a rule's folder can't be read, with what puts it right.
struct FolderRulesFolderProblem: View {
    let state: FolderRuleFolderState
    let problem: String
    let again: () -> Void

    var body: some View {
        if state == .denied {
            AOMInlineEmpty(symbol: "lock", message: problem, actionTitle: "Open System Settings") { FolderRulesPrivacy.openFilesAndFolders() }
        } else {
            AOMInlineEmpty(symbol: "exclamationmark.triangle", message: problem, actionTitle: "Try Again", action: again)
        }
    }
}
