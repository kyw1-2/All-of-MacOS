import AOMCore
import SwiftUI

/// 8.16 (N06): the Clipboard page's runbook sheets — naming a runbook saved
/// from the Paste Stack, and the list to run, edit or delete them. The stack
/// panel never takes the keyboard, so typing happens here.
struct PasteRunbookPageSheets: ViewModifier {
    @ObservedObject private var runbooks = PasteRunbookStore.shared

    func body(content: Content) -> some View {
        content
            .aomSheet(item: $runbooks.pendingDraft) { draft in
                PasteRunbookEditor(draft: draft) { _ in runbooks.pendingDraft = nil }
            }
            .aomSheet(isPresented: $runbooks.showsManager) {
                PasteRunbooksManager()
            }
    }
}

/// Runbooks in the Clipboard page's Recipes menu: run one, or open the list.
struct PasteRunbooksMenu: View {
    @ObservedObject private var runbooks = PasteRunbookStore.shared
    @ObservedObject private var stack = ClipboardPanelController.shared.state

    var body: some View {
        Menu {
            if runbooks.runbooks.isEmpty {
                Text("No runbooks yet")
            } else {
                Section("Run in Paste Stack") {
                    ForEach(runbooks.runbooks) { runbook in
                        Button(runbook.summary) { ClipboardPanelController.shared.run(runbook) }
                    }
                }
            }
            Divider()
            Button("Save Paste Stack as Runbook…") { ClipboardPanelController.shared.saveStackAsRunbook() }
                .disabled(stack.stack.isEmpty)
            Button("Manage Runbooks…") { runbooks.showsManager = true }
        } label: {
            Label("Runbooks", systemImage: "list.number")
        }
    }
}

/// Names a runbook and its steps. Step text is never shown for a secret
/// (secrets are left out unless the stack only had secrets left in).
struct PasteRunbookEditor: View {
    @State var draft: PasteRunbookDraft
    let done: (PasteRunbook?) -> Void
    @ObservedObject private var runbooks = PasteRunbookStore.shared

    @FocusState private var nameFocused: Bool

    private var missing: [AOMSaveButton.Missing] {
        (draft.name.aomIsBlank ? [.init(message: "Give the runbook a name.") { nameFocused = true }] : [])
            + (draft.steps.isEmpty ? [.init(message: "A runbook needs a step.")] : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMTitleMark("list.number")
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(draft.replacing == nil ? "Save as Runbook" : "Edit Runbook")
                        .aomText(AOMFont.title, AOMColor.text)
                    Text("Name each step so the Paste Stack can show what comes next.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x5)
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if let error = runbooks.lastError {
                        AOMNotice(.warning, "Runbooks need attention", detail: error) {
                            Button("Try Again") { runbooks.retry() }
                        }
                    }
                    AOMSection("Runbook") {
                        VStack(alignment: .leading, spacing: AOMSpace.x2) {
                            TextField("Name", text: $draft.name)
                                .textFieldStyle(.roundedBorder)
                                .focused($nameFocused)
                            TextField("Note (optional)", text: $draft.note)
                                .textFieldStyle(.roundedBorder)
                        }
                        .padding(AOMSpace.rowInset)
                    }
                    AOMSection("Steps · \(draft.steps.count)") {
                        VStack(spacing: 0) {
                            AOMReorderStack(items: draft.steps, name: \.label, move: {
                                draft.steps = AOMReorderPlan.moved(draft.steps, from: $0, to: $1)
                            }) { step, index, handle in
                                stepRow(index, step: step, handle)
                                    .overlay(alignment: .bottom) { if index < draft.steps.count - 1 { AOMRowDivider() } }
                                    .aomActionMenu(ring: AOMRadius.well) {
                                        handle.actions(remove: "Remove Step") { draft.steps.removeAll { $0.id == step.id } }
                                    }
                            }
                        }
                    }
                    if draft.leftOutSecrets > 0 {
                        AOMNotice(info: draft.leftOutSecrets == 1 ? "1 secret was left out" : "\(draft.leftOutSecrets) secrets were left out",
                                  detail: "Runbooks keep their text. Passwords and keys stay in the history only.")
                    }
                }
                .padding(AOMSpace.x5)
            }
            AOMDivider()
            HStack {
                Text("Saved encrypted with your clipboard history.")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }
                    .keyboardShortcut(.cancelAction)
                AOMSaveButton("Save Runbook", missing: missing) { save() }
            }
            .padding(AOMSpace.x5)
        }
        .frame(width: 600, height: 560)
        .background(AOMColor.canvas)
    }

    /// 9.3.1: the sheet closed as if it were saved, also when it was refused
    /// or couldn't be written, and the names typed were gone. It stays now,
    /// with the reason above, and Save tries the same runbook again.
    private func save() {
        guard let saved = runbooks.save(draft) else { return }
        draft.replacing = saved.id
        if runbooks.lastError == nil { done(saved) }
    }

    private func stepRow(_ index: Int, step: PasteRunbook.Step, _ handle: AOMReorderHandle) -> some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            handle
            Text("\(index + 1)")
                .aomText(AOMFont.headline.monospacedDigit(), AOMColor.textGuide)
                .frame(width: AOMIcon.row, alignment: .trailing)
                .padding(.top, AOMSpace.x1)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                TextField("Step name", text: binding(step.id, \.label))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Name of step \(index + 1)")
                TextField("Hint (optional)", text: binding(step.id, \.hint))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Hint for step \(index + 1)")
                Label(step.isText ? "Pastes text" : "Pastes a picture or files from history",
                      systemImage: step.isText ? "doc.text" : "photo")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
            AOMIconButton("minus.circle", label: "Remove step \(index + 1)") {
                draft.steps.removeAll { $0.id == step.id }
            }
        }
        .padding(AOMSpace.rowInset)
    }

    private func binding(_ id: UUID, _ key: WritableKeyPath<PasteRunbook.Step, String>) -> Binding<String> {
        Binding(get: { draft.steps.first { $0.id == id }?[keyPath: key] ?? "" },
                set: { value in
                    if let index = draft.steps.firstIndex(where: { $0.id == id }) { draft.steps[index][keyPath: key] = value }
                })
    }
}

/// The saved runbooks: run one in the Paste Stack, edit its steps, or
/// delete the template (history items stay).
struct PasteRunbooksManager: View {
    @ObservedObject private var runbooks = PasteRunbookStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @StateObject private var toast = AOMToastModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMTitleMark("list.number")
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Runbooks").aomText(AOMFont.title, AOMColor.text)
                    Text("Saved Paste Stacks. Running one loads a copy; the runbook itself never changes.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x5)
            AOMDivider()
            if runbooks.runbooks.isEmpty {
                AOMEmptyState("No Runbooks", systemImage: "list.number",
                              message: "Queue items in Paste Stack, then choose Save as Runbook… from its Runbooks menu.") {
                    Button("Open Paste Stack") {
                        dismiss()
                        ClipboardPanelController.shared.showStack(startCollecting: true)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    AOMReorderStack(items: runbooks.runbooks, name: \.name, move: { runbooks.move(runbooks.runbooks[$0].id, by: $1 - $0) }) { runbook, _, handle in
                        row(runbook, handle).overlay(alignment: .bottom) { AOMRowDivider() }
                    }
                    .padding(.horizontal, AOMSpace.x3)
                }
            }
            if let error = runbooks.lastError {
                AOMNotice(.warning, "Runbooks need attention", detail: error) {
                    Button("Try Again") { runbooks.retry() }
                }
                .padding(.horizontal, AOMSpace.x5)
            }
            AOMDivider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.aomPrimaryButton().keyboardShortcut(.defaultAction)
            }
            .padding(AOMSpace.x5)
        }
        .frame(width: 560, height: 480)
        .background(AOMColor.canvas)
        .aomToast(toast)
    }

    private func delete(_ runbook: PasteRunbook) {
        guard let index = runbooks.runbooks.firstIndex(where: { $0.id == runbook.id }) else { return }
        AOMDelete.now("Delete Runbook", said: "Deleted “\(runbook.name)”. Its items stay in the history.",
                      undoManager: undoManager, toast: toast, perform: { runbooks.delete(runbook.id) },
                      revert: { runbooks.restore(runbook, at: index) })
    }

    private func row(_ runbook: PasteRunbook, _ handle: AOMReorderHandle) -> some View {
        HStack(spacing: AOMSpace.x3) {
            handle
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(runbook.name).aomText(AOMFont.headline, AOMColor.text).lineLimit(1)
                Text(runbook.steps.prefix(4).map(\.label).joined(separator: " → ") + (runbook.steps.count > 4 ? " → …" : ""))
                    .aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
                if !runbook.note.isEmpty {
                    Text(runbook.note).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1)
                }
            }
            Spacer(minLength: AOMSpace.x2)
            Text(runbook.steps.count == 1 ? "1 step" : "\(runbook.steps.count) steps")
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
            Button("Edit…") {
                dismiss()
                // One sheet at a time: the editor opens once this list has gone.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { runbooks.pendingDraft = .editing(runbook) }
            }
            Button("Run") {
                ClipboardPanelController.shared.run(runbook)
                dismiss()
            }
            .aomPrimaryButton()
            AOMIconButton("trash", label: "Delete \(runbook.name)") { delete(runbook) }
        }
        .padding(.vertical, AOMSpace.x2)
        .aomActionMenu(ring: AOMRadius.well) { handle.actions(remove: "Delete Runbook") { delete(runbook) } }
    }
}
