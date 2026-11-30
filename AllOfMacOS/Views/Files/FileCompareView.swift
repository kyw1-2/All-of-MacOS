import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R3): two files side by side — text line by line, images
/// with an overlay slider and a difference view. Two PDFs open Compare PDFs.
@MainActor
final class FileCompareModel: ObservableObject {
    enum Content: Equatable { case none, text, image, unsupported(String) }

    @Published var left: URL?
    @Published var right: URL?
    @Published var content: Content = .none
    @Published var rows: [TextDiff.Row] = []
    @Published var summary = ""
    @Published var leftImage: CGImage?
    @Published var rightImage: CGImage?
    @Published var differenceImage: CGImage?
    @Published var busy = false

    static let textLimit = 8 << 20

    func compare() {
        guard let left, let right else { return }
        let leftType = UTType(filenameExtension: left.pathExtension.lowercased())
        let rightType = UTType(filenameExtension: right.pathExtension.lowercased())
        if leftType?.conforms(to: .pdf) == true, rightType?.conforms(to: .pdf) == true {
            AOMFileToolsLauncher.comparePDFs([left, right])
            return
        }
        busy = true
        if leftType?.conforms(to: .image) == true, rightType?.conforms(to: .image) == true {
            Task.detached(priority: .userInitiated) {
                let a = Self.image(left), b = Self.image(right)
                let diff = (a != nil && b != nil) ? ImageDiff.difference(a!, b!) : nil
                await MainActor.run {
                    self.busy = false
                    self.leftImage = a; self.rightImage = b; self.differenceImage = diff?.image
                    self.content = (a != nil && b != nil) ? .image : .unsupported("One of the images couldn't be read.")
                    self.summary = diff.map { String(format: "%.1f %% of the picture differs", $0.changed * 100) } ?? ""
                }
            }
            return
        }
        Task.detached(priority: .userInitiated) {
            let result = Self.textRows(left, right)
            await MainActor.run {
                self.busy = false
                switch result {
                case .success(let (rows, summary)): self.rows = rows; self.summary = summary; self.content = .text
                case .failure(let error): self.content = .unsupported(error.localizedDescription)
                }
            }
        }
    }

    nonisolated static func image(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    struct TextFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    nonisolated static func textRows(_ left: URL, _ right: URL) -> Result<([TextDiff.Row], String), Error> {
        Result {
            let sizes = [left, right].map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
            guard sizes.allSatisfy({ $0 <= textLimit }) else { throw TextFailure(message: "Files over 8 MB aren't compared line by line.") }
            guard let a = String(data: try Data(contentsOf: left), encoding: .utf8),
                  let b = String(data: try Data(contentsOf: right), encoding: .utf8) else {
                throw TextFailure(message: "These aren't UTF-8 text files or images.")
            }
            let oldLines = TextDiff.lines(a), newLines = TextDiff.lines(b)
            guard max(oldLines.count, newLines.count) <= TextDiff.lineLimit else {
                throw TextFailure(message: "Files over a million lines aren't compared line by line.")
            }
            guard let lines = TextDiff.diff(oldLines, newLines, deadline: Date().addingTimeInterval(5)) else {
                throw TextFailure(message: "The files differ too much to compare line by line.")
            }
            let counts = TextDiff.counts(lines)
            let summary = counts.added == 0 && counts.removed == 0 ? "The texts are the same." : "\(counts.removed) lines removed, \(counts.added) added"
            return (TextDiff.rows(lines), summary)
        }
    }
}

struct FileCompareView: View {
    @ObservedObject var model: FileCompareModel
    @State private var overlay = 0.5
    @State private var showDifference = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                pick("Left", url: model.left) { model.left = $0 }
                pick("Right", url: model.right) { model.right = $0 }
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Compare") { model.compare() }.disabled(model.left == nil || model.right == nil || model.busy)
            }
            if !model.summary.isEmpty { Text(model.summary).font(.callout).foregroundStyle(.secondary) }
            switch model.content {
            case .none:
                Text("Choose two text files or two images. Two PDFs open Compare PDFs.").foregroundStyle(.secondary)
                Spacer()
            case .unsupported(let message):
                Text(message).foregroundStyle(.orange)
                Spacer()
            case .text:
                textView
            case .image:
                imageView
            }
        }
        .padding(16)
        .frame(minWidth: 760, minHeight: 480, alignment: .topLeading)
    }

    private func pick(_ title: String, url: URL?, set: @escaping (URL) -> Void) -> some View {
        Button(url?.lastPathComponent ?? "\(title)…") {
            let panel = NSOpenPanel()
            if panel.runModal() == .OK, let picked = panel.url { set(picked) }
        }
        .help(url?.path ?? "Choose the \(title.lowercased()) file")
    }

    private var textView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(model.rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 8) {
                        cell(row.left, tint: row.changed ? (row.left == nil ? .clear : .red) : .clear)
                        cell(row.right, tint: row.changed ? (row.right == nil ? .clear : .green) : .clear)
                    }
                }
            }
            .font(.system(.caption, design: .monospaced))
        }
    }

    private func cell(_ text: String?, tint: Color) -> some View {
        Text(text ?? " ")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .background(tint.opacity(0.15))
            .textSelection(.enabled)
    }

    private var imageView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show only what differs", isOn: $showDifference)
            if !showDifference {
                HStack {
                    Text("Left").font(.caption)
                    Slider(value: $overlay, in: 0...1).frame(maxWidth: 320)
                        .accessibilityLabel("Blend between the left and the right image")
                    Text("Right").font(.caption)
                }
            }
            GeometryReader { _ in
                ZStack {
                    if showDifference, let difference = model.differenceImage {
                        Image(decorative: difference, scale: 1).resizable().scaledToFit()
                    } else {
                        if let left = model.leftImage { Image(decorative: left, scale: 1).resizable().scaledToFit() }
                        if let right = model.rightImage { Image(decorative: right, scale: 1).resizable().scaledToFit().opacity(overlay) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

extension AOMFileToolsLauncher {
    /// 7.29: the Compare Files window; with two files given it compares them at once.
    static func compareFiles(_ urls: [URL] = []) {
        let model = FileCompareModel()
        model.left = urls.first
        model.right = urls.count > 1 ? urls[1] : nil
        AOMToolWindows.shared.show("filecompare:" + UUID().uuidString, title: "Compare Files", size: NSSize(width: 980, height: 640),
                                   minSize: NSSize(width: 760, height: 480), autosave: "AOMFileCompareWindow") {
            FileCompareView(model: model)
        }
        if model.left != nil, model.right != nil { model.compare() }
    }
}
