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
        AOMToolScaffold(focus: focus, detail: focusDetail, focusFont: AOMFont.focusNumber,
                        help: "Text files are compared line by line, images pixel by pixel. Two PDFs open Compare PDFs.",
                        helpTopic: "Compare Files", showsStatus: model.busy || model.content != FileCompareModel.Content.none) {
            AOMSourceWell(role: "Left", url: model.left) { pick { model.left = $0 } }
                .frame(maxWidth: 280)
            Button {
                (model.left, model.right) = (model.right, model.left)
                if model.left != nil, model.right != nil { model.compare() }
            } label: { Image(systemName: "arrow.left.arrow.right") }
                .help("Swap the two files")
                .disabled(model.left == nil && model.right == nil)
            AOMSourceWell(role: "Right", url: model.right) { pick { model.right = $0 } }
                .frame(maxWidth: 280)
            Spacer(minLength: AOMSpace.x2)
            Button("Compare") { model.compare() }
                .buttonStyle(AOMPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(model.left == nil || model.right == nil || model.busy)
        } content: {
            switch model.content {
            case .none:
                AOMSectionCard("Differences", fillsHeight: true) {
                    AOMEmptyState("Choose two files", systemImage: "rectangle.split.2x1",
                                  message: "Two texts or two images.") {
                        Button("Choose Two Files…") { pickBoth() }
                    }
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            case .unsupported(let message):
                AOMNotice(.warning, "Can't compare these", detail: message)
                Spacer(minLength: 0)
            case .text:
                textCard
            case .image:
                imageCard
            }
        } status: {
            if model.busy { ProgressView().controlSize(.small); Text("Comparing…") }
            else if let left = model.left, let right = model.right, model.content != FileCompareModel.Content.none {
                Text("\(left.lastPathComponent) → \(right.lastPathComponent)").truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    // MARK: Focus

    private var removed: Int { model.rows.filter { $0.changed && $0.left != nil }.count }
    private var added: Int { model.rows.filter { $0.changed && $0.right != nil }.count }

    private var focus: String? {
        switch model.content {
        case .text: return removed + added == 0 ? "Identical" : "−\(removed.formatted())  +\(added.formatted())"
        case .image: return model.summary.isEmpty ? nil : model.summary.replacingOccurrences(of: " of the picture", with: "")
        default: return nil
        }
    }

    private var focusDetail: String? {
        switch model.content {
        case .text: return removed + added == 0 ? "line for line" : "lines removed and added, of \(model.rows.count.formatted())"
        case .image: return showDifference ? "showing only what differs" : nil
        default: return nil
        }
    }

    /// Both sides from one panel (⌘-click the second file).
    private func pickBoth() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.message = "Choose two files to compare."
        guard panel.runModal() == .OK, let first = panel.urls.first else { return }
        model.left = first
        if panel.urls.count > 1 { model.right = panel.urls[1]; model.compare() }
    }

    private func pick(_ set: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        if panel.runModal() == .OK, let picked = panel.url { set(picked) }
    }

    // MARK: Text

    private var textCard: some View {
        AOMSectionCard("Lines", fillsHeight: true, contentPadding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    columnTitle(model.left?.lastPathComponent ?? "Left")
                    AOMDivider(axis: .vertical)
                    columnTitle(model.right?.lastPathComponent ?? "Right")
                }
                .frame(height: AOMSize.rowSingle)
                AOMDivider()
                // 7.30.0 review: a List draws only the rows on screen and can
                // scroll to row 90,000 (a LazyVStack hadn't made it yet), and
                // rows go by index (no copy of every row per update).
                ScrollViewReader { proxy in
                    List(model.rows.indices, id: \.self) { index in
                        let row = model.rows[index]
                        HStack(spacing: 0) {
                            cell(row.left, tint: row.changed && row.left != nil ? AOMColor.danger : nil)
                            AOMDivider(axis: .vertical)
                            cell(row.right, tint: row.changed && row.right != nil ? AOMColor.success : nil)
                        }
                        .font(AOMFont.mono)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .id(index)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.defaultMinListRowHeight, 1)
                    // 7.30: open at the first change, with a few lines above it.
                    .onAppear { scrollToFirstChange(proxy) }
                    .onChange(of: model.rows) { _, _ in scrollToFirstChange(proxy) }
                }
            }
        }
    }

    private func scrollToFirstChange(_ proxy: ScrollViewProxy) {
        guard let first = model.rows.firstIndex(where: \.changed) else { return }
        DispatchQueue.main.async { proxy.scrollTo(max(0, first - 3), anchor: .top) }
    }

    private func columnTitle(_ name: String) -> some View {
        Text(name).font(AOMFont.badge).foregroundStyle(AOMColor.textSecondary)
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, AOMSpace.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ text: String?, tint: Color?) -> some View {
        Text(text ?? " ")
            .foregroundStyle(text == nil ? AOMColor.textTertiary : AOMColor.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x0_5)
            .background(tint.map { $0.opacity(0.12) } ?? Color.clear)
            .textSelection(.enabled)
    }

    // MARK: Images

    private var imageCard: some View {
        AOMSectionCard("Pictures", fillsHeight: true, accessory: {
            Picker("View", selection: $showDifference) {
                Text("Blend").tag(false)
                Text("Difference").tag(true)
            }
            .aomSegmented()
            .labelsHidden()
            .fixedSize()
        }, content: {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if !showDifference {
                    HStack(spacing: AOMSpace.x2) {
                        Text("Left").font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                        Slider(value: $overlay, in: 0...1).frame(maxWidth: 320)
                            .accessibilityLabel("Blend between the left and the right image")
                        Text("Right").font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)
                    }
                }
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
        })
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
