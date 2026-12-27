import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R3): two files side by side — text line by line, images
/// with an overlay slider and a difference view. Two PDFs open Compare PDFs.
///
/// 7.37 (F1): a result belongs to the pair it compared. Choosing another file
/// drops the result at once (and starts comparing when both sides are set);
/// every comparison carries a generation number, so one that finishes after
/// a newer one began — a Swap mid-comparison, say — changes nothing. Column
/// titles name the compared pair, not the files chosen since. The counts and
/// the first change are worked out with the rows, off the main thread.
@MainActor
final class FileCompareModel: ObservableObject {
    enum Content: Equatable { case none, text, image, unsupported(String) }

    /// The two files a result belongs to.
    struct Pair: Equatable {
        let left: URL
        let right: URL
    }

    /// A text comparison, worked out off the main thread.
    struct TextResult: Equatable {
        var rows: [TextDiff.Row]
        var added: Int
        var removed: Int
        /// The first changed row, where the list opens.
        var firstChange: Int?
        var summary: String
        /// Where each change begins; lines changed in a row are one.
        var changes: [Int] = []
    }

    /// An image comparison. The pictures are as large as a screen shows them:
    /// three of a camera's size took some 290 MB for as long as the window was
    /// open (9.2, re-review 10-36). `scaledFrom` is the larger picture's size
    /// when the pair was compared smaller than it is, at `comparedAt`.
    struct ImageResult {
        var left: CGImage
        var right: CGImage
        var difference: CGImage?
        var changed: Double?
        var comparedAt: CGSize
        var scaledFrom: CGSize?
    }

    @Published var left: URL? { didSet { if left != oldValue { invalidate() } } }
    @Published var right: URL? { didSet { if right != oldValue { invalidate() } } }
    @Published private(set) var content: Content = .none
    @Published private(set) var compared: Pair?
    @Published private(set) var text: TextResult?
    @Published private(set) var image: ImageResult?
    @Published private(set) var busy = false
    /// Changes with every comparison started or dropped.
    @Published private(set) var generation = 0
    private var task: Task<Void, Never>?
    /// The text comparison's work; tests give one that finishes when they say.
    private let textWork: @Sendable (URL, URL) async -> Result<TextResult, Error>

    init(textWork: @escaping @Sendable (URL, URL) async -> Result<TextResult, Error> = { left, right in
        FileCompareModel.textResult(left, right)
    }) {
        self.textWork = textWork
    }

    nonisolated static let textLimit = 8 << 20
    /// Pictures with more pixels than this are compared at `previewSide`
    /// on their longer side (24 MP: a 6K screen fits whole).
    nonisolated static let pixelBudget = 24_000_000
    nonisolated static let previewSide = 4_096

    /// The result no longer matches the chosen files.
    private func invalidate() {
        generation &+= 1
        task?.cancel()
        task = nil
        busy = false
        content = .none
        compared = nil
        text = nil
        image = nil
    }

    /// 7.65: two PDFs go to the Compare window's PDFs view.
    var openPDFs: ((URL, URL) -> Void)?

    /// Starts comparing the chosen pair when both sides are set.
    func compareIfReady() {
        if left != nil, right != nil { compare() }
    }

    func compare() {
        guard let left, let right else { return }
        invalidate()
        let pair = Pair(left: left, right: right)
        let leftType = UTType(filenameExtension: left.pathExtension.lowercased())
        let rightType = UTType(filenameExtension: right.pathExtension.lowercased())
        if leftType?.conforms(to: .pdf) == true, rightType?.conforms(to: .pdf) == true {
            if let openPDFs { openPDFs(left, right) } else { AOMFileToolsLauncher.comparePDFs([left, right]) }
            return
        }
        let generation = self.generation
        compared = pair
        busy = true
        if leftType?.conforms(to: .image) == true, rightType?.conforms(to: .image) == true {
            let screen = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 2_880
            task = Task.detached(priority: .userInitiated) { [weak self] in
                let result = Self.imageResult(left, right, shownWithin: Int(screen))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    // Only the comparison still current applies its result.
                    guard let self, self.generation == generation else { return }
                    self.busy = false
                    self.task = nil
                    if let result {
                        self.image = result
                        self.content = .image
                    } else {
                        self.content = .unsupported("One of the images couldn't be read.")
                    }
                }
            }
            return
        }
        let work = textWork
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let result = await work(left, right)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.generation == generation else { return }
                self.busy = false
                self.task = nil
                switch result {
                case .success(let text): self.text = text; self.content = .text
                case .failure(let error): self.content = .unsupported(error.localizedDescription)
                }
            }
        }
    }

    /// Pure: the size a picture is compared at — itself within the budget,
    /// otherwise `previewSide` on its longer side.
    nonisolated static func comparedSize(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, size.width * size.height > Double(pixelBudget) else { return size }
        let scale = Double(previewSide) / max(size.width, size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// The picture at `url`, read at `comparedSize` (its metadata is read
    /// first, so a huge picture is never decoded whole), with its full size.
    nonisolated static func image(_ url: URL) -> (image: CGImage, size: CGSize)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let size = CGSize(width: width, height: height)
        if comparedSize(size) != size {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: false,
                                            kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceThumbnailMaxPixelSize: previewSide]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return (thumbnail, size)
        }
        guard let full = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return (full, size.width > 0 ? size : CGSize(width: full.width, height: full.height))
    }

    nonisolated static func imageResult(_ left: URL, _ right: URL, shownWithin side: Int) -> ImageResult? {
        autoreleasepool {
            guard let a = image(left), let b = image(right) else { return nil }
            let diff = ImageDiff.difference(a.image, b.image)
            let scaled = [a, b].first { CGSize(width: $0.image.width, height: $0.image.height) != $0.size }
            return ImageResult(left: shown(a.image, within: side), right: shown(b.image, within: side),
                               difference: diff.map { shown($0.image, within: side) }, changed: diff?.changed,
                               comparedAt: CGSize(width: a.image.width, height: a.image.height), scaledFrom: scaled?.size)
        }
    }

    /// `image`, or a smaller copy whose longer side is `side`.
    nonisolated static func shown(_ image: CGImage, within side: Int) -> CGImage {
        let longer = max(image.width, image.height)
        guard side > 0, longer > side else { return image }
        let scale = Double(side) / Double(longer)
        let width = max(1, Int((Double(image.width) * scale).rounded())), height = max(1, Int((Double(image.height) * scale).rounded()))
        // The picture's own colours, where a bitmap can be made in them.
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? AOMBitmap.context(width: width, height: height, space: $0) : nil }
        guard let context = own ?? AOMBitmap.context(width: width, height: height) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    struct TextFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private nonisolated static func readBoundedText(_ url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= limit {
            let nextSize = min(64 * 1_024, limit + 1 - data.count)
            guard let chunk = try handle.read(upToCount: nextSize), !chunk.isEmpty else { return data }
            data.append(chunk)
        }
        throw TextFailure(message: "Files over 8 MB aren't compared line by line.")
    }

    nonisolated static func textResult(_ left: URL, _ right: URL) -> Result<TextResult, Error> {
        Result {
            guard let a = String(data: try readBoundedText(left, limit: textLimit), encoding: .utf8),
                  let b = String(data: try readBoundedText(right, limit: textLimit), encoding: .utf8) else {
                throw TextFailure(message: "These aren't UTF-8 text files or images.")
            }
            let oldLines = TextDiff.lines(a), newLines = TextDiff.lines(b)
            guard max(oldLines.count, newLines.count) <= TextDiff.lineLimit else {
                throw TextFailure(message: "Files over a million lines aren't compared line by line.")
            }
            guard let lines = TextDiff.diff(oldLines, newLines, deadline: Date().addingTimeInterval(5)) else {
                throw TextFailure(message: "The files differ too much to compare line by line.")
            }
            return textResult(lines)
        }
    }

    /// Pure: the row the list opens at, a few lines above the first change.
    nonisolated static func scrollTarget(firstChange: Int) -> Int { max(0, firstChange - 3) }

    /// Pure: rows, counts, summary and first change of an edit script.
    nonisolated static func textResult(_ lines: [TextDiff.Line]) -> TextResult {
        let counts = TextDiff.counts(lines)
        let rows = TextDiff.rows(lines)
        let summary = counts.added == 0 && counts.removed == 0 ? "The texts are the same."
            : "\(counts.removed) \(counts.removed == 1 ? "line" : "lines") removed, \(counts.added) added"
        return TextResult(rows: rows, added: counts.added, removed: counts.removed,
                          firstChange: rows.firstIndex(where: \.changed), summary: summary, changes: FileCompareRows.changes(rows))
    }
}

/// Pure (7.37, D5): how a row of the side-by-side view is marked and read.
/// A changed row carries − on the left and + on the right, so it is found
/// without colour (Increase Contrast, greyscale); VoiceOver reads the line
/// numbers, the kind and both sides.
enum FileCompareRows {
    static func leftMarker(_ row: TextDiff.Row) -> String {
        row.kind == .removed || row.kind == .modified ? "−" : ""
    }

    static func rightMarker(_ row: TextDiff.Row) -> String {
        row.kind == .added || row.kind == .modified ? "+" : ""
    }

    /// The first row of each run of changed ones.
    static func changes(_ rows: [TextDiff.Row]) -> [Int] {
        rows.indices.filter { rows[$0].changed && ($0 == 0 || !rows[$0 - 1].changed) }
    }

    private static func quoted(_ text: String) -> String {
        text.isEmpty ? "a blank line" : "“\(text)”"
    }

    static func description(_ row: TextDiff.Row) -> String {
        switch row.kind {
        case .same:
            let place = row.leftNumber == row.rightNumber ? "Line \(row.leftNumber ?? 0)"
                : "Left line \(row.leftNumber ?? 0), right line \(row.rightNumber ?? 0)"
            return "\(place), the same on both sides: \(quoted(row.left ?? ""))"
        case .removed:
            return "Removed: left line \(row.leftNumber ?? 0), \(quoted(row.left ?? "")); nothing on the right"
        case .added:
            return "Added: right line \(row.rightNumber ?? 0), \(quoted(row.right ?? "")); nothing on the left"
        case .modified:
            return "Changed: left line \(row.leftNumber ?? 0), \(quoted(row.left ?? "")); right line \(row.rightNumber ?? 0), \(quoted(row.right ?? ""))"
        }
    }
}

/// The rows a comparison's list has made (on screen, or about to be); not
/// published, so nothing redraws for it.
@MainActor
final class FileCompareShownRows: ObservableObject {
    var rows = Set<Int>()
}

struct FileCompareView: View {
    @ObservedObject var model: FileCompareModel
    @State private var overlay = 0.5
    @State private var showDifference = false
    /// 7.38 (review): the result whose list was opened at its first change —
    /// once per result, so a list you scrolled stays where you left it.
    @State private var scrolledGeneration: Int?
    @StateObject private var shownRows = FileCompareShownRows()
    /// Which change Previous and Next are at.
    @State private var change = 0

    var body: some View {
        AOMToolScaffold(focus: focus, detail: focusDetail,
                        focusLabel: model.content == .text ? model.text?.summary : nil, focusFont: AOMFont.focusNumber,
                        help: "Text files are compared line by line, images pixel by pixel. Two PDFs compare page by page under PDFs.",
                        helpTopic: "Compare Files", showsStatus: model.busy || model.content != FileCompareModel.Content.none) {
            AOMSourceWell(role: "Left", url: model.left) { pick { model.left = $0 } }
                .frame(maxWidth: AOMSize.sourceWell)
            Button {
                (model.left, model.right) = (model.right, model.left)
                model.compareIfReady()
            } label: { Image(systemName: "arrow.left.arrow.right") }
                .help("Swap the two files")
                .accessibilityLabel("Swap the two files")
                .disabled(model.left == nil && model.right == nil)
            AOMSourceWell(role: "Right", url: model.right) { pick { model.right = $0 } }
                .frame(maxWidth: AOMSize.sourceWell)
            Spacer(minLength: AOMSpace.x2).layoutPriority(-1)
            Button("Compare") { model.compare() }
                .aomPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(model.left == nil || model.right == nil || model.busy)
        } content: {
            switch model.content {
            case .none:
                AOMSection("Differences", padding: AOMSpace.cardPadding, fillsHeight: true) {
                    emptyState
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            case .unsupported(let message):
                AOMNotice(.warning, "Can't compare these", detail: message) {
                    Button("Choose Two Files…") { pickBoth() }
                }
                Spacer(minLength: 0)
            case .text:
                textCard
            case .image:
                imageCard
            }
        } status: {
            if model.busy { ProgressView().controlSize(.small); Text("Comparing…") }
            else if let pair = model.compared, model.content != FileCompareModel.Content.none {
                Text("\(pair.left.lastPathComponent) → \(pair.right.lastPathComponent)").truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
    }

    /// Before a result: what is missing, or that the comparison is running.
    @ViewBuilder private var emptyState: some View {
        if model.busy {
            AOMEmptyState("Comparing…", systemImage: "rectangle.split.2x1",
                          message: "\(model.left?.lastPathComponent ?? "") with \(model.right?.lastPathComponent ?? "")")
        } else if model.left == nil && model.right == nil {
            AOMEmptyState("Choose two files", systemImage: "rectangle.split.2x1",
                          message: "Two texts or two images.") {
                Button("Choose Two Files…") { pickBoth() }
            }
        } else if model.left == nil || model.right == nil {
            AOMEmptyState("Choose the other file", systemImage: "rectangle.split.2x1",
                          message: "Compared with \((model.left ?? model.right)?.lastPathComponent ?? "the first file") as soon as you choose it.") {
                Button(model.left == nil ? "Choose Left File…" : "Choose Right File…") {
                    if model.left == nil { pick { model.left = $0 } } else { pick { model.right = $0 } }
                }
            }
        } else {
            AOMEmptyState("Ready to compare", systemImage: "rectangle.split.2x1",
                          message: "\(model.left?.lastPathComponent ?? "") with \(model.right?.lastPathComponent ?? "")") {
                Button("Compare") { model.compare() }
            }
        }
    }

    // MARK: Focus

    private var focus: String? {
        switch model.content {
        case .text:
            guard let text = model.text else { return nil }
            return text.removed + text.added == 0 ? "Identical" : "−\(text.removed.formatted())  +\(text.added.formatted())"
        case .image:
            guard let changed = model.image?.changed else { return nil }
            return String(format: "%.1f %% differs", changed * 100)
        default: return nil
        }
    }

    private var focusDetail: String? {
        switch model.content {
        case .text:
            guard let text = model.text else { return nil }
            return text.removed + text.added == 0 ? "line for line" : "lines removed and added, of \(text.rows.count.formatted())"
        case .image: return showDifference ? "showing only what differs" : nil
        default: return nil
        }
    }

    /// Both sides from one panel (⌘-click the second file).
    private func pickBoth() {
        guard let urls = AOMFileToolsLauncher.pick("Choose two files to compare.", contentTypes: [], multiple: true),
              let first = urls.first else { return }
        model.left = first
        if urls.count > 1 { model.right = urls[1] }
        model.compareIfReady()
    }

    private func pick(_ set: @escaping (URL) -> Void) {
        guard let picked = AOMFileToolsLauncher.pick("Choose a file to compare.", contentTypes: [])?.first else { return }
        set(picked)
        model.compareIfReady()
    }

    // MARK: Text

    private var textCard: some View {
        let rows = model.text?.rows ?? []
        let changes = model.text?.changes ?? []
        return AOMSection("Lines", fillsHeight: true, accessory: {
            if !changes.isEmpty {
                HStack(spacing: AOMSpace.x2) {
                    Text("Change \(change + 1) of \(changes.count)").aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    Button { change -= 1 } label: { Image(systemName: "chevron.up") }
                        .disabled(change <= 0).keyboardShortcut("[", modifiers: .command)
                        .help("Previous change (⌘[)").accessibilityLabel("Previous change")
                    Button { change += 1 } label: { Image(systemName: "chevron.down") }
                        .disabled(change >= changes.count - 1).keyboardShortcut("]", modifiers: .command)
                        .help("Next change (⌘])").accessibilityLabel("Next change")
                }
                .controlSize(.small)
            }
        }) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    columnTitle(model.compared?.left.lastPathComponent ?? "Left")
                    AOMDivider(axis: .vertical)
                    columnTitle(model.compared?.right.lastPathComponent ?? "Right")
                }
                .frame(height: AOMSize.rowSingle)
                AOMDivider()
                // 7.30.0 review: a List draws only the rows on screen and can
                // scroll to row 90,000 (a LazyVStack hadn't made it yet), and
                // rows go by index (no copy of every row per update).
                ScrollViewReader { proxy in
                    List(rows.indices, id: \.self) { index in
                        let row = rows[index]
                        HStack(spacing: 0) {
                            cell(row.left, number: row.leftNumber, marker: FileCompareRows.leftMarker(row),
                                 tint: row.kind == .removed || row.kind == .modified ? AOMColor.danger : nil)
                            AOMDivider(axis: .vertical)
                            cell(row.right, number: row.rightNumber, marker: FileCompareRows.rightMarker(row),
                                 tint: row.kind == .added || row.kind == .modified ? AOMColor.success : nil)
                        }
                        .font(AOMFont.mono)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(FileCompareRows.description(row))
                        .id(index)
                        .onAppear { shownRows.rows.insert(index) }
                        .onDisappear { shownRows.rows.remove(index) }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.defaultMinListRowHeight, 1)
                    // 7.30: open at the first change, with a few lines above it
                    // (a new result always comes after the list was taken down).
                    .task(id: model.generation) { change = 0; await scrollToFirstChange(proxy) }
                    .onChange(of: change) { _, index in
                        guard changes.indices.contains(index), scrolledGeneration == model.generation else { return }
                        proxy.scrollTo(FileCompareModel.scrollTarget(firstChange: changes[index]), anchor: .top)
                        AccessibilityNotification.Announcement("Change \(index + 1) of \(changes.count). " + FileCompareRows.description(rows[changes[index]])).post()
                    }
                }
            }
        }
    }

    /// 7.38 (review): the list makes its rows on a later layout pass, and a
    /// scroll asked for before that was dropped — the window opened at line 1
    /// with its first change at line 40. So: wait for the list's first rows,
    /// scroll, and scroll again (twice at most) only if the first change's
    /// row still hasn't been made; then never again for this result.
    private func scrollToFirstChange(_ proxy: ScrollViewProxy) async {
        let generation = model.generation
        guard scrolledGeneration != generation, let rows = model.text?.rows.count,
              let first = model.text?.firstChange else { return }
        let target = FileCompareModel.scrollTarget(firstChange: first)
        var waited = 0
        while shownRows.rows.isEmpty, waited < 50 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            guard !Task.isCancelled, model.generation == generation else { return }
            waited += 1
        }
        for attempt in 0..<3 {
            proxy.scrollTo(target, anchor: .top)
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, model.generation == generation else { return }
            if shownRows.rows.contains(first) || attempt == 2 { break }
        }
        scrolledGeneration = generation
        AOMPreviewLayoutReport.note("Compare", ["firstChange": first, "target": target, "rows": rows])
    }

    private func columnTitle(_ name: String) -> some View {
        Text(name).font(AOMFont.badge).foregroundStyle(AOMColor.textGuide)
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, AOMSpace.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One side of a row: its line number, − or + when it changed, and the
    /// text. A side with no line is shaded and unnumbered, so it differs
    /// from a blank line that is really there.
    private func cell(_ text: String?, number: Int?, marker: String, tint: Color?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
            Text(number.map(String.init) ?? "")
                .foregroundStyle(AOMColor.textGuide)
                .frame(minWidth: 36, alignment: .trailing)
            Text(marker)
                .fontWeight(.semibold)
                .foregroundStyle(tint ?? AOMColor.textGuide)
                .frame(width: 10, alignment: .center)
            Text(text ?? " ")
                .foregroundStyle(AOMColor.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, AOMSpace.x2)
        .padding(.vertical, AOMSpace.x0_5)
        .background(text == nil ? AOMColor.sunken : (tint.map { $0.opacity(0.12) } ?? Color.clear))
    }

    // MARK: Images

    private var imageCard: some View {
        AOMSection("Pictures", padding: AOMSpace.cardPadding, fillsHeight: true, accessory: {
            AOMSegmented("View", selection: $showDifference) {
                Text("Blend").tag(false)
                Text("Difference").tag(true)
            }
            .labelsHidden()
            .fixedSize()
        }, content: {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if !showDifference {
                    HStack(spacing: AOMSpace.x2) {
                        Text("Left").font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        Slider(value: $overlay, in: 0...1).frame(maxWidth: 320)
                            .accessibilityLabel("Blend between the left and the right image")
                        Text("Right").font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    }
                }
                if let image = model.image, let original = image.scaledFrom {
                    Text("Compared at \(Int(image.comparedAt.width).formatted()) × \(Int(image.comparedAt.height).formatted()); the picture is \(Int(original.width).formatted()) × \(Int(original.height).formatted())")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                }
                ZStack {
                    if showDifference, let difference = model.image?.difference {
                        Image(decorative: difference, scale: 1).resizable().scaledToFit()
                    } else if let image = model.image {
                        Image(decorative: image.left, scale: 1).resizable().scaledToFit()
                        Image(decorative: image.right, scale: 1).resizable().scaledToFit().opacity(overlay)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        })
    }
}
