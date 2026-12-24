import AOMCore
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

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

    var body: some View {
        if let rule = model.draft {
            AOMPage(maxWidth: AOMSize.readableWidth) {
                AOMPageHeader(rule.name.isEmpty ? "Untitled rule" : rule.name, subtitle: subtitle(rule), status: status(rule), identity: false) {
                    Toggle("Rule", isOn: Binding(get: { savedEnabled(rule) }, set: { model.setEnabled($0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .help(savedEnabled(rule) ? "Turns this rule off" : "Shows what the rule would do, then turns it on")
                        .accessibilityLabel(rule.name.isEmpty ? "Rule" : "Rule: " + rule.name)
                        .accessibilityHint(savedEnabled(rule) ? "Turns this rule off" : "Review matching items before turning this rule on")
                }
                if let preview = model.turnOnPreview, preview.ruleID == rule.id {
                    FolderRulesTurnOnPreview(model: model, preview: preview)
                } else if model.showsInlinePreview {
                    FolderRulesInspector(model: model, engine: engine, inline: true)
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
                        Button("Check Its Actions") { editorOpen = true }
                    }
                }
                if !rule.problems.isEmpty {
                    AOMNotice(.warning, "This rule can't run yet", detail: rule.problems.joined(separator: " ")) {
                        ForEach(rule.repairs, id: \.self) { repair in
                            Button(repair.title) { model.edit { $0.apply(repair) } }
                        }
                    }
                }
                // 7.67 (redesign P1): the rule reads first — what it looks
                // for and what it does, in two lines — with the items it
                // matches right under it; editing is a button, not a tab.
                VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                    ruleTitle(rule)
                        .onChange(of: rule.id, initial: true) { _, id in
                            if !rule.problems.isEmpty { model.editingNewRule = id }
                        }
                    if editing(rule) {
                        AOMSettingRow("Name", showsDivider: false) {
                            TextField("Rule name", text: model.binding(\.name, fallback: rule.name))
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Rule name")
                        }
                        .aomCard(padding: 0)
                    } else {
                        FolderRuleSentence(rule: rule)
                    }
                }
                if editing(rule) {
                    conditions(rule)
                    actions(rule)
                    options(rule)
                }
                if model.turnOnPreview == nil {
                    FolderRulesResultTable(model: model, engine: engine, rule: rule)
                }
            }
        }
    }

    private func editing(_ rule: FolderRule) -> Bool {
        model.editingNewRule == rule.id || editorOpen || !rule.problems.isEmpty
    }

    private func ruleTitle(_ rule: FolderRule) -> some View {
        let open = editing(rule)
        return AOMSectionTitle(open ? "Edit Rule" : "Rule") {
            // A rule that can't run yet keeps its editor open.
            if rule.problems.isEmpty {
                Button(open ? "Done" : "Edit Rule") {
                    model.editingNewRule = nil
                    editorOpen = !open
                }
                .help(open ? "Back to the rule in two lines" : "Change the conditions, the actions and the options")
            }
            Button(action: toggleInspector) {
                Label(inspectorOpen ? "Hide File Test" : "Test a File", systemImage: "doc.text.magnifyingglass")
            }
            .help("Test a file and review this rule’s history (⌥⌘I)")
        }
        .buttonStyle(AOMSoftButtonStyle())
    }

    private func savedEnabled(_ rule: FolderRule) -> Bool { model.draftBase?.isEnabled ?? rule.isEnabled }

    private func subtitle(_ rule: FolderRule) -> String {
        let folder = model.config.folder(rule.folderID)?.name ?? "No folder"
        return rule.includeSubfolders ? "In \(folder) and its subfolders" : "In \(folder), top level only"
    }

    private func status(_ rule: FolderRule) -> AOMStatus? {
        if !rule.problems.isEmpty { return AOMStatus("Incomplete", tone: .warning) }
        if savedEnabled(rule) {
            if !engine.moduleOn || !engine.config.isEnabled || !engine.gateIsOpen() { return AOMStatus("Paused", tone: .neutral) }
            return AOMStatus("On", tone: .success)
        }
        return AOMStatus("Off", tone: .neutral)
    }

    // MARK: Conditions

    private func conditions(_ rule: FolderRule) -> some View {
        AOMSection("Conditions", help: "Each item in the folder is tested against these. Names ignore upper and lower case; dates count back from now.") {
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
        AOMSection("Actions", footer: "Actions run in order on the matching item. If one fails, the rest wait for the next check.") {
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
        AOMSection("Options") {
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
                        .buttonStyle(.link)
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
            ForEach(Array(FolderRulesPreviewRow.visibleSteps(item).enumerated()), id: \.offset) { _, step in
                Text(step)
                    .aomText(compact ? AOMFont.callout : AOMFont.body, compact ? AOMColor.textGuide : AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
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
            FolderRuleAutomationPicker(action: $action)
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

/// The automations by name, in the Automation page's order. It follows their
/// names only (9.2, re-review 15-27): each action row observed all of AOM.
private struct FolderRuleAutomationPicker: View {
    struct Option: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    @Binding var action: FolderRuleAction
    @StateObject private var options = Self.options()

    private static func options() -> WorkspaceValueProjection<[Option]> {
        guard let appState = AppState.current else {
            return WorkspaceValueProjection(initial: [], publisher: Empty<[Option], Never>(), project: { $0 })
        }
        return WorkspaceValueProjection(appState) { preset, _ in
            TriggerListQuery.sorted(preset.triggers, mode: .manual).map { Option(id: $0.id, name: $0.displayName) }
        }
    }

    var body: some View {
        let options = options.value
        AOMPopUp("Automation", selection: Binding(get: { action.automationID }, set: { id in
            action.automationID = id
            action.automationName = options.first { $0.id == id }?.name ?? ""
        })) {
            Text("Choose…").tag(UUID?.none)
            ForEach(options) { option in Text(option.name).tag(UUID?.some(option.id)) }
        }
        .accessibilityLabel("Automation")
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

/// Conditions retain the rule's actual conjunction. Targets are visible
/// before there are any matching files to show in the preview.
struct FolderRuleSentence: View {
    let rule: FolderRule

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            clause(matchTitle, symbol: "line.3.horizontal.decrease") {
                ForEach(rule.conditions) { condition in
                    Text(FolderRulesText.sentence(condition))
                        .font(AOMFont.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            AOMDivider()
            clause("Then", symbol: "arrow.turn.down.right") {
                ForEach(rule.actions) { action in
                    Label(Self.actionTitle(action), systemImage: action.kind.symbol)
                        .font(AOMFont.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(AOMSpace.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aomObjectCard()
        .textSelection(.enabled)
    }

    private var matchTitle: String {
        switch rule.match {
        case .all: return rule.conditions.count == 1 ? "If" : "If All Match"
        case .any: return rule.conditions.count == 1 ? "If" : "If Any Match"
        case .none: return "If None Match"
        }
    }

    private func clause<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
            Label(title, systemImage: symbol)
                .aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide)
                .frame(width: 108, alignment: .leading)
            VStack(alignment: .leading, spacing: AOMSpace.x2) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    static func actionTitle(_ action: FolderRuleAction) -> String {
        let target: String
        switch action.kind {
        case .move, .copy:
            guard !action.folderPath.isEmpty else { return action.kind.title }
            let base = FolderRulesSafety.display(URL(fileURLWithPath: action.folderPath))
            let path = action.subfolderPattern.isEmpty ? base : base + "/" + action.subfolderPattern
            return (action.kind == .move ? "Move to " : "Copy to ") + path
        case .addTags: target = action.tags.joined(separator: ", ")
        case .rename: target = action.pattern
        case .setColorLabel: target = action.colorLabel.title
        case .openWith:
            guard !action.appPath.isEmpty else { return "Open with the default app" }
            return "Open with " + URL(fileURLWithPath: action.appPath).deletingPathExtension().lastPathComponent
        case .runAutomation: target = action.automationName
        case .runShortcut: target = action.shortcutName
        case .compress, .extract:
            return action.kind.title + (action.trashOriginal ? ", then trash the original" : "")
        default: return action.kind.title
        }
        return target.isEmpty ? action.kind.title : action.kind.title + " “" + target + "”"
    }
}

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
        return AOMSection("Preview", detail: tally?.summary) {
            Button("Refresh", systemImage: "arrow.clockwise") { model.refreshPreview() }
                .help("Checks the folder without changing its contents")
                .disabled(model.previewLoading)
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
                    .buttonStyle(.link)
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.top, AOMSpace.x2)
            }
        } else if tally.ready > 0 {
            selectionBar(tally.ready, currentPicks: currentPicks)
            let other = FolderRulesPreviewPage.offPageCount(model.pickedPreviewItems, visible: items)
            if other > 0 && tally.pickedReady > 0 {
                HStack {
                    Label("\(other) selected on other pages", systemImage: "checklist")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                    if scope != .picked {
                        Button("Show Selected") { show(.picked) }.buttonStyle(.link)
                    }
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.bottom, AOMSpace.x2)
            }
        }
    }

    @ViewBuilder private func selectionBar(_ readyCount: Int, currentPicks: Bool) -> some View {
        let count = model.pickedPreviewItems.count
        let all = count == readyCount
        let gateOpen = engine.gateIsOpen()
        let available = gateOpen && currentPicks && !model.hasConflict && !engine.isRunning && rule.problems.isEmpty
        let guidance = reviewGuidance(count: count, available: available, gateOpen: gateOpen)
        HStack(spacing: AOMSpace.x2) {
            if scope == .picked {
                Button("Show All Results") { show(.all) }.buttonStyle(.link)
            } else {
                Button(all ? "Deselect All" : "Select All (\(readyCount))") { model.pickAll(!all) }
                    .buttonStyle(.link)
                    .disabled(FolderRulesPageSamples.enabled)
                    .monospacedDigit()
                    .accessibilityLabel(all ? "Deselect all eligible items" :
                        "Select \(readyCount) eligible \(readyCount == 1 ? "item" : "items") across all pages")
                    .help("Select or clear all files that would run, including other pages")
            }
            Spacer(minLength: 0)
            // 7.67 (redesign P1): the preview is the review; running is its
            // own step, with a last look that gives the counts and the clashes.
            Button(count == 0 ? "Review Selection…" : "Review \(count) Selected…", systemImage: "checklist") {
                confirmation = model.reviewPicked()
            }
            .disabled(!available)
            .monospacedDigit()
            .help(guidance ?? "Review the checked items before choosing Run")
            .accessibilityHint(guidance ?? "Confirm the changes before this one-time run")
            .confirmationDialog(count == 1 ? "Run “\(rule.name)” on 1 item?" : "Run “\(rule.name)” on \(count) items?",
                                isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                                titleVisibility: .visible, presenting: confirmation) { review in
                Button("Run") { model.runPicked(review) }
                Button("Cancel", role: .cancel) {}
            } message: { review in
                Text(Self.runReview(review.items, approves: !review.rule.actionsNeedingApproval.isEmpty))
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.top, AOMSpace.rowInset)
        if let guidance {
            Text(guidance)
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.top, AOMSpace.x1)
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
        if count == 0 { return "Check items to review a one-time run." }
        if !available { return "Refresh the preview and check the items again." }
        if !savedRuleIsOn { return "Running once leaves automatic checks off." }
        return nil
    }

    private var savedRuleIsOn: Bool {
        engine.moduleOn && engine.config.isEnabled && (model.draftBase?.isEnabled ?? rule.isEnabled)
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
        .controlSize(.small)
        .help(open ? "Hide the conditions for \(item.info.name)" : "Show which conditions \(item.info.name) meets")
        .accessibilityLabel(open ? "Hide conditions for \(item.info.name)" : "Check conditions for \(item.info.name)")
    }

    private func table(_ items: [FolderRulePreviewItem]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: AOMSpace.x4, verticalSpacing: AOMSpace.x3) {
            GridRow {
                Text("Original Item").font(AOMFont.callout.weight(.semibold))
                Text("Expected Result").font(AOMFont.callout.weight(.semibold))
            }
            .foregroundStyle(AOMColor.textGuide)
            ForEach(items) { item in
                GridRow(alignment: .top) {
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
