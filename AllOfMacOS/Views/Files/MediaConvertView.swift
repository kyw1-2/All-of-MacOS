import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R1): the Convert Media window — files in, one preset,
/// copies next to the originals.
@MainActor
final class MediaConvertModel: ObservableObject {
    struct Job: Identifiable, Equatable {
        let id = UUID()
        let source: URL
        var progress: Double = 0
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
            jobs.append(Job(source: url))
        }
        if !presets.contains(where: { $0.id == presetID }) { presetID = presets.first?.id ?? "" }
    }

    /// 7.53.7 (A38): the files a run takes — new ones, or with `retryFailed`
    /// only the ones that failed. A new run doesn't quietly retry failures.
    static func runIDs(_ jobs: [Job], retryFailed: Bool) -> [UUID] {
        jobs.filter { $0.output == nil && $0.failed == retryFailed }.map(\.id)
    }

    var failedCount: Int { jobs.filter(\.failed).count }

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
                    let output = try await self.convert(source, preset) { value in
                        Task { @MainActor [weak self] in self?.update(id, in: run) { $0.progress = value } }
                    }
                    let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                    self.update(id, in: run) {
                        // 7.53.8 (A39): one state at a time — a success is never also a failure.
                        $0.failed = false
                        $0.output = output
                        $0.progress = 1
                        $0.result = "\(output.lastPathComponent) · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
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

    private func update(_ id: UUID, in run: UUID, _ change: (inout Job) -> Void) {
        // Progress can arrive even after this job finished and the run moved on.
        guard running, runID == run, let index = jobs.firstIndex(where: { $0.id == id }),
              jobs[index].output == nil, !jobs[index].failed else { return }
        change(&jobs[index])
    }

    func stop() { task?.cancel(); task = nil; runID = UUID(); running = false }
}

struct MediaConvertView: View {
    @ObservedObject var model: MediaConvertModel

    var body: some View {
        AOMToolScaffold(focus: focus, detail: focusDetail,
                        help: "Copies go next to the originals, which stay as they are. GIFs are made from clips of up to \(MediaConverter.gifMaxSeconds) seconds; macOS has no MP3 encoder, so sound converts to M4A, WAV or AIFF.",
                        helpTopic: "Convert Media", showsStatus: !model.jobs.isEmpty) {
            Button("Add…") { addFiles() }
            Button("Clear") { model.clear() }.disabled(model.jobs.isEmpty || model.running)
            Spacer(minLength: AOMSpace.x2)
            Picker("Convert to", selection: $model.presetID) {
                ForEach(model.presets) { Text($0.title).tag($0.id) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(model.presets.isEmpty || model.running)
            if model.running {
                Button("Stop") { model.stop() }
            } else {
                // 7.53.7 (A38): failures are tried again on purpose, not
                // left behind a Convert button that can't be pressed.
                if failed > 0 {
                    Button("Retry \(failed) Failed") { model.start(retryFailed: true) }
                        .disabled(model.presets.isEmpty)
                        .help("Converts the files that failed again")
                }
                Button("Convert") { model.start() }
                    .buttonStyle(AOMPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.presets.isEmpty || pending == 0)
            }
        } content: {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if model.kind == nil, !model.jobs.isEmpty {
                    AOMNotice(.warning, "One kind at a time", detail: "Videos, sounds and images have different formats.") {
                        Button("Clear") { model.clear() }.disabled(model.running)
                    }
                }
                AOMToolListCard("Files", detail: model.jobs.isEmpty ? nil : "\(model.jobs.count)", isEmpty: model.jobs.isEmpty) {
                    List(model.jobs) { job in row(job) }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                } empty: {
                    AOMEmptyState("No files yet", systemImage: "arrow.triangle.2.circlepath",
                                  message: "Drop videos, sounds or images here.") {
                        Button("Add Files…") { addFiles() }
                    }
                }
                .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                    for provider in providers {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            if let url { DispatchQueue.main.async { model.add([url]) } }
                        }
                    }
                    return true
                }
            }
        } status: {
            if model.running { ProgressView().controlSize(.small) }
            Text(statusText)
            Spacer(minLength: 0)
        }
        .frame(minWidth: 560, minHeight: 440)
    }

    private var done: Int { model.jobs.filter { $0.output != nil }.count }
    private var failed: Int { model.jobs.filter(\.failed).count }
    private var pending: Int { model.jobs.filter { $0.output == nil && !$0.failed }.count }

    private var focus: String? {
        guard !model.jobs.isEmpty else { return nil }
        let noun: String
        switch model.kind {
        case .video: noun = "video"
        case .audio: noun = "sound"
        case .image: noun = "image"
        case .none: noun = "file"
        }
        return "\(model.jobs.count) \(noun)\(model.jobs.count == 1 ? "" : "s")"
    }

    private var focusDetail: String? {
        model.presets.first(where: { $0.id == model.presetID }).map { "to \($0.title)" }
    }

    private var statusText: String {
        if model.jobs.isEmpty { return "" }
        var parts = ["\(done) of \(model.jobs.count) converted"]
        if failed > 0 { parts.append("\(failed) failed") }
        return parts.aomMetaLine()
    }

    private func row(_ job: MediaConvertModel.Job) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: job.failed ? "exclamationmark.triangle.fill" : (job.output != nil ? "checkmark.circle.fill" : "doc"))
                    .foregroundStyle(job.failed ? AOMColor.warning : (job.output != nil ? AOMColor.success : AOMColor.textSecondary))
                    .frame(width: AOMIcon.row)
                Text(job.source.lastPathComponent).font(AOMFont.body).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: AOMSpace.x2)
                if let output = job.output {
                    Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([output]) }.controlSize(.small)
                }
            }
            if model.running, job.output == nil, !job.failed {
                ProgressView(value: job.progress).controlSize(.small).padding(.leading, AOMIcon.row + AOMSpace.x2)
            }
            if let result = job.result {
                Text(result).font(AOMFont.callout)
                    .foregroundStyle(job.failed ? AOMColor.warningText : AOMColor.textGuide)
                    .lineLimit(1).truncationMode(.middle).help(result)
                    .padding(.leading, AOMIcon.row + AOMSpace.x2)
            }
        }
        .padding(.vertical, AOMSpace.x1)
    }

    private func addFiles() {
        if let urls = AOMFileToolsLauncher.pick("Choose videos, sounds or images.", contentTypes: [.movie, .audio, .image],
                                                multiple: true) { model.add(urls) }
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
