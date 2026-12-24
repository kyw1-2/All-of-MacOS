import AOMCore
import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R1): the Convert Media window — files in, one preset,
/// copies next to the originals.
@MainActor
final class MediaConvertModel: ObservableObject {
    struct Job: Identifiable, Equatable {
        let id = UUID()
        let source: URL
        /// The original's bytes, read once when it was added.
        var size: Int64 = 0
        var progress: Double = 0
        /// The copy's bytes, once there is one.
        var converted: Int64 = 0
        var result: String?
        var output: URL?
        var failed = false
    }

    /// 9.4: what the window does with its files; Fit to a Size is the other.
    struct Work {
        var title = "Convert Media", choose = "Convert to", act = "Convert", acting = "Converting", done = "converted"
        var symbols = ["film", "photo", "waveform"], asks = "Drop videos, images or sounds"
        var types: [UTType] = [.movie, .audio, .image]
        var takes: (URL) -> Bool = { MediaConverter.kind(of: $0) != nil }
        var note = "GIFs are made from clips of up to \(MediaConverter.gifMaxSeconds) seconds; macOS has no MP3 encoder, so sound converts to M4A, WAV or AIFF."
        /// Nil: those of the files' one kind.
        var presets: [MediaConverter.Preset]?
        /// The row's words for a copy.
        var says: (Job, URL, Int64) -> String = { "\($1.lastPathComponent) · \(MediaConvertModel.change(from: $0.size, to: $2))" }
        /// A choice that is typed; nil: not one of its.
        var typed: ((String) -> MediaConverter.Preset?)?
        var chosen: (String) -> Void = { _ in }
    }

    /// Its window's.
    let key = "convert:" + UUID().uuidString
    let work: Work
    @Published private var typed: [MediaConverter.Preset] = []

    init(_ work: Work = Work()) { self.work = work }

    @Published var jobs: [Job] = []
    @Published var presetID = ""
    /// 9.3.1: what was dropped last and can't be converted; it was left out
    /// without a word.
    @Published private(set) var refused: [String] = []
    @Published private(set) var running = false
    /// 9.3 (U1): a run is a task, with its row over the buttons; it goes on when
    /// the window closes. It used to end with the file it was at.
    @Published private(set) var conversion: AOMJob?
    private var task: Task<Void, Never>?
    /// A stopped run cannot change a job or end a later run.
    private var runID = UUID()
    /// The converter; tests pass a stand-in.
    var convert: (URL, MediaConverter.Preset, @escaping @Sendable (Double) -> Void) async throws -> URL = {
        try await MediaConverter.convert($0, preset: $1, progress: $2)
    }

    /// The kind every file shares (presets differ per kind), or nil when mixed.
    var kind: MediaConverter.Kind? {
        guard let first = jobs.first, let kind = MediaConverter.kind(of: first.source) else { return nil }
        return jobs.dropFirst().allSatisfy { MediaConverter.kind(of: $0.source).map { $0 == kind } ?? true } ? kind : nil
    }

    var presets: [MediaConverter.Preset] { work.presets.map { typed + $0 } ?? kind.map(MediaConverter.presets) ?? [] }

    /// Takes what was typed as one more choice, and chooses it.
    func choose(_ text: String) -> Bool {
        guard let preset = work.typed?(text) else { return false }
        if !presets.contains(where: { $0.id == preset.id }) { typed = [preset] }
        presetID = preset.id
        return true
    }

    func add(_ urls: [URL]) {
        var seen = Set(jobs.map(\.source))
        refused = urls.filter { !work.takes($0) }.map(\.lastPathComponent)
        for url in urls where work.takes(url) && seen.insert(url).inserted {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            jobs.append(Job(source: url, size: size))
        }
        if !presets.contains(where: { $0.id == presetID }) { presetID = presets.first?.id ?? "" }
    }

    /// 7.53.7 (A38): the files a run takes — new ones, or with `retryFailed`
    /// only the ones that failed. A new run doesn't quietly retry failures.
    static func runIDs(_ jobs: [Job], retryFailed: Bool) -> [UUID] {
        jobs.filter { $0.output == nil && $0.failed == retryFailed }.map(\.id)
    }

    /// 9.0: takes one file off the list; never one a run is reading.
    func remove(_ id: UUID) {
        guard !running else { return }
        jobs.removeAll { $0.id == id }
        if !presets.contains(where: { $0.id == presetID }) { presetID = presets.first?.id ?? "" }
    }

    /// Pure: "“notes.txt” isn't a video, sound or image"; nil with none.
    nonisolated static func refusal(_ names: [String], takesDocuments: Bool = false) -> String? {
        guard let first = names.first else { return nil }
        let (one, many) = takesDocuments ? ("a picture, PDF, film or sound", "pictures, PDFs, films or sounds") : ("a video, sound or image", "videos, sounds or images")
        return names.count == 1 ? "“\(first)” isn't \(one)" : "\(names.count) files aren't \(many)"
    }

    /// Pure: "4.2 MB to 1.1 MB, 74 % smaller"; just the new size when it grew
    /// or nothing is known of the original.
    nonisolated static func change(from old: Int64, to new: Int64) -> String {
        let after = ByteCountFormatter.string(fromByteCount: new, countStyle: .file)
        guard old > 0, new > 0, new < old else { return after }
        let saved = Int(((1 - Double(new) / Double(old)) * 100).rounded())
        let before = ByteCountFormatter.string(fromByteCount: old, countStyle: .file)
        return saved > 0 ? "\(before) to \(after), \(saved) % smaller" : after
    }

    /// 7.53.7 (A37): the list can't be cleared under a running conversion.
    func clear() {
        guard !running else { return }
        jobs = []
        refused = []
        conversion?.dismiss()
        conversion = nil
    }

    func start(retryFailed: Bool = false) {
        guard let preset = presets.first(where: { $0.id == presetID }), !running else { return }
        let ids = Self.runIDs(jobs, retryFailed: retryFailed)
        guard !ids.isEmpty else { return }
        if retryFailed {
            for index in jobs.indices where ids.contains(jobs[index].id) {
                jobs[index].failed = false
                jobs[index].result = nil
                jobs[index].progress = 0
            }
        }
        running = true
        work.chosen(presetID)
        let run = UUID()
        runID = run
        conversion?.dismiss()
        let job = AOMJobs.shared.start(.convert, "\(work.act) \(AOMJobUnit.files.titled(ids.count))", AOMJobProgress(work.acting, total: Int64(ids.count)))
        job.onStop = { [weak self] in self?.task?.cancel() }
        job.onLetGo = { [weak self] in
            guard let self, self.runID == run else { return }
            self.runID = UUID()
            self.rest()
        }
        job.onOpen = { AOMFileToolsLauncher.show(self) }
        conversion = job
        let line = job.line, acting = work.acting
        task = Task {
            var tally = AOMJobTally(bytes: self.jobs.reduce(0) { $0 + (ids.contains($1.id) ? $1.size : 0) }, items: ids.count)
            // 7.53.7 (A37): each result goes to its file by ID, never to an
            // index that may name another file by then.
            for (number, id) in ids.enumerated() where !line.isStopped {
                guard let file = self.jobs.first(where: { $0.id == id }) else { continue }
                tally.next(file.size)
                let say: @Sendable (Double) -> Void = { [tally] value in
                    var tally = tally
                    tally.reach(value)
                    line.report(AOMJobProgress(acting, done: Int64(number + 1), total: Int64(ids.count), part: tally.part,
                                               detail: file.source.lastPathComponent))
                }
                say(0)
                do {
                    let output = try await self.convert(file.source, preset, Self.byTheHundredth { value in
                        say(value)
                        Task { @MainActor in self.update(id, in: run) { $0.progress = value } }
                    })
                    let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                    self.update(id, in: run) {
                        // 7.53.8 (A39): one state at a time — a success is never also a failure.
                        $0.failed = false
                        $0.output = output
                        $0.progress = 1
                        $0.converted = size
                        $0.result = self.work.says($0, output, size)
                    }
                } catch {
                    self.update(id, in: run) {
                        // Stopped in the middle of it: it waits, as before.
                        $0.progress = 0
                        guard !line.isStopped else { return }
                        $0.failed = true
                        $0.result = error.localizedDescription
                    }
                }
            }
            guard self.runID == run else { return }
            self.rest()
            let files = self.jobs.filter { ids.contains($0.id) }, made = files.compactMap(\.output)
            job.onRetry = { self.start(retryFailed: true) }
            if let first = made.first { job.showInFinder(made, in: first.deletingLastPathComponent()) }
            var end = AOMJobEnd.counted(made.count, of: files.count, self.work.done, isStopped: line.isStopped,
                                        failures: files.filter(\.failed).map { AOMJobFailure(id: $0.id.uuidString, $0.source.lastPathComponent, $0.result ?? "") })
            let saved = files.reduce(0) { $0 + ($1.converted > 0 ? max(0, $1.size - $1.converted) : 0) }
            if saved > 0 { end.summary += ", \(AOMJobUnit.bytes.count(saved)) saved" }
            job.end(end)
        }
    }

    private func rest() {
        running = false
        task = nil
    }

    /// Tells a file's progress when it has moved by a hundredth. 9.2 (re-review
    /// 04-28): a sound told every one of its buffers, and the whole window was
    /// drawn for each.
    nonisolated static func byTheHundredth(_ tell: @escaping @Sendable (Double) -> Void) -> @Sendable (Double) -> Void {
        let told = AOMLocked(0.0)
        return { value in
            let isNews = told.withValue { told in
                guard value >= told + 0.01 || (value >= 1 && told < 1) else { return false }
                told = value
                return true
            }
            if isNews { tell(value) }
        }
    }

    private func update(_ id: UUID, in run: UUID, _ change: (inout Job) -> Void) {
        // Progress can arrive even after this job finished and the run moved on.
        guard running, runID == run, let index = jobs.firstIndex(where: { $0.id == id }),
              jobs[index].output == nil, !jobs[index].failed else { return }
        change(&jobs[index])
    }
}

/// 9.0: files as rows with their picture, their size and what the copy saved;
/// the format as chips; the whole window takes a drop. It was a bare list of
/// names under a pop-up.
struct MediaConvertView: View {
    @ObservedObject var model: MediaConvertModel
    @State private var targeted = false
    @State private var typed = ""

    private var pending: Int { model.jobs.filter { $0.output == nil && !$0.failed }.count }

    var body: some View {
        VStack(spacing: 0) {
            if model.jobs.isEmpty {
                empty
            } else {
                formats
                ScrollView {
                    LazyVStack(spacing: AOMSpace.x2) { ForEach(model.jobs) { MediaConvertRow(job: $0, running: model.running) { model.remove($0) } } }
                        .padding(AOMSpace.x4)
                }
                .scrollIndicators(.aomQuiet)
                if let job = model.conversion { AOMJobFoot(job: job).background(AOMColor.surface) }
                bar
            }
        }
        .frame(minWidth: 560, minHeight: 440)
        .background(AOMColor.canvas)
        .aomButtonDefaults()
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    .strokeBorder(AOMColor.accent, lineWidth: 3).background(AOMColor.dropWash).padding(AOMSpace.x2).allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            // All of them at once: what can't be converted is said together.
            FilesDroppedURLs.load(providers) { model.add($0) }
            return true
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("convert.media", ["files": model.jobs.count, "presets": model.presets.count])
#endif
    }

    private var empty: some View {
        VStack(spacing: AOMSpace.x4) {
            HStack(spacing: AOMSpace.x3) {
                ForEach(model.work.symbols, id: \.self) { AOMTitleMark($0, font: .system(size: AOMDisplaySize.glyph)) }
            }
            VStack(spacing: AOMSpace.x1) {
                Text(model.work.asks).aomText(AOMFont.focus, AOMColor.text)
                Text("Copies go next to the originals, which stay as they are").aomText(AOMFont.body, AOMColor.textGuide)
                if let refusal = MediaConvertModel.refusal(model.refused, takesDocuments: model.work.types.contains(.pdf)) { Text(refusal).aomText(AOMFont.callout, AOMColor.warningText) }
            }
            Button("Add Files…") { addFiles() }.aomPrimaryButton().controlSize(.large)
        }
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var formats: some View {
        Group {
            if model.presets.isEmpty {
                AOMNotice(.warning, "One kind at a time", detail: "Videos, sounds and images have different formats.") {
                    Button("Clear") { model.clear() }.disabled(model.running)
                }
            } else {
                HStack(spacing: AOMSpace.x3) {
                    Text(model.work.choose).aomText(AOMFont.section, AOMColor.text)
                    ScrollView(.horizontal) {
                        AOMChoiceChips(model.work.choose, values: model.presets.map(\.id), selection: $model.presetID) { id in
                            model.presets.first { $0.id == id }?.title ?? id
                        }
                    }
                    .scrollIndicators(.never)
                    .disabled(model.running)
                    if model.work.typed != nil {
                        TextField("Other, MB", text: $typed)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 92)
                            .disabled(model.running)
                            .onSubmit { if model.choose(typed) { typed = "" } else { NSSound.beep() } }
                            .accessibilityLabel("Another size in megabytes")
                    }
                    AOMInfoButton(model.work.note, topic: model.work.title)
                }
            }
        }
        .padding(.horizontal, AOMSpace.x4)
        .padding(.top, AOMSpace.x4)
    }

    private var bar: some View {
        HStack(spacing: AOMSpace.x2) {
            Button("Add…") { addFiles() }
            Button("Clear") { model.clear() }.disabled(model.running)
            Spacer(minLength: AOMSpace.x2)
            if let refusal = MediaConvertModel.refusal(model.refused, takesDocuments: model.work.types.contains(.pdf)) {
                Text(refusal).aomText(AOMFont.callout, AOMColor.warningText).lineLimit(1).truncationMode(.middle).help(refusal)
            } else {
                Text(all).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
            }
            // 7.53.7 (A38): it takes the new files; those that failed are tried
            // again from the task's row.
            Button(model.work.act) {
                if !typed.isEmpty { guard model.choose(typed) else { NSSound.beep(); return } }
                typed = ""
                model.start()
            }
                .aomPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(model.presets.isEmpty || pending == 0 || model.running)
                .help(pending == 0 && !model.running ? "Every file here has been tried. Clear the list to start over." : "Saves a copy of each file next to it")
        }
        .controlSize(.large)
        .padding(AOMSpace.x4)
        .background(AOMColor.surface)
        .overlay(alignment: .top) { AOMDivider() }
    }

    private var all: String {
        [AOMJobUnit.files.count(Int64(model.jobs.count)), AOMJobUnit.bytes.count(model.jobs.reduce(0) { $0 + $1.size })].aomMetaLine()
    }

    private func addFiles() {
        if let urls = AOMFileToolsLauncher.pick("Choose the files to make copies of.", contentTypes: model.work.types,
                                                multiple: true) { model.add(urls) }
    }
}

private struct MediaConvertRow: View {
    let job: MediaConvertModel.Job
    let running: Bool
    let remove: (UUID) -> Void
    @State private var picture: NSImage?

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            Group {
                if let picture { Image(nsImage: picture).resizable().scaledToFill() } else { Image(nsImage: AOMIconCache.file(job.source.path)).resizable().scaledToFit() }
            }
            .frame(width: AOMSpace.x12, height: AOMSpace.x10)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(job.source.lastPathComponent).aomText(AOMFont.headline, AOMColor.text).lineLimit(1).truncationMode(.middle)
                if running, job.output == nil, !job.failed, job.progress > 0 {
                    ProgressView(value: job.progress).controlSize(.small)
                } else {
                    Text(job.result ?? (job.size > 0 ? ByteCountFormatter.string(fromByteCount: job.size, countStyle: .file) : "Waiting"))
                        .aomText(AOMFont.callout, job.failed ? AOMColor.warningText : AOMColor.textGuide)
                        .lineLimit(1).truncationMode(.middle).help(job.result ?? "")
                }
            }
            Spacer(minLength: AOMSpace.x2)
            if let output = job.output {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(AOMColor.success).accessibilityLabel("Converted")
                Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
            } else if job.failed {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AOMColor.warning).accessibilityLabel("Failed")
            } else if !running {
                AOMIconButton("xmark", label: "Remove \(job.source.lastPathComponent)") { remove(job.id) }
            }
        }
        .padding(AOMSpace.x3)
        .aomCardBackground()
        .task(id: job.source) {
            let request = QLThumbnailGenerator.Request(fileAt: job.source, size: CGSize(width: AOMSpace.x12, height: AOMSpace.x10),
                                                       scale: 2, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}

extension AOMFileToolsLauncher {
    /// 7.29: the Convert Media window, optionally with files in it.
    static func convertMedia(_ urls: [URL] = []) {
        let model = MediaConvertModel()
        model.add(urls)
        show(model)
    }

    /// A window for it, or the one it has.
    static func show(_ model: MediaConvertModel) {
        AOMToolWindows.shared.show(model.key, title: model.work.title, size: NSSize(width: 680, height: 560),
                                   minSize: NSSize(width: 560, height: 440), autosave: "AOMConvertWindow") {
            MediaConvertView(model: model)
        }
    }
}
