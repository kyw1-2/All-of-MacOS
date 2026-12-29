import AOMCore
import SwiftUI

/// One condition of a rule about copies: a pinboard's Smart Rules and (9.5)
/// the Copy Rules have the same ones.
struct SmartConditionRow: View {
    @Binding var condition: SmartPinboardCondition
    let remove: () -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            AOMPopUp("Condition", selection: $condition.field, fills: true) {
                ForEach(SmartPinboardCondition.Field.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 200)
            .onChange(of: condition.field) { _, field in
                condition = Self.new(field, id: condition.id)
            }
            switch condition.field {
            case .kind:
                AOMPopUp("Kind", selection: $condition.value) {
                    ForEach(ClipboardEntry.Kind.allCases) { Text($0.displayName).tag($0.rawValue) }
                }
                .labelsHidden()
            case .minLength, .maxLength:
                TextField("Characters", text: $condition.value)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Spacer(minLength: 0)
            default:
                TextField(Self.placeholder(condition.field), text: $condition.value)
                    .textFieldStyle(.roundedBorder)
            }
            if condition.field == .pattern {
                Toggle("Ignore Case", isOn: $condition.option).fixedSize()
            } else if condition.field == .linkHost {
                Toggle("Subdomains", isOn: $condition.option).fixedSize()
                    .help("Also match www.example.com and docs.example.com")
            }
            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove Condition")
            .accessibilityLabel("Remove Condition")
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x0_5)
    }

    static func new(_ field: SmartPinboardCondition.Field, value: String? = nil, id: UUID = UUID()) -> SmartPinboardCondition {
        let initial: String
        switch field {
        case .kind: initial = ClipboardEntry.Kind.text.rawValue
        case .minLength: initial = "1"
        case .maxLength: initial = "280"
        default: initial = ""
        }
        return SmartPinboardCondition(field, value ?? initial, option: true, id: id)
    }

    static func placeholder(_ field: SmartPinboardCondition.Field) -> String {
        switch field {
        case .app: return "App name, e.g. Figma"
        case .textContains: return "Text, e.g. invoice"
        case .pattern: return "Regular expression"
        case .linkHost: return "Sites, e.g. github.com, apple.com"
        default: return "Value"
        }
    }
}

struct SmartConditionMenu: View {
    let add: (SmartPinboardCondition) -> Void

    var body: some View {
        Menu("Add Condition") {
            ForEach(SmartPinboardCondition.Field.allCases) { field in
                Button(field.title) { add(SmartConditionRow.new(field)) }
            }
        }
        .fixedSize()
    }
}

/// The fields a Copy Rule and a pinboard's Smart Rule share: its name, all or
/// any, on or off, and its conditions.
struct SmartRuleFields: View {
    @Binding var name: String
    @Binding var matchAll: Bool
    @Binding var isEnabled: Bool
    @Binding var conditions: [SmartPinboardCondition]

    @ViewBuilder var body: some View {
        HStack(spacing: AOMSpace.x2) {
            TextField("Rule Name", text: $name)
                .textFieldStyle(.roundedBorder)
            AOMPopUp("Match", selection: $matchAll) {
                Text("All Conditions").tag(true)
                Text("Any Condition").tag(false)
            }
            .fixedSize()
            Toggle("On", isOn: $isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(isEnabled ? "Turn this rule off" : "Turn this rule on")
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        ForEach($conditions) { $condition in
            SmartConditionRow(condition: $condition) {
                conditions.removeAll { $0.id == condition.id }
            }
        }
    }
}
