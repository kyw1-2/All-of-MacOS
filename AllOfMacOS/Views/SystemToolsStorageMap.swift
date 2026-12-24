import AOMCore
import AppKit
import SwiftUI

/// 7.5 (Codex F06): Folder Sizes as a map you walk down — the list and
/// the map show the same items with the same sizes; click a folder (or ↩
/// in the list) to go in, the path bar or ⌘↑ to come back out.
@MainActor
final class StorageMapModel: ObservableObject, Identifiable {
    let id = UUID()
    let root: URL
    @Published private(set) var scan: StorageMap.Scan?
    @Published private(set) var current: StorageNode?
    @Published var selection: StorageNode.ID?
    @Published private(set) var progress = StorageMap.Progress()
    @Published private(set) var scanning = false
    @Published private(set) var stopped = false
    /// 7.22: rings (DaisyDisk) instead of the rectangle map; remembered.
    @Published var showsRings = UserDefaults.standard.bool(forKey: "AOMStorageMapRings") {
        didSet { UserDefaults.standard.set(showsRings, forKey: "AOMStorageMapRings") }
    }
    /// 7.23 (the 7.22 open item, DaisyDisk/GrandPerspective overlays): colour by folder, kind or age.
    @Published var coloring = StorageColoring(rawValue: UserDefaults.standard.string(forKey: "AOMStorageMapColoring") ?? "") ?? .folders {
        didSet { UserDefaults.standard.set(coloring.rawValue, forKey: "AOMStorageMapColoring") }
    }
    private var stop: AOMCancelFlag?
    private var ringsShown: (node: StorageNode, segments: [StorageSunburstLayout.Segment])?
    /// 8.17 (U11): the Collector — gathered for one review, nothing moves until Move to Trash.
    @Published private(set) var collected: [CleanupCandidate] = []
    @Published var collectorNote: String?
    /// The collected items are on their way to the Trash.
    @Published private(set) var moving = false
    @Published private(set) var hidden: StorageHiddenSpace.Report?
    @Published private(set) var hiddenRead = false
    /// macOS had no figures for this disk.
    @Published private(set) var hiddenMissing = false

    init(root: URL) { self.root = root }

    /// Why a row can't be collected, or nil. 9.3.1: "14 smaller items" has the
    /// address of the folder they are in, so collecting that row took the whole
    /// folder, counted at the size of the few.
    nonisolated static func refusal(_ node: StorageNode) -> String? {
        switch node.kind {
        case .smallerItems: return "this row stands for many small items; pick them in Finder"
        case .otherVolume: return "another disk can't be collected"
        case .folder, .file, .link: return StorageCollector.refusal(node.url)
        }
    }

    func collect(_ node: StorageNode) {
        if let refusal = Self.refusal(node) { collectorNote = "Not collected: \(refusal)."; return }
        let urls = StorageCollector.adding(node.url, to: collected.map(\.url))
        let sizes = Dictionary(collected.map { ($0.url, $0.size) }, uniquingKeysWith: { first, _ in first })
        collected = urls.map { CleanupCandidate(url: $0, size: $0 == node.url ? node.size : (sizes[$0] ?? 0), note: "Collector") }
        collectorNote = nil
    }

    func uncollect(_ url: URL) { collected.removeAll { $0.url == url } }
    func clearCollector() { collected = []; collectorNote = nil }

    /// Moves the collected items to the Trash after the caller confirmed.
    func trashCollected() {
        let chosen = collected
        guard !chosen.isEmpty, !moving else { return }
        moving = true
        Task.detached(priority: .userInitiated) {
            let outcome = CleanupTools.moveToTrash(chosen)
            await MainActor.run {
                self.moving = false
                self.collected.removeAll { item in outcome.moved.contains { $0 == item.url } }
                self.collectorNote = outcome.summary + ". The space comes back once the Trash is emptied."
                if !outcome.moved.isEmpty { self.start() }
            }
        }
    }

    func readHiddenSpace() {
        guard !hiddenRead else { return }
        hiddenRead = true
        let volume = (try? root.resourceValues(forKeys: [.volumeURLKey]))?.volume ?? URL(fileURLWithPath: "/")
        Task.detached(priority: .utility) {
            let report = StorageHiddenSpace.read(volume: volume)
            await MainActor.run {
                self.hidden = report
                self.hiddenMissing = report == nil
            }
        }
    }

    func start() {
        guard !scanning else { return }
        scanning = true
        stopped = false
        progress = StorageMap.Progress()
        // 9.3.1: measured again after a move, the map stays where it was; it
        // went back to the top each time.
        let shown = current?.path.dropFirst().map(\.name) ?? []
        // What macOS holds back is read again too, once somebody opens it.
        hidden = nil
        hiddenRead = false
        hiddenMissing = false
        scan = nil
        current = nil
        ringsShown = nil
        let flag = AOMCancelFlag()
        stop = flag
        let root = root
        Task.detached(priority: .userInitiated) {
            let scan = StorageMap.scan(root, isCancelled: { flag.isSet }) { progress in
                Task { @MainActor in self.progress = progress }
            }
            await MainActor.run {
                self.scanning = false
                self.stop = nil
                guard let scan else { self.stopped = true; return }
                self.scan = scan
                let folder = Self.folder(shown, in: scan.root)
                self.current = folder
                self.selection = folder.children.first?.id
            }
        }
    }

    /// The folder these names lead to, or the nearest above it that is still there.
    nonisolated static func folder(_ names: [String], in root: StorageNode) -> StorageNode {
        var node = root
        for name in names {
            guard let next = node.children.first(where: { $0.name == name && $0.canOpen }) else { break }
            node = next
        }
        return node
    }

    func cancel() { stop?.set() }

    var selected: StorageNode? { current?.children.first { $0.id == selection } }

    /// The rings of the folder on show, worked out once for it. 9.2 (re-review
    /// 12-29): each segment the pointer went over had them worked out again.
    func rings(of node: StorageNode) -> [StorageSunburstLayout.Segment] {
        if let ringsShown, ringsShown.node === node { return ringsShown.segments }
        let segments = StorageSunburstLayout.segments(node)
        ringsShown = (node, segments)
        return segments
    }

    func open(_ node: StorageNode) {
        guard node.canOpen else { selection = node.id; return }
        current = node
        selection = node.children.first?.id
    }

    func go(to node: StorageNode) {
        let from = current
        current = node
        // Coming back out selects the folder you were in.
        selection = from?.path.first { $0.parent === node }?.id ?? node.children.first?.id
    }

    func up() {
        guard let parent = current?.parent else { return }
        go(to: parent)
    }
}

struct StorageMapView: View {
    @ObservedObject var model: StorageMapModel
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if model.scanning {
                VStack(spacing: AOMSpace.x3) {
                    ProgressView()
                    Text("Measuring \(model.root.lastPathComponent)… \(model.progress.items.formatted()) items · \(SystemStatus.size(model.progress.bytes))")
                        .font(AOMFont.callout).monospacedDigit()
                    Text(model.progress.folder).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        .lineLimit(1).truncationMode(.middle)
                    Button("Stop") { model.cancel() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let current = model.current, let scan = model.scan {
                pathBar(current)
                HStack(alignment: .top, spacing: AOMSpace.x3) {
                    list(current).frame(width: 280)
                    Group {
                        if model.showsRings {
                            StorageSunburst(node: current, segments: model.rings(of: current), selection: model.selection, tapped: { node in
                                if node.canOpen { model.open(node) } else { model.selection = node.id }
                            }, coloring: model.coloring)
                        } else {
                            StorageTreemap(node: current, selection: model.selection, tapped: { node in
                                if node.canOpen { model.open(node) } else { model.selection = node.id }
                            }, coloring: model.coloring)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if model.coloring != .folders { StorageColoringLegend(coloring: model.coloring).padding(AOMSpace.x2) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                footer(current, scan)
                StorageCollectorBar(model: model)
                StorageHiddenSpaceView(model: model)
            } else {
                VStack(spacing: AOMSpace.x3) {
                    Text(model.stopped ? "Stopped before the end" : "Nothing measured").foregroundStyle(AOMColor.textGuide)
                    HStack {
                        Button("Measure Again") { model.start() }
                        Button("Close", action: onClose)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func pathBar(_ current: StorageNode) -> some View {
        HStack(spacing: AOMSpace.x1) {
            Button { model.up() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(current.parent == nil)
                .help("Up one folder (⌘↑)")
            ForEach(current.path) { node in
                if node.parent != nil { Image(systemName: "chevron.compact.right").foregroundStyle(AOMColor.textTertiary) }
                Button(node.name) { model.go(to: node) }
                    .buttonStyle(.borderless)
                    .font(node === current ? AOMFont.headline : AOMFont.body)
                    .lineLimit(1)
                    .help(node.url.path)
            }
            Spacer()
            AOMPopUp("Color", selection: $model.coloring, StorageColoring.allCases) { Text($0.title).tag($0) }
            .labelsHidden().fixedSize()
            .help("Color the map by folder, by kind of file, or by when files last changed")
            AOMSegmented("View", selection: $model.showsRings) {
                // 7.40: labels, not bare symbols, so VoiceOver reads "Map" and "Rings".
                Label("Map", systemImage: "square.grid.2x2").labelStyle(.iconOnly).help("Map").tag(false)
                Label("Rings", systemImage: "circle.circle").labelStyle(.iconOnly).help("Rings").tag(true)
            }
            .labelsHidden().fixedSize()
            .accessibilityLabel("Map or rings")
            Text(SystemStatus.size(current.size)).font(AOMFont.headline).monospacedDigit()
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([model.selected?.url ?? current.url])
            }
            Button("Done", action: onClose)
        }
    }

    private func list(_ current: StorageNode) -> some View {
        List(selection: $model.selection) {
            ForEach(current.children) { node in
                StorageRow(node: node, total: current.size)
                    .tag(node.id)
            }
        }
        .listStyle(.inset)
        // Double-click opens; the menu has the Finder actions (DaisyDisk).
        .contextMenu(forSelectionType: StorageNode.ID.self) { ids in
            if let node = current.children.first(where: { ids.contains($0.id) }) {
                if node.canOpen { Button("Open") { model.open(node) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
                Button("Copy Path") {
                    AOMPlainText.write(node.url.path)
                }
                // 8.17 (U11): gathered for one review; nothing moves yet.
                Divider()
                let refusal = StorageMapModel.refusal(node)
                Button(refusal == nil ? "Add to Collector" : "Can't Collect: \(refusal!)") { model.collect(node) }
                    .disabled(refusal != nil)
            }
        } primaryAction: { ids in
            if let node = current.children.first(where: { ids.contains($0.id) }) { model.open(node) }
        }
        .onKeyPress(.return) {
            if let node = model.selected { model.open(node) }
            return .handled
        }
        .onKeyPress(.rightArrow) {
            if let node = model.selected, node.canOpen { model.open(node); return .handled }
            return .ignored
        }
        .onKeyPress(.leftArrow) {
            guard current.parent != nil else { return .ignored }
            model.up()
            return .handled
        }
        .overlay {
            if current.children.isEmpty {
                Text(current.unreadable ? "This folder couldn't be read" : "Empty folder").foregroundStyle(AOMColor.textGuide)
            }
        }
    }

    private func footer(_ current: StorageNode, _ scan: StorageMap.Scan) -> some View {
        var parts = ["\(current.fileCount.formatted()) file\(current.fileCount == 1 ? "" : "s")",
                     "allocated space, packages included",
                     scan.hardLinksSkipped > 0 ? "\(scan.hardLinksSkipped) hard link\(scan.hardLinksSkipped == 1 ? "" : "s") counted once" : "hard links count once"]
        if current.unreadableBelow > 0 { parts.append("\(current.unreadableBelow) folder\(current.unreadableBelow == 1 ? "" : "s") couldn't be read") }
        if current.unreadableItems > 0 { parts.append("\(current.unreadableItems) item\(current.unreadableItems == 1 ? "" : "s") without a readable size (not counted)") }
        parts.append("links and other volumes aren't entered")
        return Text(parts.joined(separator: ", ")).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(2)
    }
}

private struct StorageRow: View {
    let node: StorageNode
    let total: Int64

    /// A long name is cut in its middle; the pointer shows where the item is.
    private var tip: String {
        if case .smallerItems = node.kind { return node.name }
        return node.url.path
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: StorageTreemap.symbol(node)).foregroundStyle(StorageTreemap.color(node, index: 0)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name).lineLimit(1).truncationMode(.middle)
                GeometryReader { proxy in
                    Capsule().fill(AOMColor.track)
                        .overlay(alignment: .leading) {
                            Capsule().fill(AOMColor.accent.opacity(0.7))
                                .frame(width: proxy.size.width * CGFloat(total > 0 ? Double(node.size) / Double(total) : 0))
                        }
                }
                .frame(height: 3)
            }
            Spacer(minLength: AOMSpace.x2)
            VStack(alignment: .trailing, spacing: 1) {
                Text(StorageTreemap.sizeText(node)).font(AOMFont.callout).monospacedDigit()
                if node.isFolder, node.fileCount > 0 {
                    Text("\(node.fileCount.formatted()) files").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
            }
            if node.canOpen { Image(systemName: "chevron.right").font(AOMFont.badge).foregroundStyle(AOMColor.textTertiary) }
        }
        .help(tip)
        .accessibilityElement(children: .combine)
        .accessibilityHint(node.canOpen ? "Press Return to open the folder" : "")
    }
}

/// The map: one rectangle per item, area by size, laid out squarified.
struct StorageTreemap: View {
    let node: StorageNode
    let selection: StorageNode.ID?
    let tapped: (StorageNode) -> Void
    var coloring: StorageColoring = .folders

    var body: some View {
        GeometryReader { proxy in
            let children = node.children.filter { $0.size > 0 }
            let rects = StorageMap.squarify(children.map { Double($0.size) }, in: CGRect(origin: .zero, size: proxy.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                    let rect = rects[index].insetBy(dx: 1, dy: 1)
                    if rect.width > 1, rect.height > 1 {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Self.color(child, index: index, coloring: coloring))
                            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .stroke(child.id == selection ? AOMColor.focusRing : Color.clear, lineWidth: 2))
                            .overlay(alignment: .topLeading) {
                                if rect.width > 64, rect.height > 30 {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(child.name).font(AOMFont.caption.weight(.medium)).lineLimit(1)
                                        Text(Self.sizeText(child)).font(AOMFont.badge).monospacedDigit().opacity(0.85)
                                    }
                                    .foregroundStyle(.white)
                                    // White labels sit on every tile colour; a soft shadow keeps them legible on the light ones.
                                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
                                    .padding(4)
                                }
                            }
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.minX, y: rect.minY)
                            .aomTapTarget(isSelected: child.id == selection) { tapped(child) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(child.name), \(Self.sizeText(child))")
                            .accessibilityHint(child.canOpen ? "Opens the folder" : "")
                            .help("\(child.name) · \(Self.sizeText(child))\(child.canOpen ? " · click to open" : "")")
                    }
                }
            }
            .overlay {
                if children.isEmpty {
                    StorageEmptyState(unreadable: node.unreadable)
                }
            }
        }
        .accessibilityHidden(true)
    }

    static func sizeText(_ node: StorageNode) -> String {
        switch node.kind {
        case .otherVolume: return "Another volume"
        case .link: return "Link"
        default: return node.unreadable ? "Couldn't be read" : SystemStatus.size(node.size)
        }
    }

    static func symbol(_ node: StorageNode) -> String {
        switch node.kind {
        case .folder: return node.unreadable ? "lock" : "folder"
        case .file: return "doc"
        case .link: return "arrowshape.turn.up.right"
        case .otherVolume: return "externaldrive"
        case .smallerItems: return "square.grid.3x3"
        }
    }

    static func color(_ node: StorageNode, index: Int, coloring: StorageColoring) -> Color {
        switch coloring {
        case .folders: return color(node, index: index)
        case .kind:
            guard node.kind == .file else { return node.kind == .folder ? Color(white: 0.6) : Color(white: 0.5) }
            return StorageColoring.kindColor(StorageColoring.kind(of: node.name))
        case .age:
            guard node.kind == .file else { return Color(white: 0.6) }
            return StorageColoring.ageColor(StorageColoring.age(of: node.modified))
        }
    }

    static func color(_ node: StorageNode, index: Int) -> Color {
        switch node.kind {
        case .folder: return Color(hue: (0.58 + Double(index % 7) * 0.045).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.72)
        case .file: return Color(hue: 0.47, saturation: 0.35, brightness: 0.62)
        case .smallerItems, .link, .otherVolume: return Color(white: 0.55)
        }
    }
}

// MARK: - 7.22 rings (DaisyDisk's sunburst)

/// 7.22 (DeepSeek 7.21 report §3.2, DaisyDisk's `TASunburst`): the same
/// folder as rings — the folder in the middle, its items in the first ring,
/// their items in the next, three rings deep. A segment's angle is its share
/// of the folder; click a folder to make it the middle.
enum StorageSunburstLayout {
    struct Segment: Identifiable {
        let node: StorageNode
        let depth: Int
        /// Fractions of a turn, 0 at 12 o'clock, clockwise.
        let start: Double
        let end: Double
        let index: Int
        var id: StorageNode.ID { node.id }
    }

    /// Segments under `root` to `depth` rings, skipping slivers under a
    /// quarter of a degree (they'd be invisible and unclickable).
    static func segments(_ root: StorageNode, depth: Int = 3, minimumSpan: Double = 0.25 / 360) -> [Segment] {
        var out: [Segment] = []
        func walk(_ node: StorageNode, level: Int, start: Double, span: Double) {
            guard level <= depth, node.size > 0 else { return }
            var cursor = start
            for (index, child) in node.children.enumerated() where child.size > 0 {
                let share = span * Double(child.size) / Double(node.size)
                guard share >= minimumSpan else { cursor += share; continue }
                out.append(Segment(node: child, depth: level, start: cursor, end: cursor + share, index: index))
                if child.canOpen { walk(child, level: level + 1, start: cursor, span: share) }
                cursor += share
            }
        }
        walk(root, level: 1, start: 0, span: 1)
        return out
    }

    /// The segment under `point` (view coordinates, centre `center`), given
    /// the hole radius and ring width.
    static func hit(_ point: CGPoint, center: CGPoint, hole: CGFloat, ring: CGFloat, in segments: [Segment]) -> Segment? {
        let dx = point.x - center.x, dy = point.y - center.y
        let radius = (dx * dx + dy * dy).squareRoot()
        guard radius >= hole, ring > 0 else { return nil }
        let depth = Int((radius - hole) / ring) + 1
        var angle = atan2(Double(dx), Double(-dy)) / (2 * .pi)
        if angle < 0 { angle += 1 }
        return segments.first { $0.depth == depth && angle >= $0.start && angle < $0.end }
    }
}

struct StorageSunburst: View {
    let node: StorageNode
    let segments: [StorageSunburstLayout.Segment]
    let selection: StorageNode.ID?
    let tapped: (StorageNode) -> Void
    var coloring: StorageColoring = .folders
    @State private var hovered: StorageNode.ID?

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let hole = side * 0.16
            let ring = (side / 2 - hole - 4) / 3
            ZStack {
                Canvas { context, _ in
                    for segment in segments {
                        let inner = hole + ring * CGFloat(segment.depth - 1) + 1
                        let outer = inner + ring - 2
                        let a0 = Angle.degrees(segment.start * 360 - 90), a1 = Angle.degrees(segment.end * 360 - 90)
                        var path = Path()
                        path.addArc(center: center, radius: outer, startAngle: a0, endAngle: a1, clockwise: false)
                        path.addArc(center: center, radius: inner, startAngle: a1, endAngle: a0, clockwise: true)
                        path.closeSubpath()
                        // Deeper rings fade, so the first ring reads first.
                        let base = StorageTreemap.color(segment.node, index: segment.index, coloring: coloring)
                        let dimmed = segment.depth == 1 ? 1.0 : (segment.depth == 2 ? 0.78 : 0.58)
                        context.fill(path, with: .color(base.opacity(hovered == segment.id ? 1 : dimmed)))
                        if segment.id == selection || segment.id == hovered {
                            context.stroke(path, with: .color(AOMColor.focusRing), lineWidth: 2)
                        }
                    }
                }
                VStack(spacing: 2) {
                    let shown = segments.first { $0.id == hovered }?.node ?? node
                    Text(shown.name).font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                    Text(StorageTreemap.sizeText(shown)).font(AOMFont.callout).monospacedDigit().foregroundStyle(AOMColor.textGuide)
                }
                .frame(width: hole * 1.7)
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase {
                    hovered = StorageSunburstLayout.hit(point, center: center, hole: hole, ring: ring, in: segments)?.id
                } else { hovered = nil }
            }
            .gesture(SpatialTapGesture().onEnded { value in
                if let segment = StorageSunburstLayout.hit(value.location, center: center, hole: hole, ring: ring, in: segments) {
                    tapped(segment.node)
                }
            })
            .animation(AOMMotion.quick, value: node.id)
            .overlay {
                if segments.isEmpty {
                    StorageEmptyState(unreadable: node.unreadable)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// 7.23: how the map is coloured. Kind is read from the name; age from the
/// file's modification date, which the scan reads with its size.
enum StorageColoring: String, CaseIterable, Identifiable {
    case folders, kind, age
    var title: String {
        switch self {
        case .folders: "By Folder"
        case .kind: "By Kind"
        case .age: "By Age"
        }
    }

    enum FileKind: String, CaseIterable { case image, video, audio, document, archive, code, app, other }
    enum Age: Int, CaseIterable { case week, month, year, older, unknown }

    /// Pure: a file's kind from its extension.
    static func kind(of name: String) -> FileKind {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "gif", "tiff", "tif", "webp", "raw", "cr2", "nef", "dng", "psd", "svg", "bmp": return .image
        case "mov", "mp4", "m4v", "avi", "mkv", "webm", "mts": return .video
        case "mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "caf", "ogg", "logicx": return .audio
        case "pdf", "doc", "docx", "pages", "key", "keynote", "numbers", "xls", "xlsx", "ppt", "pptx", "txt", "md", "rtf", "epub", "hwp", "hwpx": return .document
        case "zip", "dmg", "pkg", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "iso", "xip": return .archive
        case "swift", "py", "js", "ts", "c", "h", "m", "cpp", "rs", "go", "java", "kt", "rb", "sh", "json", "yml", "yaml", "html", "css": return .code
        case "app": return .app
        default: return .other
        }
    }

    /// Pure: a modification date's bucket.
    static func age(of date: Date?, now: Date = Date()) -> Age {
        guard let date else { return .unknown }
        let days = now.timeIntervalSince(date) / 86_400
        if days < 7 { return .week }
        if days < 31 { return .month }
        if days < 365 { return .year }
        return .older
    }

    static func kindColor(_ kind: FileKind) -> Color {
        switch kind {
        case .image: Color(hue: 0.92, saturation: 0.5, brightness: 0.8)
        case .video: Color(hue: 0.0, saturation: 0.55, brightness: 0.78)
        case .audio: Color(hue: 0.08, saturation: 0.6, brightness: 0.85)
        case .document: Color(hue: 0.58, saturation: 0.55, brightness: 0.78)
        case .archive: Color(hue: 0.13, saturation: 0.55, brightness: 0.75)
        case .code: Color(hue: 0.38, saturation: 0.5, brightness: 0.7)
        case .app: Color(hue: 0.75, saturation: 0.45, brightness: 0.78)
        case .other: Color(white: 0.62)
        }
    }

    static func ageColor(_ age: Age) -> Color {
        switch age {
        case .week: Color(hue: 0.38, saturation: 0.6, brightness: 0.72)
        case .month: Color(hue: 0.2, saturation: 0.55, brightness: 0.78)
        case .year: Color(hue: 0.1, saturation: 0.55, brightness: 0.82)
        case .older: Color(hue: 0.02, saturation: 0.55, brightness: 0.75)
        case .unknown: Color(white: 0.6)
        }
    }

    static func title(_ kind: FileKind) -> String { kind.rawValue.capitalized }
    static func title(_ age: Age) -> String {
        switch age {
        case .week: "This week"
        case .month: "This month"
        case .year: "This year"
        case .older: "Older"
        case .unknown: "Unknown"
        }
    }
}

/// 7.40: an empty or unreadable folder in the map or the rings says why,
/// in the shared empty-state layout, instead of one grey line.
struct StorageEmptyState: View {
    let unreadable: Bool

    var body: some View {
        if unreadable {
            AOMEmptyState.noPermission(.fullDiskAccess, "Couldn't be read",
                                       message: "macOS didn't let AOM look inside this folder. Full Disk Access allows it.")
        } else {
            AOMEmptyState("Nothing here takes space", systemImage: "square.dashed",
                          message: "This folder is empty or holds only empty files.")
        }
    }
}

struct StorageColoringLegend: View {
    let coloring: StorageColoring

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if coloring == .kind {
                ForEach(StorageColoring.FileKind.allCases, id: \.self) { item(StorageColoring.title($0), StorageColoring.kindColor($0)) }
            } else {
                ForEach(StorageColoring.Age.allCases.filter { $0 != .unknown }, id: \.self) { item(StorageColoring.title($0), StorageColoring.ageColor($0)) }
            }
        }
        .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1)
        .background(.regularMaterial, in: Capsule())
    }

    private func item(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(AOMFont.caption)
        }
    }
}


/// 8.17 (U11): the Collector's bar. A total is an upper bound: hard links,
/// clones and files still open can return less.
private struct StorageCollectorBar: View {
    @ObservedObject var model: StorageMapModel

    var body: some View {
        if !model.collected.isEmpty || model.collectorNote != nil {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if !model.collected.isEmpty {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: "tray.full").accessibilityHidden(true)
                        let total = model.collected.reduce(Int64(0)) { $0 + $1.size }
                        Text("Collector: \(model.collected.count) \(model.collected.count == 1 ? "item" : "items"), up to \(SystemStatus.size(total))")
                            .font(AOMFont.callout).monospacedDigit()
                        Menu("Items") {
                            ForEach(model.collected) { item in
                                Button("Remove \(item.url.lastPathComponent)") { model.uncollect(item.url) }
                            }
                        }
                        .fixedSize()
                        Spacer()
                        Button("Clear") { model.clearCollector() }
                        Button(model.moving ? "Moving…" : "Move to Trash…") { confirm() }
                    }
                    .disabled(model.moving)
                }
                if let note = model.collectorNote {
                    Text(note).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(AOMSpace.x2)
            .aomCard(padding: 0)
        }
    }

    private func confirm() {
        let count = model.collected.count
        let names = model.collected.prefix(8).map { FolderRulesSafety.display($0.url) }.joined(separator: "\n")
        guard AOMDelete.ask(.several, "Move \(count) \(count == 1 ? "Item" : "Items") to the Trash?",
                            names + (count > 8 ? "\nand \(count - 8) more" : "") + "\n\nFinder's Put Back works for each one.",
                            button: "Move to Trash") else { return }
        model.trashCollected()
    }
}

/// 8.17 (U11): space the map can't put in a folder, in words.
private struct StorageHiddenSpaceView: View {
    @ObservedObject var model: StorageMapModel
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if let report = model.hidden {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    ForEach(report.lines, id: \.self) { line in
                        Text(line).font(AOMFont.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    if !report.snapshots.isEmpty {
                        Text(report.snapshots.prefix(6).joined(separator: "\n"))
                            .font(AOMFont.caption.monospaced()).foregroundStyle(AOMColor.textGuide)
                            .textSelection(.enabled)
                    }
                }
            } else if model.hiddenMissing {
                Text("macOS gave no figures for this disk.").font(AOMFont.callout)
            } else if model.hiddenRead {
                ProgressView().controlSize(.small)
            }
        } label: {
            Text("Hidden Space").font(AOMFont.callout)
        }
        .onChange(of: expanded) { _, open in if open { model.readHiddenSpace() } }
    }
}
