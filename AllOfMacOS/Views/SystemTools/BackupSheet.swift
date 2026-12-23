import AOMCore
import AppKit
import SwiftUI

/// 7.25: System Tools › Storage › Backups.
struct BackupSheet: View {
    @ObservedObject var model: BackupModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing: BackupSet?
    @State private var confirmingFirst: BackupSet?
    /// Why a set can't run, looked up when the folders change.
    @State private var problems: [UUID: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Backups").font(AOMFont.title)
                    Text("Copy a folder to another folder or disk: only what changed, checked afterwards.")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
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
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                Spacer()
                Button("Done") { dismiss() }.aomPrimaryButton().keyboardShortcut(.defaultAction)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 620)
        .task(id: model.sets.map { [$0.id.uuidString, $0.source, $0.destination] }) {
            problems = await BackupPlanner.problems(in: model.sets)
        }
        .aomSheet(item: $editing) { set in
            BackupSetEditor(set: set) { saved in
                model.store(saved)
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

    /// When a scheduled set that didn't run is tried again.
    private func nextTry(of set: BackupSet) -> String? {
        guard set.schedule != .manual, let date = set.waitsUntil, date > Date() else { return nil }
        return "Runs again \(date.formatted(.relative(presentation: .named)))"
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
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                if isRunning, model.progress.total > 0 {
                    ProgressView(value: Double(model.progress.done), total: Double(model.progress.total))
                        .progressViewStyle(.linear)
                } else if isRunning {
                    Text(model.progress.done > 0 ? "Reading \(model.progress.done.formatted()) items…" : "Reading…")
                        .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                } else {
                    Text([set.mode.title, set.schedule.title, set.lastRun.map { "Last \($0.formatted(.relative(presentation: .named)))" } ?? "Never run"]
                        .aomMetaLine() + (set.lastSummary.map { ". \($0)" } ?? "") + (nextTry(of: set).map { ". \($0)" } ?? ""))
                        .aomText(AOMFont.caption, set.lastFailed ? AOMColor.dangerText : AOMColor.textGuide)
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
                .disabled(model.running != nil || problems[set.id] != nil)
                AOMIconMenu(label: "More for \(set.name)") {
                    Button("Edit…") { editing = set }
                    Button("Show Destination") { NSWorkspace.shared.open(URL(fileURLWithPath: set.destination)) }
                    Divider()
                    Button("Remove", role: .destructive) { model.sets.removeAll { $0.id == set.id } }
                }
            }
        }
        .aomContentCard(radius: AOMRadius.card, padding: AOMSpace.x3)
    }
}

private struct BackupSetEditor: View {
    @State var set: BackupSet
    let save: (BackupSet) -> Void
    let cancel: () -> Void
    /// What `BackupPlanner` said of the two folders it was asked about.
    @State private var checked: (folders: [String], problem: String?)?

    var body: some View {
        let folders = [set.source, set.destination]
        let problem = checked?.folders == folders ? checked?.problem : nil
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Backup Set").font(AOMFont.headline)
            Form {
                TextField("Name", text: $set.name)
                folderRow("Source", path: $set.source)
                folderRow("Destination", path: $set.destination)
                AOMPicker("Copy", selection: $set.mode, BackupSet.Mode.allCases) { Text($0.title).tag($0) }
                AOMPicker("Run", selection: $set.schedule, BackupSet.Schedule.allCases) { Text($0.title).tag($0) }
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
                Button("Save") { save(set) }.aomPrimaryButton().keyboardShortcut(.defaultAction)
                    .disabled(checked?.folders != folders || problem != nil || set.name.isEmpty)
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 520)
        .task(id: folders) {
            let problem = await BackupPlanner.problems(in: [set])[set.id]
            if !Task.isCancelled { checked = (folders, problem) }
        }
    }

    private func folderRow(_ title: String, path: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(path.wrappedValue.isEmpty ? "Not chosen" : (path.wrappedValue as NSString).abbreviatingWithTildeInPath)
                .foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
            Button("Choose…") {
                let panel = AOMFilePicker.open(files: false, folders: true, createsFolders: true)
                if AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url { path.wrappedValue = url.path }
            }
        }
    }
}
