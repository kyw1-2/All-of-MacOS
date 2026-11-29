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

    /// The kind every file shares (presets differ per kind), or nil when mixed.
    var kind: MediaConverter.Kind? {
        let kinds = Set(jobs.compactMap { MediaConverter.kind(of: $0.source).map(String.init(describing:)) })
        guard kinds.count == 1, let first = jobs.first else { return nil }
        return MediaConverter.kind(of: first.source)
    }

    var presets: [MediaConverter.Preset] { kind.map(MediaConverter.presets) ?? [] }

    func add(_ urls: [URL]) {
        for url in urls where MediaConverter.kind(of: url) != nil && !jobs.contains(where: { $0.source == url }) {
            jobs.append(Job(source: url))
        }
        if !presets.contains(where: { $0.id == presetID }) { presetID = presets.first?.id ?? "" }
    }

    func start() {
        guard let preset = presets.first(where: { $0.id == presetID }), !running else { return }
        running = true
        task = Task { [weak self] in
            guard let self else { return }
            for index in self.jobs.indices where self.jobs[index].output == nil {
                if Task.isCancelled { break }
                let source = self.jobs[index].source
                do {
                    let output = try await MediaConverter.convert(source, preset: preset) { value in
                        Task { @MainActor [weak self] in
                            guard let self, self.jobs.indices.contains(index) else { return }
                            self.jobs[index].progress = value
                        }
                    }
                    self.jobs[index].output = output
                    self.jobs[index].progress = 1
                    let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
                    self.jobs[index].result = "\(output.lastPathComponent) · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
                } catch {
                    self.jobs[index].failed = true
                    self.jobs[index].result = error.localizedDescription
                }
            }
            self.running = false
        }
    }

    func stop() { task?.cancel(); task = nil; running = false }
}

struct MediaConvertView: View {
    @ObservedObject var model: MediaConvertModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Add Files…") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    panel.allowedContentTypes = [.movie, .audio, .image]
                    if panel.runModal() == .OK { model.add(panel.urls) }
                }
                Button("Clear") { model.jobs = [] }.disabled(model.jobs.isEmpty || model.running)
                Spacer()
                if model.kind == nil, !model.jobs.isEmpty {
                    Text("Add only videos, only sounds or only images at a time.").font(.caption).foregroundStyle(.orange)
                }
            }
            List(model.jobs) { job in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(job.source.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if let output = job.output {
                            Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([output]) }.controlSize(.small)
                        }
                    }
                    if model.running || job.output != nil { ProgressView(value: job.progress).controlSize(.small) }
                    if let result = job.result {
                        Text(result).font(.caption).foregroundStyle(job.failed ? Color.orange : Color.secondary).lineLimit(2)
                    }
                }
            }
            .listStyle(.inset)
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        if let url { DispatchQueue.main.async { model.add([url]) } }
                    }
                }
                return true
            }
            HStack {
                Picker("Convert to", selection: $model.presetID) {
                    ForEach(model.presets) { Text($0.title).tag($0.id) }
                }
                .frame(maxWidth: 320)
                .disabled(model.presets.isEmpty)
                Spacer()
                if model.running { Button("Stop") { model.stop() } }
                Button("Convert") { model.start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.presets.isEmpty || model.running || model.jobs.isEmpty)
            }
            Text("Copies go next to the originals, which stay as they are. GIFs are made from clips of up to \(MediaConverter.gifMaxSeconds) seconds; macOS has no MP3 encoder, so sound converts to M4A, WAV or AIFF.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 420, alignment: .topLeading)
    }
}

extension AOMFileToolsLauncher {
    /// 7.29: the Convert Media window, optionally with files in it.
    static func convertMedia(_ urls: [URL] = []) {
        let model = MediaConvertModel()
        model.add(urls)
        AOMToolWindows.shared.show("convert:" + UUID().uuidString, title: "Convert Media", size: NSSize(width: 620, height: 520),
                                   minSize: NSSize(width: 520, height: 420), autosave: "AOMConvertWindow") {
            MediaConvertView(model: model)
        }
    }
}
