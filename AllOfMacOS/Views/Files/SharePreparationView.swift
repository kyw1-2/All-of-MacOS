import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Do not let a detached file operation outlive cancellation of its requesting view.
enum SharePreparationWork {
    static func run<T: Sendable>(_ operation: @escaping @Sendable () -> T) async -> T {
        let work = Task.detached(priority: .userInitiated, operation: operation)
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
}

struct SharePreparationView: View {
    let snapshot: SubmissionCheck.Snapshot
    let rules: SubmissionCheck.Rules
    let close: () -> Void

    @State private var entries: [ShareMetadataReview.Entry] = []
    @State private var selected = Set<UUID>()
    @State private var results: [UUID: Result<ShareMetadataReview.Output, Error>] = [:]
    @State private var working = true
    @State private var task: Task<Void, Never>?
    @State private var choosing = false
    @State private var live = false
    @State private var message: String?

    private var outputs: [ShareMetadataReview.Output] {
        results.values.compactMap { try? $0.get() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Prepare Sharing Copies").font(AOMFont.headline)
            Text("Make NEW full-size PNG files from selected static images. Known location, time and device metadata is checked after encoding. Originals stay unchanged. No files are sent.").font(AOMFont.body)
            Text("Image content (text, faces), custom or unrecognized metadata and ICC profiles are not certified private. Documents, video, animated and unavailable files are not converted. PNG copies may be larger or differ in HDR/color. The selected folder may sync through macOS.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            if working { ProgressView("Working…").controlSize(.small) }
            List(entries) { entry in
                VStack(alignment: .leading, spacing: 3) {
                    Toggle(entry.item.name, isOn: Binding(get: { selected.contains(entry.id) }, set: {
                        if $0 { selected.insert(entry.id) } else { selected.remove(entry.id) }
                    })).disabled(!entry.eligible || working || choosing)
                    if let facts = entry.facts {
                        let tags = facts.knownTags.isEmpty ? "No known tags found" : facts.knownTags.joined(separator: ", ")
                        Text("\(facts.width) × \(facts.height) · \(tags)").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    if let problem = entry.problem {
                        Text(problem).font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                    }
                    if let result = results[entry.id] {
                        switch result {
                        case .success(let output):
                            Text("Saved \(output.url.lastPathComponent) · \(SubmissionCheck.size(Int64(output.bytes))) · known tags not found")
                                .font(AOMFont.caption).foregroundStyle(AOMColor.successText)
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([output.url]) }
                                .buttonStyle(.borderless)
                        case .failure(let error):
                            Text(error.localizedDescription).font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                        }
                    }
                }.padding(.vertical, 3)
            }.listStyle(.inset)
            if !outputs.isEmpty {
                let bytes = outputs.reduce(Int64(0)) { $0 + Int64($1.bytes) }
                Text("\(outputs.count) new copies · \(SubmissionCheck.size(bytes)) total").font(AOMFont.body.weight(.medium))
                if let total = rules.total, bytes > total { Text("Copies exceed the original total limit.").foregroundStyle(AOMColor.warningText) }
                if let each = rules.each, outputs.contains(where: { Int64($0.bytes) > each }) { Text("Some copies exceed the per-file limit.").foregroundStyle(AOMColor.warningText) }
                if let count = rules.count, outputs.count > count { Text("Too many copies for the original count limit.").foregroundStyle(AOMColor.warningText) }
                if let kinds = rules.kinds, !kinds.contains(where: { $0.lowercased() == "png" }) { Text("PNG is not among the original accepted types.").foregroundStyle(AOMColor.warningText) }
            }
            if let message { Text(message).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide) }
            HStack {
                Button(working ? "Stop" : "Close") { if working { task?.cancel(); close() } else { close() } }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Choose Folder & Make Copies…") { chooseFolder() }
                    .aomPrimaryButton()
                    .disabled(working || choosing || selected.isEmpty)
            }
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: 540, idealWidth: 620, minHeight: 460)
        .task {
            let items = snapshot.items
            guard items.count <= SubmissionCheck.most else {
                working = false; message = "Too many files. Review a smaller selection."; return
            }
            let found = await SharePreparationWork.run {
                let mounts = SubmissionInspector.Mounts.now()
                return items.map { item in autoreleasepool { ShareMetadataReview.inspect(item, mounts: mounts) } }
            }
            guard !Task.isCancelled else { return }
            entries = found
            selected = Set(found.filter(\.eligible).map(\.id))
            working = false
        }
        .onAppear { live = true }
        .onChange(of: snapshot) { _, _ in
            live = false; task?.cancel(); close()
        }
        .onDisappear { live = false; task?.cancel() }
    }

    private func chooseFolder() {
        choosing = true
        let picked = entries.filter { selected.contains($0.id) && $0.eligible }
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: false, createsFolders: true,
                                       title: "Where to Save Sharing Copies", message: "Only new PNG copies are written. Existing files will not be replaced.", prompt: "Make Copies")
        AOMOverlayActivation.begin(panel) { response in
            choosing = false
            guard live, response == .OK, let folder = panel.url, let destination = ShareMetadataReview.Stamp.at(folder) else { return }
            working = true
            results = [:]
            message = nil
            task = Task { @MainActor in
                defer { working = false }
                for entry in picked {
                    guard !Task.isCancelled else { message = "Stopped. Copies already made are kept."; return }
                    let result = await SharePreparationWork.run {
                        Result { try ShareMetadataReview.prepare(entry, folder: folder, destination: destination) }
                    }
                    guard !Task.isCancelled else { return }
                    results[entry.id] = result
                }
                message = "Results above refer only to the copies made. Review them before sharing."
            }
        }
    }
}

/// Inspect the actual editor revision. Weak redactions do not hide content
/// from the advisory scan. No annotations, clipboard or project are changed.
struct AnnotationSharePreparationView: View {
    /// The picture as it was when the sheet opened: a value of its own, read on one background task.
    private struct Held: @unchecked Sendable { let document: AnnotationDocument }

    let scan: AnnotationPrivacyScan
    let name: String
    let approval: AOMCancelFlag
    let isCurrent: @MainActor () -> Bool
    let close: () -> Void

    @State private var image: CGImage?
    @State private var looking = true
    @State private var writing = false
    @State private var choosing = false
    @State private var live = false
    @State private var advisory = "Checking the current export…"
    @State private var result: ShareMetadataReview.Output?
    @State private var problem: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Prepare Sharing Copy").font(AOMFont.headline)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: 560, maxHeight: 260)
                    .accessibilityLabel("Preview of the current flattened image")
            }
            if looking || writing { ProgressView(writing ? "Saving…" : "Checking…").controlSize(.small) }
            Text(advisory).font(AOMFont.body)
            Text("This advisory can miss private text and faces. Weak blur or pixelation is not considered secure; inspect the preview yourself. Go back to Hide Private Info or Cover Faces to edit.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            Text("A new flattened PNG is made and checked for known metadata. The editable image and project stay untouched. Nothing is shared automatically.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            if let problem { Text(problem).foregroundStyle(AOMColor.warningText) }
            if let result {
                HStack { Text("Saved \(result.url.lastPathComponent) · \(SubmissionCheck.size(Int64(result.bytes)))").foregroundStyle(AOMColor.successText)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result.url]) } }
            }
            HStack {
                Button("Close") { approval.set(); task?.cancel(); close() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Choose Folder & Make PNG…") { chooseFolder() }.aomPrimaryButton()
                    .disabled(looking || writing || choosing || image == nil || !isCurrent())
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: 590)
        .task {
            let held = Held(document: scan.document)
            let scale = scan.scale
            let rendered = await SharePreparationWork.run { held.document.renderFlat(objects: held.document.objects, scale: scale) }
            guard !Task.isCancelled, isCurrent(), let rendered else {
                looking = false; advisory = "The image could not be checked or changed. Close and try again."; return
            }
            image = rendered
            guard let inspect = await scan.render(), !Task.isCancelled, isCurrent() else {
                looking = false; image = nil; advisory = "The current revision could not be inspected."; return
            }
            var observations: [String] = []
            do {
                let lines = try await TextRecognitionService.recognizeWithLayout(inspect)
                let found = SensitiveTextScanner.privateLines(lines.map(\.text))
                observations.append("\(found.count) potentially private text line(s)")
            } catch { observations.append("Text inspection unavailable") }
            guard !Task.isCancelled, isCurrent() else { image = nil; looking = false; return }
            do {
                observations.append("\(try await FaceFinder.faces(in: inspect).count) face(s) found")
            } catch { observations.append("Face inspection unavailable") }
            guard !Task.isCancelled, isCurrent() else { image = nil; looking = false; return }
            advisory = observations.joined(separator: " · ")
            looking = false
        }
        .onReceive(AOMScreenUse.shared.$isInUse) { active in
            if !active { approval.set(); image = nil; task?.cancel(); close() }
        }
        .onAppear { live = true }
        .onDisappear { live = false; approval.set(); task?.cancel() }
    }

    private func chooseFolder() {
        guard let image, isCurrent() else { return }
        choosing = true
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: false, createsFolders: true,
                                       message: "A new flattened PNG will be saved. The project remains unchanged.", prompt: "Make Copy")
        AOMOverlayActivation.begin(panel) { response in
            choosing = false
            guard live, response == .OK, isCurrent(), let folder = panel.url,
                  let destination = ShareMetadataReview.Stamp.at(folder) else { return }
            writing = true
            problem = nil
            task = Task { @MainActor in
                defer { writing = false }
                let encoded = await SharePreparationWork.run { Result { try ShareMetadataReview.png(image) } }
                guard !Task.isCancelled, isCurrent() else { problem = "Image changed; review again."; return }
                let name = self.name, approval = self.approval
                do {
                    let data = try encoded.get()
                    // The modal editor is not accepting edits; closing/locking
                    // cancels the worker before its final no-replace publish.
                    let written = await SharePreparationWork.run {
                        Result { try ShareMetadataReview.publish(data, image: image, name: name, folder: folder, destination: destination, stillCurrent: { !approval.isSet }) }
                    }
                    guard !Task.isCancelled, isCurrent() else { return }
                    result = try written.get()
                } catch { problem = error.localizedDescription }
            }
        }
    }
}

@MainActor
enum SharePreparationWindow {
    static func pick() {
        guard let files = AOMFileToolsLauncher.pick("Choose images to prepare new sharing copies.", contentTypes: [.image], multiple: true),
              !files.isEmpty else { return }
        guard files.count <= SubmissionCheck.most else {
            GestureHUD.shared.show(title: "Choose Fewer Files", detail: "At most \(SubmissionCheck.most) images can be reviewed at once.")
            return
        }
        let snapshot = SubmissionCheck.Snapshot(shelfID: nil, items: files.map { .init(id: UUID(), url: $0) })
        let key = "sharing-copies-" + UUID().uuidString
        AOMToolWindows.shared.show(key, title: "Prepare Sharing Copies", size: NSSize(width: 620, height: 550),
                                   minSize: NSSize(width: 540, height: 460), autosave: "AOMSharePreparation") {
            SharePreparationView(snapshot: snapshot, rules: .init()) { AOMToolWindows.shared.close(key) }
        }
    }
}
