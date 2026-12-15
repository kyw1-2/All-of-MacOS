import AOMCore
import AppKit
import SwiftUI

// AOM 7.0: the launcher's split preview (Raycast's List detail). Clipboard
// History shows the selected clip as its Paste card with what it is, where
// it came from and when; Window Management shows where the layout puts the
// front window on a miniature screen.

/// The selected clip, large, with its facts under it.
struct AOMLauncherClipDetail: View {
    let entry: ClipboardEntry
    @State private var thumbnail: ClipboardThumbnailCache.Preview?
    @State private var characterCount: Int?
    @State private var imageUnavailable = false

    var body: some View {
        let concealed = ClipboardSecretDisplay.conceals(entry)
        return ScrollView { AOMOverlayScrollers {
            VStack(spacing: AOMSpace.x3) {
                if concealed {
                    Label(ClipboardSecretDisplay.rowLabel, systemImage: "lock.fill")
                        .aomText(AOMFont.headline, AOMCraftColor.ink)
                } else if let image = thumbnail?.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 210)
                    if let ocr = entry.recognizedText, !ocr.isEmpty {
                        Text(String(ocr.prefix(100))).aomText(AOMFont.caption, AOMColor.textGuide)
                    }
                } else if imageUnavailable {
                    Label("Preview unavailable", systemImage: "photo")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                } else if let content = cardContent {
                    AOMPasteCraftCard(model: model(content), isSelected: false, showsQuickBadge: false)
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading preview")
                }
                VStack(spacing: 0) {
                    fact("Type", entry.kind.displayName)
                    fact("From", entry.sourceName ?? "Unknown app")
                    fact("Copied", AOMRelativeTime.string(entry.lastCopiedAt))
                    if !concealed {
                        if let thumbnail, thumbnail.image != nil { fact("Dimensions", thumbnail.dimensions) }
                        if let characterCount { fact("Length", "\(characterCount.formatted()) characters") }
                        if entry.kind == .link, let text = entry.text { fact("Address", URL(string: text)?.host ?? text) }
                        if entry.kind == .file { fact("Items", "\(entry.fileURLs.count)") }
                    }
                }
            }
            .padding(AOMSpace.x4)
            .frame(maxWidth: .infinity)
        }}
        .scrollBounceBehavior(.basedOnSize)
        .task(id: concealed ? nil : entry.contentVersion) {
            imageUnavailable = false
            guard !concealed else { thumbnail = nil; characterCount = nil; return }
            let snapshot = entry
            if snapshot.kind == .text, snapshot.text != nil {
                if let count = ClipboardCardSnippet.immediateCount(snapshot.text) {
                    characterCount = count
                    return
                }
                let count = await Task.detached(priority: .utility) { snapshot.text?.count }.value
                if !Task.isCancelled { characterCount = count }
            } else if snapshot.kind == .image {
                let data = await Task.detached(priority: .userInitiated) { snapshot.imageData }.value
                guard !Task.isCancelled else { return }
                guard let data else { imageUnavailable = true; return }
                let result = await ClipboardThumbnailCache.shared.cancellablePreview(
                    id: snapshot.id, revision: snapshot.contentVersion, data: data
                )
                if !Task.isCancelled { thumbnail = result; imageUnavailable = result?.image == nil }
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(AOMCraftColor.inkSecondary)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(AOMCraftColor.ink).lineLimit(1).truncationMode(.middle)
        }
        .font(AOMFont.callout)
        .frame(height: 26)
        .overlay(alignment: .bottom) { Rectangle().fill(AOMCraftColor.hairline).frame(height: 0.5) }
    }

    private func model(_ content: AOMPasteCardModel.ContentKind) -> AOMPasteCardModel {
        let metadata = AppMetadataCache.shared
        return AOMPasteCardModel(id: entry.id,
                                 headerTitle: entry.kind == .text || entry.kind == .link ? entry.kind.displayName : entry.title,
                                 relativeTime: AOMRelativeTime.string(entry.lastCopiedAt),
                                 sourceColor: metadata.bannerColor(for: entry.sourceBundleID, name: entry.sourceName),
                                 sourceAppIcon: metadata.icon(for: entry.sourceBundleID),
                                 content: content, quickIndex: nil)
    }

    private var cardContent: AOMPasteCardModel.ContentKind? {
        switch entry.kind {
        case .text:
            let text = entry.previewText
            if Self.looksLikeCode(text) { return .code(snippet: text, language: "Code") }
            if entry.text != nil, characterCount == nil, text.utf8.prefix(4_000).count == 4_000 { return nil }
            return .text(body: text, charCount: characterCount ?? text.count)
        case .link:
            let address = entry.text ?? entry.title
            return .link(title: entry.title, host: URL(string: address)?.host ?? "Link", urlString: address)
        case .image: return nil // The bounded image uses the full inspector width.
        case .color:
            let hex = entry.text ?? entry.title
            return .color(hex: hex, nsColor: ClipboardColorEditor.color(hex) ?? .gray)
        case .file:
            let urls = entry.fileURLs
            let folder = urls.first.map { ($0.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath } ?? ""
            return .files(names: urls.map(\.lastPathComponent), folderPath: folder,
                          icon: urls.first.map { AppMetadataCache.shared.fileIcon(for: $0) })
        }
    }

    /// Pure: a clip with code's shape (braces, semicolons, indentation).
    static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(20)
        guard lines.count >= 2 else { return false }
        let signals = lines.filter { line in
            line.hasPrefix("    ") || line.hasPrefix("\t") || line.hasSuffix("{") || line.hasSuffix(";")
                || line.hasSuffix("}") || line.contains("func ") || line.contains("def ") || line.contains("=>")
        }.count
        return signals * 2 >= lines.count
    }
}

/// Where a Window Management row puts the front window.
struct AOMLauncherWindowDetail: View {
    let layoutID: String
    let title: String
    let shortcut: String?

    var body: some View {
        if let rect = Self.target(for: layoutID) {
            AOMWindowLayoutMiniPreview(normalizedTarget: rect, title: title, shortcut: shortcut)
        } else {
            VStack(spacing: 10) {
                Image(systemName: layoutID.contains("pin") || layoutID.contains("Pin") ? "pin.circle" : "rectangle.stack")
                    .aomText(.system(size: AOMDisplaySize.glyph, weight: .light), AOMCraftColor.inkTertiary)
                Text(title).font(AOMFont.section).foregroundStyle(AOMCraftColor.ink)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Pure: the layout as a fraction of the screen, origin top-left.
    static func target(for id: String) -> CGRect? {
        let third = 1.0 / 3.0
        switch id.replacingOccurrences(of: "window.", with: "") {
        case "left": return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case "right": return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case "maximize": return CGRect(x: 0, y: 0, width: 1, height: 1)
        case "topHalf": return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case "bottomHalf": return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case "topLeft": return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case "topRight": return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case "bottomLeft": return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case "bottomRight": return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case "leftThird": return CGRect(x: 0, y: 0, width: third, height: 1)
        case "centerThird": return CGRect(x: third, y: 0, width: third, height: 1)
        case "rightThird": return CGRect(x: 2 * third, y: 0, width: third, height: 1)
        case "leftTwoThirds": return CGRect(x: 0, y: 0, width: 2 * third, height: 1)
        case "rightTwoThirds": return CGRect(x: third, y: 0, width: 2 * third, height: 1)
        case "center": return CGRect(x: 0.15, y: 0.12, width: 0.7, height: 0.76)
        default: return nil
        }
    }
}

/// 7.2: the detail of any other row — an emoji large, a file's icon, a
/// person, an event, a snippet's text, a Homebrew package — with its facts.
struct AOMLauncherInfo {
    var title: String
    var symbol: String?
    var glyph: String?
    var image: NSImage?
    /// Longer text under the title (a snippet, a package's summary).
    var body: String?
    var fields: [(String, String)] = []

    init(title: String, symbol: String? = nil, glyph: String? = nil, image: NSImage? = nil, body: String? = nil,
         fields: [(String, String)] = []) {
        self.title = title
        self.symbol = symbol
        self.glyph = glyph
        self.image = image
        self.body = body
        self.fields = fields
    }
}

/// Pick a layout to inspect. This control has no action executor: opening a
/// preview always leaves Apply to the Window Management screen.
struct LauncherLayoutChooser: View {
    struct Choice: Identifiable {
        let id: String
        let title: String
        let rect: CGRect
    }

    static func choices(from items: [QuickCommandPalette.PaletteItem]) -> [Choice] {
        ["left", "right", "maximize", "leftThird", "centerThird", "rightThird"].compactMap { key in
            let id = "window." + key
            guard let item = items.first(where: { $0.id == id }), !item.isDimmed, !item.pushes,
                  !item.primary.isDestructive, let rect = AOMLauncherWindowDetail.target(for: id) else { return nil }
            return Choice(id: id, title: item.title, rect: rect)
        }
    }

    let title: String
    let choices: [Choice]
    let inspect: (String) -> Void

    var body: some View {
        ScrollView { AOMOverlayScrollers {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                Text(title).font(AOMFont.pageTitle).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2), count: 3),
                          spacing: AOMSpace.x3) {
                    ForEach(choices) { choice in
                        Button {
                            inspect(choice.id)
                        } label: {
                            VStack(spacing: AOMSpace.x2) {
                                miniature(choice.rect)
                                Text(choice.title)
                                    .font(AOMFont.callout.weight(.medium))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(AOMSpace.x2)
                            .frame(maxWidth: .infinity, minHeight: 82, alignment: .top)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .aomCalmHover(radius: AOMRadius.well)
                        .accessibilityLabel("Preview \(choice.title)")
                        .help("Preview \(choice.title) in Window Management")
                    }
                }
                AOMDivider()
                Label("Choose a layout to preview it before applying.", systemImage: "macwindow")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(AOMSpace.x5)
        }}
    }

    private func miniature(_ target: CGRect) -> some View {
        LauncherPlacementMark(target: target)
            .fill(AOMColor.textGuide, style: FillStyle(eoFill: true))
            .aspectRatio(1.6, contentMode: .fit)
            .frame(maxWidth: 84)
            .accessibilityHidden(true)
    }
}

/// One path for both the result glyph and the chooser's larger miniature.
/// The cut-out is the usable screen; the inner fill is the exact destination.
struct LauncherPlacementMark: Shape {
    let target: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 6, rect.height > 6 else { return path }
        let radius = max(1, min(AOMRadius.control, rect.width / 9))
        let inside = rect.insetBy(dx: 1, dy: 1)
        let inset = max(1, min(AOMSpace.x1, rect.width / 9))
        let area = rect.insetBy(dx: inset, dy: inset)
        let zone = CGRect(x: area.minX + area.width * target.minX, y: area.minY + area.height * target.minY,
                          width: area.width * target.width, height: area.height * target.height)
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius))
        path.addRoundedRect(in: inside, cornerSize: CGSize(width: radius - 1, height: radius - 1))
        path.addRoundedRect(in: zone, cornerSize: CGSize(width: radius / 2, height: radius / 2))
        return path
    }
}

/// The path and any proposed rule are already known. File metadata can
/// hit a slow volume; never fetch it in a SwiftUI body or for undisplayed
/// rows. A newer selection cancels the write back to this inspector.
struct LauncherFileDetail: View {
    let url: URL
    let image: NSImage?
    let proposedChange: String?
    @State private var facts: [(String, String)] = []

    var body: some View {
        let parent = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        var fields = [("Where", parent)]
        if let proposedChange { fields.append(("Would", proposedChange)) }
        let info = AOMLauncherInfo(title: url.lastPathComponent, image: image, fields: fields + facts)
        return AOMLauncherInfoDetail(info: info)
            .task(id: url) {
                try? await Task.sleep(nanoseconds: 65_000_000)
                guard !Task.isCancelled else { return }
                let selected = url
                let result = await Task.detached(priority: .utility) { Self.metadata(for: selected) }.value
                guard !Task.isCancelled else { return }
                facts = result
            }
    }

    nonisolated private static func metadata(for url: URL) -> [(String, String)] {
        guard let values = try? url.resourceValues(forKeys: [
            .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey, .creationDateKey
        ]) else { return [("Details", "Unavailable")] }
        var result: [(String, String)] = []
        if let kind = values.localizedTypeDescription { result.append(("Kind", kind)) }
        if let size = values.fileSize { result.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))) }
        if let date = values.contentModificationDate { result.append(("Modified", date.formatted(date: .abbreviated, time: .shortened))) }
        if let date = values.creationDate { result.append(("Created", date.formatted(date: .abbreviated, time: .shortened))) }
        return result
    }
}

/// The root summary and tool details share one readable, scrolling
/// inspector. Long paths wrap and are selectable instead of being clipped.
struct AOMLauncherInfoDetail: View {
    let info: AOMLauncherInfo

    var body: some View {
        ScrollView { AOMOverlayScrollers {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                HStack(spacing: AOMSpace.x3) {
                    Group {
                        if let glyph = info.glyph {
                            Text(glyph).font(AOMFont.pageDisplay)
                        } else if let image = info.image {
                            Image(nsImage: image).resizable().interpolation(.high)
                                .frame(width: AOMSpace.x10, height: AOMSpace.x10)
                        } else if let symbol = info.symbol {
                            Image(systemName: symbol).aomText(AOMFont.hero, AOMCraftColor.inkSecondary)
                        }
                    }
                    .accessibilityHidden(true)
                    Text(info.title)
                        .aomText(AOMFont.pageTitle, AOMCraftColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                if let body = info.body, !body.isEmpty {
                    Text(body)
                        .aomText(AOMFont.body, AOMCraftColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !info.fields.isEmpty {
                    AOMDivider()
                    ForEach(info.fields.indices, id: \.self) { index in
                        let field = info.fields[index]
                        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
                            Text(field.0).foregroundStyle(AOMColor.textGuide)
                            Spacer(minLength: 0)
                            Text(field.1).foregroundStyle(AOMCraftColor.ink)
                                .multilineTextAlignment(.trailing)
                                .textSelection(.enabled)
                        }
                        .font(AOMFont.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(AOMSpace.x5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }}
        .scrollBounceBehavior(.basedOnSize)
    }
}
