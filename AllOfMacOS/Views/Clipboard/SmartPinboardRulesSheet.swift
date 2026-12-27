import AOMCore
import SwiftUI

/// 8.15 (feature spec C02): a pinboard's Smart Rules. Pastebot's Smart
/// Pastebins, Maclip's smart boards and PasteMemo's rules all pair a few
/// conditions (kind, app, text, pattern, link host, length) with All/Any;
/// AOM pins new copies that match.
struct SmartPinboardRulesSheet: View {
    let board: ClipboardPinboard
    @ObservedObject var store: ClipboardStore
    @ObservedObject private var rules = SmartPinboardRuleStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [SmartPinboardRule] = []
    @State private var loaded = false
    /// What the rules as they stand find; nil while it is looked up.
    @State private var plan: SmartPinboardPlan?
    @State private var filed: Set<UUID> = []

    private var live: [SmartPinboardRule] {
        draft.filter { $0.isEnabled && SmartPinboardEngine.problem(in: $0) == nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    ForEach($draft) { $rule in ruleSection($rule) }
                    Menu {
                        ForEach(SmartPinboardRulesSheet.templates, id: \.name) { template in
                            Button(template.name) { add(template) }
                        }
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                    }
                    .fixedSize()
                    .help("Start from a common rule, then change it")
                }
                .padding(AOMSpace.x5)
            }
            AOMDivider()
            footer
        }
        .frame(width: 620, height: 560)
        .background(AOMColor.canvas)
        .task(id: Look(rules: live, history: store.revision, count: recount)) {
            plan = nil
            guard !live.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            let found = await store.smartRulePlan(live, boardID: board.id)
            if !Task.isCancelled { plan = found }
        }
        .onChange(of: live) { _, _ in filed = [] }
        .onAppear {
            guard !loaded else { return }
            rules.prune(keeping: store.boards)
            draft = rules.rules(for: board.id)
            if draft.isEmpty, let first = Self.templates.first { add(first) }
            loaded = true
        }
    }

    private struct Look: Equatable {
        let rules: [SmartPinboardRule]
        let history: Int
        let count: Int
    }
    @State private var recount = 0

    private var header: some View {
        HStack(spacing: AOMSpace.x3) {
            AOMTitleMark("line.3.horizontal.decrease.circle")
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Smart Rules for “\(board.name)”")
                    .aomText(AOMFont.title, AOMColor.text)
                Text("New copies that match are pinned here.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
            }
            Spacer(minLength: 0)
        }
        .padding(AOMSpace.x5)
    }

    private func ruleSection(_ rule: Binding<SmartPinboardRule>) -> some View {
        AOMSection(rule.wrappedValue.name.isEmpty ? "Rule" : rule.wrappedValue.name) {
            HStack(spacing: AOMSpace.x2) {
                TextField("Rule Name", text: rule.name)
                    .textFieldStyle(.roundedBorder)
                AOMPopUp("Match", selection: rule.matchAll) {
                    Text("All Conditions").tag(true)
                    Text("Any Condition").tag(false)
                }
                .fixedSize()
                Toggle("On", isOn: rule.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help(rule.wrappedValue.isEnabled ? "Turn this rule off" : "Turn this rule on")
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x1)
            ForEach(rule.conditions) { $condition in
                SmartConditionRow(condition: $condition) {
                    rule.wrappedValue.conditions.removeAll { $0.id == condition.id }
                }
            }
            HStack(spacing: AOMSpace.x2) {
                SmartConditionMenu { rule.wrappedValue.conditions.append($0) }
                if let problem = SmartPinboardEngine.problem(in: rule.wrappedValue) ?? SmartPinboardEngine.gap(in: rule.wrappedValue) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .aomText(AOMFont.callout, AOMColor.warningText)
                }
                Spacer(minLength: 0)
                Button("Delete Rule", role: .destructive) {
                    let id = rule.wrappedValue.id
                    draft.removeAll { $0.id == id }
                }
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x1)
        }
    }

    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            Button(plan?.button ?? "Pin Matching Copies") { fileHistory() }
                .monospacedDigit()
                .disabled(plan?.loose.isEmpty ?? true)
                .help("Pins the copies in History that these rules match and that are on no pinboard")
            if !filed.isEmpty {
                Text(filed.count == 1 ? "Pinned 1 copy" : "Pinned \(filed.count) copies").aomText(AOMFont.callout, AOMColor.textGuide)
                Button("Undo") { store.unfile(filed, boardID: board.id); filed = []; count() }
            } else if !live.isEmpty {
                Text(plan?.note ?? "Looking in History…").aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Save") {
                rules.setRules(draft, for: board.id)
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .aomPrimaryButton()
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.vertical, AOMSpace.x3)
    }

    /// Only what is in the history now. 9.3.1: it saved the rules as well, so
    /// Cancel left them on for every copy to come.
    private func fileHistory() {
        guard let plan else { return }
        filed = store.pin(plan, boardID: board.id)
        count()
    }

    /// Counted before anything is pressed (9.5.9), and again as the rules or
    /// History change.
    private func count() { recount += 1 }

    private func add(_ template: Template) {
        draft.append(SmartPinboardRule(name: template.name, boardID: board.id, matchAll: template.matchAll,
                                       conditions: template.conditions.map { SmartConditionRow.new($0.0, value: $0.1) }))
    }

    // MARK: Templates (Maclip's and ClipBuddy's starter rules)

    struct Template {
        let name: String
        var matchAll = true
        let conditions: [(SmartPinboardCondition.Field, String)]
    }

    static let templates: [Template] = [
        Template(name: "Links", conditions: [(.kind, ClipboardEntry.Kind.link.rawValue)]),
        Template(name: "Links to a Site", conditions: [(.linkHost, "github.com")]),
        Template(name: "Copies from an App", conditions: [(.app, "")]),
        Template(name: "Email Addresses", conditions: [(.pattern, "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}")]),
        Template(name: "Images", conditions: [(.kind, ClipboardEntry.Kind.image.rawValue)]),
        Template(name: "Long Text", conditions: [(.kind, ClipboardEntry.Kind.text.rawValue), (.minLength, "800")])
    ]
}
