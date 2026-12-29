import SwiftUI

private struct WorkflowValuesKey: EnvironmentKey {
    static let defaultValue: [WorkflowValues.Value] = []
}

extension EnvironmentValues {
    /// What the step that is edited can use from the steps before it.
    var workflowValues: [WorkflowValues.Value] {
        get { self[WorkflowValuesKey.self] }
        set { self[WorkflowValuesKey.self] = newValue }
    }
}

/// 9.3 (U7): a step's text field that takes the values of the steps before it:
/// type / or press the button. A value nothing sets any more is said below.
struct AOMValueField: View {
    let prompt: String
    @Binding var text: String
    @Environment(\.workflowValues) private var values
    @State private var showsValues = false

    init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            HStack(spacing: AOMSpace.x1) {
                TextField(prompt, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: text) { old, new in if WorkflowValues.asksForList(old, new), !values.isEmpty { showsValues = true } }
                AOMValueButton(isShown: $showsValues) { insert($0) }
            }
            AOMMissingValues(text: text)
        }
    }

    private func insert(_ value: WorkflowValues.Value) {
        if WorkflowValues.asksForList(String(text.dropLast()), text) { text.removeLast() }
        text += value.token
    }
}

/// The list of values, as a button beside a field.
struct AOMValueButton: View {
    @Binding var isShown: Bool
    let insert: (WorkflowValues.Value) -> Void
    @Environment(\.workflowValues) private var values

    var body: some View {
        if !values.isEmpty {
            AOMIconButton("curlybraces", label: "Insert a Value from Before") { isShown = true }
                .popover(isPresented: $isShown, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(values) { value in
                                Button {
                                    isShown = false
                                    insert(value)
                                } label: {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(value.name).aomText(AOMFont.body, AOMColor.text)
                                        Text(value.from).aomText(AOMFont.caption, AOMColor.textGuide)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(AOMSpace.x3)
                    }
                    .frame(width: 280)
                    .frame(maxHeight: 320)
                }
        }
    }
}

/// Values the text asks for that no step before it sets, after steps were
/// moved or removed. The text stays as it is.
struct AOMMissingValues: View {
    let text: String
    @Environment(\.workflowValues) private var values

    var body: some View {
        let missing = WorkflowValues.missing(in: text, values: values)
        if !missing.isEmpty {
            Label("No step before this one sets \(missing.joined(separator: ", ")).", systemImage: "exclamationmark.triangle")
                .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
