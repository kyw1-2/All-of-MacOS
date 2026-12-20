import AOMCore
import SwiftUI

/// 8.16 (N06): the Clipboard page's runbook sheets — naming a runbook saved
/// from the Paste Stack, and the list to run, edit or delete them. The stack
/// panel never takes the keyboard, so typing happens here.
struct PasteRunbookPageSheets: ViewModifier {
    @ObservedObject private var runbooks = PasteRunbookStore.shared

    func body(content: Content) -> some View {
        content
            .sheet(item: $runbooks.pendingDraft) { draft in
                PasteRunbookEditor(draft: draft) { _ in runbooks.pendingDraft = nil }
            }
            .sheet(isPresented: $runbooks.showsManager) {
                PasteRunbooksManager()
            }
    }
}

/// The Clipboard page's toolbar menu: run a runbook, or open the list.
struct PasteRunbooksToolbarMenu: View {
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
        .help("Paste the same fields in the same order: saved Paste Stacks with step names")
        .aomCoachAnchor("clipboard.runbooks")
    }
}

/// Names a runbook and its steps. Step text is never shown for a secret
/// (secrets are left out unless the stack only had secrets left in).
struct PasteRunbookEditor: View {
    @State var draft: PasteRunbookDraft
    let done: (PasteRunbook?) -> Void
    @ObservedObject private var runbooks = PasteRunbookStore.shared

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.steps.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMModuleBadge(symbol: "list.number", size: AOMIcon.tileBadge)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(draft.replacing == nil ? "Save as Runbook" : "Edit Runbook")
                        .aomText(AOMFont.title, AOMColor.text)
                    Text("Name each step so the Paste Stack can show what comes next.")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(AOMSpace.x5)
            AOMDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    AOMSection("Runbook") {
                        VStack(alignment: .leading, spacing: AOMSpace.x2) {
                            TextField("Name", text: $draft.name)
                                .textFieldStyle(.roundedBorder)
                            TextField("Note (optional)", text: $draft.note)
                                .textFieldStyle(.roundedBorder)
                        }
                        .padding(AOMSpace.rowInset)
                    }
                    AOMSection("Steps · \(draft.steps.count)") {
                        VStack(spacing: 0) {
                            ForEach(Array(draft.steps.enumerated()), id: \.element.id) { index, step in
                                stepRow(index, step: step)
                                if index < draft.steps.count - 1 { AOMRowDivider() }
                            }
                        }
                    }
                    if draft.leftOutSecrets > 0 {
                        AOMNotice(.info, draft.leftOutSecrets == 1 ? "1 secret was left out" : "\(draft.leftOutSecrets) secrets were left out",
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
                Button("Save Runbook") { done(runbooks.save(draft)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .aomPrimaryButton()
            }
            .padding(AOMSpace.x5)
        }
        .frame(width: 600, height: 560)
        .background(AOMColor.canvas)
    }

    private func stepRow(_ index: Int, step: PasteRunbook.Step) -> some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            Text("\(index + 1)")
                .aomText(AOMFont.headline.monospacedDigit(), AOMColor.textSecondary)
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
            VStack(spacing: AOMSpace.x1) {
                AOMIconButton("arrow.up", label: "Move step \(index + 1) up") { move(step.id, by: -1) }
                    .disabled(index == 0)
                AOMIconButton("arrow.down", label: "Move step \(index + 1) down") { move(step.id, by: 1) }
                    .disabled(index == draft.steps.count - 1)
                AOMIconButton("minus.circle", label: "Remove step \(index + 1)") {
                    draft.steps.removeAll { $0.id == step.id }
                }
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

    private func move(_ id: UUID, by offset: Int) {
        guard let index = draft.steps.firstIndex(where: { $0.id == id }),
              draft.steps.indices.contains(index + offset) else { return }
        draft.steps.swapAt(index, index + offset)
    }
}

/// The saved runbooks: run one in the Paste Stack, edit its steps, or
/// delete the template (history items stay).
struct PasteRunbooksManager: View {
    @ObservedObject private var runbooks = PasteRunbookStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDeletion: PasteRunbook?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                AOMModuleBadge(symbol: "list.number", size: AOMIcon.tileBadge)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Runbooks").aomText(AOMFont.title, AOMColor.text)
                    Text("Saved Paste Stacks. Running one loads a copy; the runbook itself never changes.")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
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
                    VStack(spacing: 0) {
                        ForEach(runbooks.runbooks) { runbook in
                            row(runbook)
                            AOMRowDivider()
                        }
                    }
                    .padding(.horizontal, AOMSpace.x3)
                }
            }
            if let error = runbooks.lastError {
                AOMNotice(.warning, "Runbooks", detail: error).padding(.horizontal, AOMSpace.x5)
            }
            AOMDivider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(AOMSpace.x5)
        }
        .frame(width: 560, height: 480)
        .background(AOMColor.canvas)
        .confirmationDialog("Delete “\(pendingDeletion?.name ?? "")”?",
                            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })) {
            Button("Delete Runbook", role: .destructive) {
                if let id = pendingDeletion?.id { runbooks.delete(id) }
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("Only the runbook is deleted. Its items stay in your clipboard history.")
        }
    }

    private func row(_ runbook: PasteRunbook) -> some View {
        HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(runbook.name).aomText(AOMFont.headline, AOMColor.text).lineLimit(1)
                Text(runbook.steps.prefix(4).map(\.label).joined(separator: " → ") + (runbook.steps.count > 4 ? " → …" : ""))
                    .aomText(AOMFont.callout, AOMColor.textSecondary).lineLimit(1)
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
            AOMIconButton("trash", label: "Delete \(runbook.name)") { pendingDeletion = runbook }
        }
        .padding(.vertical, AOMSpace.x2)
        .contextMenu {
            Button("Move Up") { runbooks.move(runbook.id, by: -1) }
            Button("Move Down") { runbooks.move(runbook.id, by: 1) }
        }
    }
}
