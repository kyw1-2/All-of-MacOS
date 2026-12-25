import AOMCore
import SwiftUI

struct CopyRulesButton: View {
    @ObservedObject private var store = CopyRuleStore.shared

    var body: some View {
        Button { store.showsSheet = true } label: { Label("Copy Rules…", systemImage: "arrow.triangle.branch") }
    }
}

struct CopyRulesPageSheet: ViewModifier {
    @ObservedObject private var store = CopyRuleStore.shared

    func body(content: Content) -> some View {
        content.aomSheet(isPresented: $store.showsSheet) { CopyRulesSheet(store: store) }
    }
}

/// 9.5: the Copy Rules. A rule reads from top to bottom: which copies, the
/// recipe for their text, the automation that gets them. Nothing is saved
/// until Save.
struct CopyRulesSheet: View {
    @ObservedObject var store: CopyRuleStore
    @ObservedObject private var recipes = PasteRecipeStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [CopyRule]

    init(store: CopyRuleStore) {
        self.store = store
        _draft = State(initialValue: store.rules)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMTitleMark("arrow.triangle.branch")
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Copy Rules").aomText(AOMFont.title, AOMColor.text)
                    Text("What happens by itself when you copy. The first rule that matches is used.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x5)
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if draft.isEmpty {
                        AOMInlineEmpty(symbol: "arrow.triangle.branch", message: "No rules yet. Start from one of these, then change it.")
                    }
                    ForEach($draft) { $rule in section($rule) }
                    Menu {
                        ForEach(Self.templates, id: \.name) { template in
                            Button(template.name) { draft.append(template.made()) }
                        }
                    } label: {
                        Label("Add Rule", systemImage: "plus")
                    }
                    .fixedSize()
                    .help("Start from a common rule, then change it")
                }
                .padding(AOMSpace.x5)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                Text("A copy that was rewritten stays in the history as it was, too.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    store.save(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .aomPrimaryButton()
            }
            .padding(.horizontal, AOMSpace.x5)
            .padding(.vertical, AOMSpace.x3)
        }
        .frame(width: 640, height: 580)
        .background(AOMColor.canvas)
    }

    private func section(_ rule: Binding<CopyRule>) -> some View {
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
            SmartConditionMenu { rule.wrappedValue.conditions.append($0) }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x1)
            AOMSettingRow("Rewrite with", detail: "The result is plain text") {
                AOMPopUp("Rewrite with", selection: rule.recipeID) {
                    Text("Nothing").tag(UUID?.none)
                    ForEach(recipes.all) { recipe in Text(recipe.name).tag(UUID?.some(recipe.id)) }
                    if let id = rule.wrappedValue.recipeID, !recipes.all.contains(where: { $0.id == id }) {
                        Text("Deleted Recipe").tag(UUID?.some(id))
                    }
                }
            }
            AOMSettingRow("Then run", detail: "It finds the copy in {{var:\(CopyRuleEngine.textVariable)}}, up to 512 characters") {
                AOMAutomationPicker(id: rule.automationID, name: rule.automationName, none: "Nothing")
            }
            HStack(spacing: AOMSpace.x2) {
                if let problem = problem(in: rule.wrappedValue) {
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

    private func problem(in rule: CopyRule) -> String? {
        CopyRuleEngine.problem(in: rule, recipes: recipes.all, automations: Set((AppState.current?.currentPreset.triggers ?? []).map(\.id)))
    }

    struct Template {
        let name: String
        let conditions: [(SmartPinboardCondition.Field, String)]
        var recipe: ClipboardRecipe?

        func made() -> CopyRule {
            CopyRule(name: name, conditions: conditions.map { SmartConditionRow.new($0.0, value: $0.1) },
                     recipeID: recipe.map(PasteRecipe.builtInID))
        }
    }

    static let templates: [Template] = [
        Template(name: "Links Without Tracking", conditions: [(.kind, ClipboardEntry.Kind.link.rawValue)], recipe: .cleanLink),
        Template(name: "Clean Text from an App", conditions: [(.kind, ClipboardEntry.Kind.text.rawValue), (.app, "")], recipe: .cleanText),
        Template(name: "Text Without Hidden Characters", conditions: [(.kind, ClipboardEntry.Kind.text.rawValue)], recipe: .hiddenCharacters),
        Template(name: "Run an Automation for a Site", conditions: [(.linkHost, "github.com")]),
        Template(name: "Run an Automation for a Word", conditions: [(.textContains, "")])
    ]
}
