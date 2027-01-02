import AOMCore
import AppKit
import SwiftUI

@MainActor
enum AOMEjectDiagnosticsWindow {
    static func show() {
        AOMToolWindows.shared.show("eject-diagnostics", title: "Eject Disks", size: NSSize(width: 660, height: 460),
                                   minSize: NSSize(width: 480, height: 350), autosave: "AOMEjectDiagnosticsWindow") {
            EjectDiagnosticsView()
        }
    }
}

private struct EjectDiagnosticsView: View {
    struct Receipt {
        let outcome: EjectDiagnostics.Outcome
        let at: Date
        let related: String?
    }

    @State private var targets: [EjectDiagnostics.Target] = []
    @State private var receipts: [String: Receipt] = [:]
    @State private var invalidated = Set<String>()
    @State private var loading = true
    @State private var working = false
    @State private var visible = true
    @State private var confirmsAll = false
    @State private var generation = 0

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Eject external disks").aomText(AOMFont.section, AOMColor.text)
            Text("If macOS refuses, see what it reported and whether an identified AOM transfer or backup includes the disk. No apps are quit and no eject is forced.").aomText(AOMFont.callout, AOMColor.textGuide)
            if loading {
                ProgressView("Reading mounted volumes…")
            } else if targets.isEmpty {
                Text("No identifiable ejectable volume was found.").aomText(AOMFont.body, AOMColor.textGuide)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        ForEach(targets) { target in
                            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                                HStack {
                                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                                        Text(target.name).aomText(AOMFont.headline, AOMColor.text)
                                        Text(target.url.path + " · " + ByteCountFormatter.string(fromByteCount: target.available, countStyle: .file) + " free")
                                            .aomText(AOMFont.caption, AOMColor.textGuide)
                                    }
                                    Spacer()
                                    if receipts[target.id]?.outcome.succeeded == true {
                                        Label("Ejected", systemImage: "checkmark.circle").aomText(AOMFont.callout, AOMColor.text)
                                    } else {
                                        Button(receipts[target.id] == nil ? "Eject" : "Retry") { eject([target]) }
                                            .disabled(working || invalidated.contains(target.id))
                                    }
                                }
                                if let receipt = receipts[target.id] {
                                    Text(receipt.outcome.detail).aomText(AOMFont.callout, AOMColor.text)
                                    Text("Checked " + receipt.at.formatted(date: .omitted, time: .shortened)).aomText(AOMFont.caption, AOMColor.textGuide)
                                    if !receipt.outcome.succeeded {
                                        Text(receipt.related ?? "No matching active AOM transfer or backup was identified. The app or process blocking eject is unknown.")
                                            .aomText(AOMFont.callout, AOMColor.textGuide)
                                        Button("Open AOM Tasks") { AOMJobList.open() }
                                    }
                                }
                                if invalidated.contains(target.id), receipts[target.id]?.outcome.succeeded != true {
                                    Text("The mount changed. Refresh before trying again.").aomText(AOMFont.caption, AOMColor.warningText)
                                }
                            }
                            Divider()
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Refresh") { refresh() }.disabled(loading || working)
                Link("Apple eject help", destination: URL(string: "https://support.apple.com/guide/mac-help/mh27076/mac")!)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Eject All…") { confirmsAll = true }
                    .disabled(working || loading || eligible.isEmpty)
            }
        }
        .padding(AOMSpace.x4)
        .onAppear { visible = true; refresh() }
        .onDisappear { visible = false; generation += 1 }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { note in changedMount(note) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { note in changedMount(note) }
        .alert("Eject the remaining listed volumes?", isPresented: $confirmsAll) {
            Button("Cancel", role: .cancel) {}
            Button("Eject Listed Volumes") { eject(eligible) }
        } message: { Text("Only the listed, still-identical volumes will be attempted. macOS can refuse an eject.") }
    }

    private var eligible: [EjectDiagnostics.Target] {
        targets.filter { !invalidated.contains($0.id) && receipts[$0.id]?.outcome.succeeded != true }
    }

    private func changedMount(_ note: Notification) {
        if let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL {
            invalidated.insert(volume.standardizedFileURL.path)
        } else {
            invalidated.formUnion(targets.map(\.id))
        }
    }

    private func refresh() {
        generation += 1
        let ticket = generation
        loading = true; invalidated = []; receipts = [:]
        Task {
            let found = await Task.detached(priority: .utility) { EjectDiagnostics.targets() }.value
            guard visible, generation == ticket else { return }
            targets = found
            loading = false
        }
    }

    private func relatedJobs(_ target: EjectDiagnostics.Target) -> String? {
        let related = AOMJobs.shared.all.filter { job in
            !job.state.isEnded && job.activeFileLocations.contains { EjectDiagnostics.includes($0, in: target.url) }
        }
        guard !related.isEmpty else { return nil }
        let transfers = related.filter { $0.kind == .transfer }.count
        let backups = related.filter { $0.kind == .backup }.count
        return "AOM identified \(transfers) active transfer(s) and \(backups) active backup(s) with a selected path under this mount. This is not proof of an open handle or actual physical disk. Wait for the tasks or inspect them, then retry."
    }

    private func eject(_ selection: [EjectDiagnostics.Target]) {
        guard !working, !loading else { return }
        working = true
        let ticket = generation
        Task {
            for target in selection {
                guard visible, generation == ticket else { break }
                guard !invalidated.contains(target.id) else {
                    receipts[target.id] = Receipt(outcome: .changed, at: Date(), related: nil)
                    continue
                }
                let evidenceAtStart = relatedJobs(target)
                let result = await Task.detached(priority: .userInitiated) {
                    EjectDiagnostics.attempt(target, eject: { try NSWorkspace.shared.unmountAndEjectDevice(at: $0) })
                }.value
                guard visible, generation == ticket else { break }
                receipts[target.id] = Receipt(outcome: result, at: Date(),
                                               related: relatedJobs(target) ?? evidenceAtStart.map { "At the start of the attempt: " + $0 + " The task may have ended since then." })
            }
            if visible, generation == ticket { working = false }
        }
    }
}
