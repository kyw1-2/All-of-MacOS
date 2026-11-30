import AppKit
import SwiftUI

/// 7.25: System Tools › Storage › Backups.
struct BackupSheet: View {
    @ObservedObject var model: BackupModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: BackupSet?
    @State private var confirmingFirst: BackupSet?

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Backups").font(AOMFont.title)
                    Text("Copy a folder to another folder or disk: only what changed, checked afterwards.")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                }
                Spacer()
                Button { editing = BackupSet(name: "New Backup", source: "", destination: "") } label: {
                    Label("New Backup", systemImage: "plus")
                }
            }
            if model.sets.isEmpty {
                AOMEmptyState("No backups yet", systemImage: "externaldrive.badge.timemachine",
                              message: "A backup set copies a folder — Documents, a project — to an external disk or another folder, on a schedule.")
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    VStack(spacing: AOMSpace.x2) {
                        ForEach(model.sets) { set in row(set) }
                    }
                }
                .frame(minHeight: 180)
            }
            HStack {
                AOMFootnote("Mirror keeps deleted files for 7 days", detail: "Mirror moves deleted files to .aom-safetynet on the destination for 7 days. Backing up protected folders needs Full Disk Access.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 620)
        .sheet(item: $editing) { set in
            BackupSetEditor(set: set) { saved in
                if let index = model.sets.firstIndex(where: { $0.id == saved.id }) { model.sets[index] = saved } else { model.sets.append(saved) }
                editing = nil
            } cancel: { editing = nil }
        }
        .confirmationDialog("Run the first backup?", isPresented: Binding(get: { confirmingFirst != nil }, set: { if !$0 { confirmingFirst = nil } }),
                            presenting: confirmingFirst) { set in
            Button("Back Up") { model.run(set.id) }
        } message: { set in
            Text("Everything in \(set.source) is copied to \(set.destination). Later runs copy only what changed." + (set.mode == .mirror ? " Files already in the destination that aren't in the source are moved to its SafetyNet folder." : ""))
        }
    }

    private func row(_ set: BackupSet) -> some View {
        let isRunning = model.running == set.id
        return HStack(spacing: AOMSpace.x3) {
            Image(systemName: set.mode == .mirror ? "arrow.triangle.2.circlepath" : "externaldrive.badge.plus")
                .font(AOMFont.title).foregroundStyle(AOMColor.accent).frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(set.name).font(AOMFont.body.weight(.medium))
                Text("\((set.source as NSString).abbreviatingWithTildeInPath) → \((set.destination as NSString).abbreviatingWithTildeInPath)")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary).lineLimit(1).truncationMode(.middle)
                if isRunning {
                    ProgressView(value: Double(model.progress.done), total: Double(max(model.progress.total, 1)))
                        .progressViewStyle(.linear)
                } else {
                    Text([set.mode.title, set.schedule.title, set.lastRun.map { "Last \($0.formatted(.relative(presentation: .named)))" } ?? "Never run"]
                        .joined(separator: " · ") + (set.lastSummary.map { " — \($0)" } ?? ""))
                        .font(AOMFont.caption)
                        .foregroundStyle(set.lastFailed ? AOMColor.dangerText : AOMColor.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            if isRunning {
                Button("Stop") { model.requestCancel() }
            } else {
                Button("Back Up Now") {
                    if set.lastRun == nil { confirmingFirst = set } else { model.run(set.id) }
                }
                .disabled(model.running != nil || BackupPlanner.problem(source: set.source, destination: set.destination) != nil)
                Menu {
                    Button("Edit…") { editing = set }
                    Button("Show Destination") { NSWorkspace.shared.open(URL(fileURLWithPath: set.destination)) }
                    Divider()
                    Button("Remove", role: .destructive) { model.sets.removeAll { $0.id == set.id } }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("More for \(set.name)")
            }
        }
        .aomContentCard(radius: AOMRadius.card, padding: AOMSpace.x3)
    }
}

private struct BackupSetEditor: View {
    @State var set: BackupSet
    let save: (BackupSet) -> Void
    let cancel: () -> Void

    var body: some View {
        let problem = BackupPlanner.problem(source: set.source, destination: set.destination)
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Backup Set").font(AOMFont.headline)
            Form {
                TextField("Name", text: $set.name)
                folderRow("Source", path: $set.source)
                folderRow("Destination", path: $set.destination)
                Picker("Copy", selection: $set.mode) {
                    ForEach(BackupSet.Mode.allCases) { Text($0.title).tag($0) }
                }
                Picker("Run", selection: $set.schedule) {
                    ForEach(BackupSet.Schedule.allCases) { Text($0.title).tag($0) }
                }
                if set.mode == .mirror {
                    Stepper("Keep SafetyNet \(set.safetyNetDays) days", value: $set.safetyNetDays, in: 1...90)
                }
            }
            if let problem, !set.source.isEmpty, !set.destination.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(AOMFont.callout).foregroundStyle(AOMColor.dangerText)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(set) }.keyboardShortcut(.defaultAction).disabled(problem != nil || set.name.isEmpty)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 520)
    }

    private func folderRow(_ title: String, path: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(path.wrappedValue.isEmpty ? "Not chosen" : (path.wrappedValue as NSString).abbreviatingWithTildeInPath)
                .foregroundStyle(AOMColor.textSecondary).lineLimit(1).truncationMode(.middle)
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path }
            }
        }
    }
}
