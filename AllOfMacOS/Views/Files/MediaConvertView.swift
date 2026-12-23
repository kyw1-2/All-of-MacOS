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

    @Published var jobs: [Job] = []
    @Published var presetID = ""
    @Published var running = false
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

    var presets: [MediaConverter.Preset] { kind.map(MediaConverter.presets) ?? [] }

    func add(_ urls: [URL]) {
        var seen = Set(jobs.map(\.source))
        for url in urls where MediaConverter.kind(of: url) != nil && seen.insert(url).inserted {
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

    var failedCount: Int { jobs.filter(\.failed).count }

    /// 9.0: takes one file off the list; never one a run is reading.
    func remove(_ id: UUID) {
        guard !running else { return }
        jobs.removeAll { $0.id == id }
        if !presets.contains(where: { $0.id == presetID }) { presetID = presets.first?.id ?? "" }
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
        let run = UUID()
        runID = run
        task = Task { [weak self] in
            // 7.53.7 (A37): each result goes to its file by ID, never to an
            // index that may name another file by then.
            for id in ids {
                if Task.isCancelled { break }
                guard let self, let source = self.jobs.first(where: { $0.id == id })?.source else { continue }
                do {
                    let output = try await self.convert(source, preset, Self.byTheHundredth { value in
                        Task { @MainActor [weak self] in self?.update(id, in: run) { $0.progress = value } }
                    })
                    let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                    self.update(id, in: run) {
                        // 7.53.8 (A39): one state at a time — a success is never also a failure.
                        $0.failed = false
                        $0.output = output
                        $0.progress = 1
                        $0.converted = size
                        $0.result = "\(output.lastPathComponent) · \(MediaConvertModel.change(from: $0.size, to: size))"
                    }
                } catch {
                    self.update(id, in: run) {
                        $0.failed = true
                        $0.result = error.localizedDescription
                    }
                }
            }
            guard let self, self.runID == run else { return }
            self.running = false
            self.task = nil
        }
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

    func stop() { task?.cancel(); task = nil; runID = UUID(); running = false }
}

/// 9.0: files as rows with their picture, their size and what the copy saved;
/// the format as chips; the whole window takes a drop. It was a bare list of
/// names under a pop-up.
struct MediaConvertView: View {
    @ObservedObject var model: MediaConvertModel
    @State private var targeted = false

    private var done: Int { model.jobs.filter { $0.output != nil }.count }
    private var pending: Int { model.jobs.filter { $0.output == nil && !$0.failed }.count }
    private var saved: Int64 { model.jobs.filter { $0.converted > 0 }.reduce(0) { $0 + max(0, $1.size - $1.converted) } }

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
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { model.add([url]) } }
                }
            }
            return true
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("convert.media", ["files": model.jobs.count, "presets": model.presets.count])
#endif
    }

    private var empty: some View {
        VStack(spacing: AOMSpace.x4) {
            HStack(spacing: AOMSpace.x3) {
                ForEach(["film", "photo", "waveform"], id: \.self) { AOMTitleMark($0, font: .system(size: AOMDisplaySize.glyph)) }
            }
            VStack(spacing: AOMSpace.x1) {
                Text("Drop videos, images or sounds").aomText(AOMFont.focus, AOMColor.text)
                Text("Copies go next to the originals, which stay as they are").aomText(AOMFont.body, AOMColor.textGuide)
            }
            Button("Add Files…") { addFiles() }.aomPrimaryButton().controlSize(.large)
        }
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var formats: some View {
        Group {
            if model.kind == nil {
                AOMNotice(.warning, "One kind at a time", detail: "Videos, sounds and images have different formats.") {
                    Button("Clear") { model.clear() }.disabled(model.running)
                }
            } else {
                HStack(spacing: AOMSpace.x3) {
                    Text("Convert to").aomText(AOMFont.section, AOMColor.text)
                    ScrollView(.horizontal) {
                        AOMChoiceChips("Convert to", values: model.presets.map(\.id), selection: $model.presetID) { id in
                            model.presets.first { $0.id == id }?.title ?? id
                        }
                    }
                    .scrollIndicators(.never)
                    .disabled(model.running)
                    AOMInfoButton("GIFs are made from clips of up to \(MediaConverter.gifMaxSeconds) seconds; macOS has no MP3 encoder, so sound converts to M4A, WAV or AIFF.", topic: "Convert Media")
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
            Text(statusText).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
            if model.running {
                Button("Stop") { model.stop() }
            } else {
                // 7.53.7 (A38): failures are tried again on purpose, not
                // left behind a Convert button that can't be pressed.
                if model.failedCount > 0 {
                    Button("Retry \(model.failedCount) Failed") { model.start(retryFailed: true) }
                        .disabled(model.presets.isEmpty)
                        .help("Converts the files that failed again")
                }
                Button("Convert") { model.start() }
                    .aomPrimaryButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.presets.isEmpty || pending == 0)
            }
        }
        .controlSize(.large)
        .padding(AOMSpace.x4)
        .background(AOMColor.surface)
        .overlay(alignment: .top) { AOMDivider() }
    }

    private var statusText: String {
        var parts = ["\(done) of \(model.jobs.count) converted"]
        if saved > 0 { parts.append("\(ByteCountFormatter.string(fromByteCount: saved, countStyle: .file)) saved") }
        return parts.aomMetaLine()
    }

    private func addFiles() {
        if let urls = AOMFileToolsLauncher.pick("Choose videos, sounds or images.", contentTypes: [.movie, .audio, .image],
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
        AOMToolWindows.shared.show("convert:" + UUID().uuidString, title: "Convert Media", size: NSSize(width: 680, height: 560),
                                   minSize: NSSize(width: 560, height: 440), autosave: "AOMConvertWindow") {
            MediaConvertView(model: model)
        }
    }
}
