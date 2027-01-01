import AOMCore
import AppKit
import SwiftUI

/// 7.25: System Tools › Storage › Backups.
struct BackupSheet: View {
    @ObservedObject var model: BackupModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @StateObject private var toast = AOMToastModel()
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
        .aomToast(toast)
        .onDisappear { model.windowClosed() }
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
        let job = model.jobs[set.id]
        return HStack(spacing: AOMSpace.x3) {
            Image(systemName: set.mode == .mirror ? "arrow.triangle.2.circlepath" : "externaldrive.badge.plus")
                .font(AOMFont.title).foregroundStyle(AOMColor.accent).frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(set.name).font(AOMFont.body.weight(.medium))
                Text("\((set.source as NSString).abbreviatingWithTildeInPath) → \((set.destination as NSString).abbreviatingWithTildeInPath)")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                if let job { AOMJobFoot(job: job, isStatusLine: false) { story(of: set) } } else { story(of: set) }
                // 9.3.1: "Back Up Now" was dimmed without a word.
                if job == nil, let problem = problems[set.id] {
                    Text(problem).aomText(AOMFont.caption, AOMColor.dangerText)
                }
            }
            Spacer(minLength: 0)
            // One that had trouble offers to try that again.
            if job == nil {
                Button("Back Up Now") {
                    if set.lastRun == nil { confirmingFirst = set } else { model.run(set.id) }
                }
                .disabled(problems[set.id] != nil)
            }
            if !model.isBusy(set.id) {
                AOMIconMenu(label: "More for \(set.name)") {
                    Button("Edit…") { editing = set }
                    Button("Show Destination") { showDestination(of: set) }
                    Divider()
                    Button("Remove", role: .destructive) { remove(set) }
                }
            }
        }
        .aomCard(padding: AOMSpace.x3)
    }

    /// 9.3.1: with the disk unplugged nothing happened.
    private func showDestination(of set: BackupSet) {
        guard !NSWorkspace.shared.open(URL(fileURLWithPath: set.destination)) else { return }
        let reason = !BackupPlanner.isConnected(set.destination) ? "Its disk isn't connected"
            : set.lastRun == nil ? "The first backup makes this folder" : "The folder isn't there. The next backup makes it again."
        toast.show(reason, tone: .warning)
    }

    /// 9.3.1: with Undo. Folders and a schedule went at one wrong click.
    private func remove(_ set: BackupSet) {
        guard let place = model.sets.firstIndex(where: { $0.id == set.id }) else { return }
        AOMDelete.now("Remove Backup", said: "Removed “\(set.name)”. Its copies stay where they are.",
                      undoManager: undoManager, toast: toast,
                      perform: { [model] in model.sets.removeAll { $0.id == set.id } },
                      revert: { [model] in
                          guard !model.sets.contains(where: { $0.id == set.id }) else { return }
                          model.sets.insert(set, at: min(place, model.sets.count))
                      })
    }

    /// "Mirror, every day, last yesterday. 12 copied …"
    private func story(of set: BackupSet) -> some View {
        Text([set.mode.title, set.schedule.title, set.lastRun.map { "Last \($0.formatted(.relative(presentation: .named)))" } ?? "Never run"]
            .aomMetaLine() + (set.lastSummary.map { ". \($0)" } ?? "") + (nextTry(of: set).map { ". \($0)" } ?? ""))
            .aomText(AOMFont.caption, set.lastFailed ? AOMColor.dangerText : AOMColor.textGuide)
            .lineLimit(2)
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
                TextField("Name", text: $set.name).focused($nameFocused)
                folderRow("Source", path: $set.source)
                folderRow("Destination", path: $set.destination)
                AOMPicker("Copy", selection: $set.mode, BackupSet.Mode.allCases) { Text($0.title).tag($0) }
                AOMPicker("Run", selection: $set.schedule, BackupSet.Schedule.allCases) { Text($0.title).tag($0) }
                if set.mode == .mirror {
                    Stepper("Keep SafetyNet \(set.safetyNetDays) day\(set.safetyNetDays == 1 ? "" : "s")", value: $set.safetyNetDays, in: 1...90)
                }
            }
            if let problem, !set.source.isEmpty, !set.destination.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(AOMFont.callout).foregroundStyle(AOMColor.dangerText)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                AOMSaveButton(missing: missing(problem, isChecked: checked?.folders == folders)) { save(set) }
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 520)
        .task(id: folders) {
            let problem = await BackupPlanner.problems(in: [set])[set.id]
            if !Task.isCancelled { checked = (folders, problem) }
        }
    }

    @FocusState private var nameFocused: Bool

    private func missing(_ problem: String?, isChecked: Bool) -> [AOMSaveButton.Missing] {
        var missing: [AOMSaveButton.Missing] = []
        if set.name.aomIsBlank { missing.append(.init(message: "Give the backup a name.") { nameFocused = true }) }
        if set.source.isEmpty { missing.append(.init(message: "Choose the source folder.") { choose($set.source) }) }
        if set.destination.isEmpty { missing.append(.init(message: "Choose the destination folder.") { choose($set.destination) }) }
        guard missing.isEmpty else { return missing }
        if let problem { return [.init(message: problem)] }
        return isChecked ? [] : [.init(message: "Checking the two folders…")]
    }

    private func choose(_ path: Binding<String>) {
        let panel = AOMFilePicker.open(files: false, folders: true, createsFolders: true)
        if AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url { path.wrappedValue = url.path }
    }

    private func folderRow(_ title: String, path: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(path.wrappedValue.isEmpty ? "Not chosen" : (path.wrappedValue as NSString).abbreviatingWithTildeInPath)
                .foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
            Button("Choose…") { choose(path) }
        }
    }
}
