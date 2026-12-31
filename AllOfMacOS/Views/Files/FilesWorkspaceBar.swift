import AOMCore
import AppKit
import SwiftUI

/// 8.17 (U07): the Workspace menu over the two panes. Opening a workspace
/// only navigates; a saved folder that is gone is named, not swapped for
/// another, and the pane stays where it was.
struct FilesWorkspaceBar: View {
    @ObservedObject var left: FilesPaneModel
    @ObservedObject var right: FilesPaneModel
    let toast: AOMToastModel
    /// Read when the bar appears. 9.2 (re-review 10-38): as its first value it
    /// was read and decoded each time the browser made this view.
    @State private var workspaces: [FilesWorkspace] = []
    @AppStorage("AOMFilesCurrentWorkspace") private var currentID = ""

    private var current: FilesWorkspace? { workspaces.first { $0.id.uuidString == currentID } }

    /// The panes differ from the open workspace as it was saved.
    private var changed: Bool {
        guard let current else { return false }
        return current.left != pane(left) || current.right != pane(right)
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Menu {
                if !workspaces.isEmpty {
                    Section("Open") {
                        ForEach(workspaces) { workspace in
                            Toggle(isOn: Binding(get: { workspace.id.uuidString == currentID }, set: { _ in open(workspace) })) {
                                Text(workspace.name)
                            }
                        }
                    }
                }
                Button("Save Current Workspace…") { saveNew() }
                if let current {
                    Button("Update “\(current.name)”") { update(current) }.disabled(!changed)
                    Button("Rename “\(current.name)”…") { rename(current) }
                    Button("Duplicate “\(current.name)”") { duplicate(current) }
                    Button("Delete “\(current.name)”", role: .destructive) { delete(current) }
                }
            } label: {
                Label(current.map { $0.name + (changed ? " ·" : "") } ?? "Workspace", systemImage: "rectangle.split.2x1")
            }
            .menuStyle(.aomSoft)
            .controlSize(.small)
            .fixedSize()
            .help(changed ? "The panes changed since this workspace was saved; Update keeps the change"
                  : "Save the two panes' folders under a name, and open them again in one step")
            .accessibilityLabel(current.map { "Workspace \($0.name)" + (changed ? ", changed" : "") } ?? "Workspace")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(minHeight: AOMSize.rowSingle)
        .onAppear { workspaces = FilesWorkspaces.load() }
    }

    private func pane(_ model: FilesPaneModel) -> FilesWorkspace.Pane {
        FilesWorkspace.Pane(path: model.folder.standardizedFileURL.path, tagFilter: model.tagFilter)
    }

    private func store(_ list: [FilesWorkspace]) {
        workspaces = list
        FilesWorkspaces.save(list)
    }

    private func ask(_ title: String, _ value: String, button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    /// 9.3.1: one more than are kept pushed another out of the settings, while
    /// the menu still showed it.
    private var hasRoom: Bool {
        guard workspaces.count >= FilesWorkspaces.limit else { return true }
        toast.show("\(FilesWorkspaces.limit) workspaces are the most AOM keeps. Delete one first.", tone: .warning)
        return false
    }

    private func saveNew() {
        guard hasRoom else { return }
        guard let typed = ask("Save Workspace", "\(left.folder.lastPathComponent) and \(right.folder.lastPathComponent)", button: "Save")
        else { return }
        let workspace = FilesWorkspace(name: FilesWorkspaces.freshName(typed, existing: workspaces.map(\.name)),
                                       left: pane(left), right: pane(right))
        store([workspace] + workspaces)
        currentID = workspace.id.uuidString
        toast.show("Saved “\(workspace.name)”")
    }

    private func open(_ workspace: FilesWorkspace) {
        var missing: [String] = []
        for (model, saved) in [(left, workspace.left), (right, workspace.right)] {
            if let reason = FilesWorkspaces.offline(saved) {
                missing.append("\(model.side == "left" ? "Left" : "Right"): \(reason) (\(FolderRulesSafety.display(URL(fileURLWithPath: saved.path))))")
                continue
            }
            model.open(URL(fileURLWithPath: saved.path, isDirectory: true))
            model.tagFilter = saved.tagFilter
        }
        currentID = workspace.id.uuidString
        if missing.isEmpty { toast.show("Opened “\(workspace.name)”") }
        else { toast.show(missing.joined(separator: ". "), tone: .warning, seconds: 10) }
    }

    private func update(_ workspace: FilesWorkspace) {
        var copy = workspace
        copy.left = pane(left)
        copy.right = pane(right)
        copy.saved = Date()
        store(workspaces.map { $0.id == copy.id ? copy : $0 })
        toast.show("Updated “\(copy.name)”")
    }

    private func rename(_ workspace: FilesWorkspace) {
        guard let typed = ask("Rename Workspace", workspace.name, button: "Rename") else { return }
        var copy = workspace
        copy.name = FilesWorkspaces.freshName(typed, existing: workspaces.filter { $0.id != workspace.id }.map(\.name))
        store(workspaces.map { $0.id == copy.id ? copy : $0 })
    }

    private func duplicate(_ workspace: FilesWorkspace) {
        guard hasRoom else { return }
        let copy = FilesWorkspace(name: FilesWorkspaces.freshName(workspace.name, existing: workspaces.map(\.name)),
                                  left: workspace.left, right: workspace.right)
        store(workspaces + [copy])
        toast.show("Saved a copy as “\(copy.name)”")
    }

    private func delete(_ workspace: FilesWorkspace) {
        let index = workspaces.firstIndex { $0.id == workspace.id } ?? 0
        store(workspaces.filter { $0.id != workspace.id })
        if currentID == workspace.id.uuidString { currentID = "" }
        toast.show("Deleted “\(workspace.name)”. The folders stay.", actionTitle: "Undo") {
            // What was saved since stays; the whole list from before took its place.
            workspaces = FilesWorkspaces.load()
            guard hasRoom else { return }
            store(FilesWorkspaces.putBack(workspace, at: index, in: FilesWorkspaces.load()))
            currentID = workspace.id.uuidString
        }
    }
}
