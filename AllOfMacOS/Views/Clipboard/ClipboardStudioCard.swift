import AOMCore
import AppKit
import Combine
import SwiftUI

/// The grid and its keyboard share the exact same pitch, even after a resize.
enum ClipboardBoardCursor {
    /// A compact board keeps four legible previews at the minimum window.
    /// The actual grid and arrow keys use this one measurement.
    static let libraryGap = AOMSpace.x3
    static func libraryLayout(width: CGFloat) -> (columns: Int, side: CGFloat) {
        layout(width: width, gap: libraryGap, minimumSide: ClipboardStudioCard.compactMinimum)
    }

    static func layout(width: CGFloat, gap: CGFloat, minimumSide: CGFloat = 204) -> (columns: Int, side: CGFloat) {
        let count = columns(width: width, side: minimumSide, gap: gap)
        let available = (width - CGFloat(count - 1) * gap) / CGFloat(count)
        return (count, min(ClipboardStudioCard.side, max(1, available.rounded(.down))))
    }

    static func columns(width: CGFloat, side: CGFloat, gap: CGFloat) -> Int {
        max(1, Int((width + gap) / (side + gap)))
    }

    static func destination(_ key: KeyEquivalent, from index: Int?, count: Int, columns: Int,
                            rtl: Bool = false) -> Int? {
        guard count > 0, columns > 0 else { return nil }
        if key == .home { return 0 }
        if key == .end { return count - 1 }
        guard let index, (0..<count).contains(index) else { return 0 }
        switch key {
        case .leftArrow, .rightArrow:
            let forward = (key == .rightArrow) != rtl
            return min(count - 1, max(0, index + (forward ? 1 : -1)))
        case .upArrow: return index < columns ? index : index - columns
        case .downArrow:
            let nextRow = (index / columns + 1) * columns
            return nextRow < count ? min(index + columns, count - 1) : index
        default: return nil
        }
    }
}

/// A pinboard's colour by name: its dot in the gallery and its colour in the
/// filter bar.
func clipboardBoardColor(_ name: String) -> Color {
    switch name.lowercased() {
    case "blue": return .blue
    case "purple": return .purple
    case "pink": return .pink
    case "red": return .red
    case "orange": return .orange
    case "yellow": return .yellow
    case "green": return .green
    default: return .gray
    }
}

// MARK: - Clipboard Studio Card

struct ClipboardStudioCard: View, Equatable {
    let entry: ClipboardEntry
    let age: String
    let cardSide: CGFloat
    let query: String
    @State private var isHovered = false
    /// The menu of a right-click, or one of the footer's lists, is open.
    @State private var isMenuOpen = false
    @State private var isListOpen = false
    @State private var characters: (version: UUID, count: Int)?
    let isSelected: Bool
    /// False while the search field has the keyboard: the selection greys.
    let keyboardHere: Bool
    let boards: [ClipboardPinboard]
    /// Whether it is among those being picked; nil: nothing is.
    let mark: Bool?
    let isPicking: Bool
    /// The keys are on it while others are picked.
    let isAtCursor: Bool
    /// Some of what can be done to this one, whatever else is chosen.
    let own: @MainActor (Set<AOMVerb>) -> [AOMBarAction]
    /// The menu.
    let actions: @MainActor () -> [AOMBarAction]
    private var appIcon: NSImage? { AppMetadataCache.shared.icon(for: entry.sourceBundleID) }
    /// 9.16.0: Hide Contents redraws the cards whatever `==` says of them.
    @ObservedObject private var preferences = ClipboardPreferences.shared

    /// What the card shows and what its actions check a clip against; no
    /// payload is compared. Changing focus redraws the selected card. 9.2
    /// (re-review 04-14): the store's revision stood for all of it, so one more
    /// copy, or one pin, drew every card on the page again.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry.looksLike(rhs.entry) && lhs.age == rhs.age &&
        lhs.cardSide == rhs.cardSide && lhs.query == rhs.query &&
        lhs.isSelected == rhs.isSelected && (!lhs.isSelected || lhs.keyboardHere == rhs.keyboardHere) &&
        lhs.mark == rhs.mark && lhs.isPicking == rhs.isPicking && lhs.isAtCursor == rhs.isAtCursor &&
        lhs.boards.elementsEqual(rhs.boards) { $0.id == $1.id && $0.name == $1.name && $0.color == $1.color }
    }

    /// 7.46 (Paste's card): a square object, a header line with the source and
    /// the time, the content as the body, and a quiet footer that turns into
    /// the quick actions on hover. 7.66: the header is one neutral line.
    nonisolated static let side: CGFloat = 232
    /// Room for the header line and at least 100 pt of preview.
    nonisolated static let compactMinimum: CGFloat = 164
    private var compact: Bool { cardSide < Self.side - AOMSpace.x6 }
    static let headerHeight: CGFloat = 36
    static let footerHeight: CGFloat = 34

    private var pinned: [ClipboardPinboard] { boards.filter { entry.pinboardIDs.contains($0.id) } }

    /// The quiet line under the content: what the item is, in numbers or words.
    @ViewBuilder private var metadata: some View {
        if let note = entry.note, entry.hasNote, !ClipboardVeil.hides(entry) {
            // 8.17 (U02): a note's first line, 60 characters at most; the whole note in help and VoiceOver.
            Label(String((note.split(separator: "\n").first.map(String.init) ?? note).prefix(60)), systemImage: "note.text")
                .help(note)
                .accessibilityLabel("Note: \(note)")
        } else if entry.kind == .text {
            let cached = characters?.version == entry.contentVersion ? characters?.count : nil
            if let count = cached ?? ClipboardCardSnippet.immediateCount(entry.text) {
                Text(count == 1 ? "1 character" : "\(count.formatted()) characters")
            } else {
                // Only visible, long text clips need a separate counting task.
                Text(entry.kind.displayName)
                    .aomVisibleTask(id: entry.contentVersion) {
                        let content = await ClipboardPreviewCache.shared.content(for: entry)
                        guard !Task.isCancelled else { return }
                        characters = (entry.contentVersion, content.characterCount ?? entry.previewText.count)
                    }
            }
        } else {
            Text(nonTextMetadata)
        }
    }

    private var nonTextMetadata: String {
        switch entry.kind {
        case .text: return entry.kind.displayName
        case .file:
            let count = entry.fileURLs.count
            return count == 1 ? "1 file" : "\(count) files"
        case .link, .color, .image:
            return entry.sourceName ?? entry.kind.displayName
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerStrip
            Group {
                if ClipboardVeil.hides(entry) { ClipboardVeilFace(entry: entry) } else { Preview(entry: entry, query: query) }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(entry.kind == .image ? AOMColor.sunken : AOMColor.object)
                .clipped()
            footer
        }
        .frame(width: cardSide, height: cardSide)
        // The selection ring and the hover lift come from the object card (7.46).
        .aomObjectCard(selected: isSelected, dimSelection: !keyboardHere, radius: AOMRadius.card)
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .overlay {
            if isAtCursor {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    .strokeBorder(AOMColor.text, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) { AOMPickMark(isPicked: mark).padding(AOMSpace.x2) }
        .aomActionMenu(ring: isSelected || isAtCursor ? nil : AOMRadius.card, isOpen: $isMenuOpen, actions)
        .onHover { isHovered = $0 }
        .aomAnimation(.quick, value: isHovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(entry.kind.displayName): \(ClipboardVeil.name(entry))")
        .accessibilityActions { AOMSpokenActions(actions) }
    }

    /// 7.66 (redesign P0): the source as its app's icon at 16 pt beside the
    /// title and the time — not a band of the app's colour, which repeated
    /// one hue across a board of one app's clips.
    private var headerStrip: some View {
        let title = ClipboardCardTitle.header(entry)
        let origin = [entry.sourceName, age].compactMap { $0 }.aomMetaLine()
        return HStack(spacing: AOMSpace.x2) {
            Group {
                if let appIcon {
                    Image(nsImage: appIcon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: entry.kind.symbol).aomText(AOMFont.caption, AOMColor.textSecondary)
                }
            }
            .frame(width: AOMIcon.row, height: AOMIcon.row)
            .accessibilityHidden(true)
            Text(title)
                .aomText(AOMFont.headline, AOMColor.text)
                .lineLimit(1)
            Spacer(minLength: AOMSpace.x1)
            Text(age)
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel(origin)
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: compact ? AOMSize.rowStandard : Self.headerHeight)
        .help(origin)
    }

    /// The footer: the metadata at rest; Copy, the pinboards and "…" while
    /// hovered or selected, as at the end of a row. Pinboards are dots at the end.
    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            if !isPicking, isHovered || isSelected || isListOpen {
                AOMRowActions(target: "Clip", symbols: own(ClipActionList.row), isOpen: $isListOpen, actions: actions)
                Spacer(minLength: 0)
            } else {
                Image(systemName: entry.kind.symbol)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                metadata
                    .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: AOMSpace.x1)
                let pins = pinned
                if !pins.isEmpty {
                    HStack(spacing: AOMSpace.x1) {
                        ForEach(pins.prefix(4)) { board in
                            Circle().fill(clipboardBoardColor(board.color)).frame(width: 7, height: 7)
                        }
                        if pins.count > 4 {
                            Text("+\(pins.count - 4)").font(AOMFont.caption.monospacedDigit())
                                .foregroundStyle(AOMColor.textGuide)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Pinned to " + pins.map(\.name).joined(separator: ", "))
                }
            }
        }
        .buttonStyle(.borderless)
        .aomText(AOMFont.callout, AOMColor.textGuide)
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: compact ? AOMSize.rowStandard : Self.footerHeight)
        .frame(maxWidth: .infinity)
        .background(AOMColor.sunken)
    }

    nonisolated fileprivate static func isLikelyCode(_ text: String) -> Bool {
        ["func ", "struct ", "class ", "import ", "const ", "var ", "let ", "def ", "return ", "{", "}"].contains { text.contains($0) }
    }
}


extension ClipboardStudioCard {
    /// The content of one item, made for its kind. `large` is the library's
    /// preview pane: full text, a bigger image and the whole link.
    struct Preview: View {
        let entry: ClipboardEntry
        var large = false
        var onOpenLink: (() -> Void)? = nil
        var onImageSummary: ((String) -> Void)? = nil
        var query = ""
        @Environment(\.aomPageActivity) private var pageActivity
        @State private var decoded: (revision: UUID, thumbnail: ClipboardThumbnailCache.Preview)?
        private var thumbnail: ClipboardThumbnailCache.Preview? {
            decoded?.revision == entry.contentVersion ? decoded?.thumbnail : nil
        }

        var body: some View {
            if entry.kind == .image {
                content.aomVisibleTask(id: entry.contentVersion) {
                    guard thumbnail == nil else { return }
                    let snapshot = entry
                    let result = await ClipboardThumbnailCache.shared.preview(of: snapshot)
                    guard !Task.isCancelled, pageActivity.isActive else { return }
                    guard let result else { onImageSummary?("Image unavailable"); return }
                    decoded = (snapshot.contentVersion, result)
                    onImageSummary?(result.dimensions == "Image" ? "Image" : "\(result.dimensions) pixels")
                }
            } else {
                content
            }
        }

        private func textPreview(_ snippet: ClipboardSnippet) -> Text {
            if !large, !query.isEmpty, !ClipboardPanelState.asksForMeaning(query) {
                let search = ClipboardSearchQuery(query)
                if !search.highlightValues.isEmpty {
                    return Text(search.highlighted(entry.text ?? entry.previewText, limit: 280))
                }
            }
            return snippet.isCode ? Text(snippet.colored) : Text(verbatim: snippet.text)
        }

        @ViewBuilder private var content: some View {
            switch entry.kind {
            case .color:
                let hex = entry.text ?? "#000000"
                let swatch = ClipboardColorEditor.color(hex) ?? .black
                let opaque = swatch.withAlphaComponent(1)
                Rectangle().fill(Color(nsColor: swatch))
                    .frame(minHeight: large ? AOMSize.tileMin : nil)
                    .overlay {
                        Text(hex.uppercased())
                            .font(AOMFont.mono.weight(.semibold))
                            .foregroundStyle(AOMSwatchContrast.prefersBlack(opaque) ? Color.black : Color.white)
                            .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x0_5)
                            .background(Color(nsColor: opaque), in: RoundedRectangle(cornerRadius: AOMRadius.panel))
                    }
            case .image:
                if let image = thumbnail?.image {
                    // Edge to edge in a card (Paste); the inspector keeps a margin.
                    Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .padding(large ? AOMSpace.x2 : 0)
                        .overlay(alignment: .bottomTrailing) {
                            if let size = thumbnail?.dimensions {
                                Text(size).font(AOMFont.badge).monospacedDigit()
                                    .padding(.horizontal, AOMSpace.x1).padding(.vertical, AOMSpace.x0_5)
                                    .aomMediaBadge()
                                    .padding(AOMSpace.x2)
                            }
                        }
                } else {
                    Image(systemName: "photo").font(AOMFont.title.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                }
            case .link:
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    let address = entry.text ?? ""
                    Text(URL(string: address)?.host ?? "Link")
                        .aomText(AOMFont.pageStatus, AOMColor.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(large ? address : String(address.prefix(220)))
                        .aomText(large ? AOMFont.body : AOMFont.callout, AOMColor.textGuide)
                        .lineLimit(large ? nil : 4)
                        .textSelection(.enabled)
                    if large, let onOpenLink {
                        Button("Open in Browser", action: onOpenLink).buttonStyle(AOMSoftButtonStyle())
                    }
                    Spacer(minLength: 0)
                }
                .padding(large ? 0 : AOMSpace.x3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .file:
                VStack(spacing: AOMSpace.x2) {
                    let files = entry.fileURLs
                    if let url = files.first {
                        let side = large ? AOMFeatureSize.fileIconLarge : AOMFeatureSize.fileIcon
                        Image(nsImage: AppMetadataCache.shared.fileIcon(for: url)).resizable().scaledToFit()
                            .frame(width: side, height: side)
                    } else {
                        Image(systemName: "doc.fill").font(AOMFont.hero.weight(.regular)).foregroundStyle(AOMColor.textSecondary)
                    }
                    Text(files.count > 1 ? "\(files.first?.lastPathComponent ?? "") +\(files.count - 1)"
                         : files.first?.lastPathComponent ?? "File")
                        .aomText(AOMFont.caption.weight(.medium), AOMColor.text)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                        // 9.3.1: which files they are; of several only the
                        // first was named anywhere.
                        .help(files.prefix(20).map(\.path).joined(separator: "\n") + (files.count > 20 ? "\n…" : ""))
                }
                .padding(AOMSpace.x2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .text:
                let snippet = ClipboardSnippet.of(entry, limit: large ? 16_000 : 280)
                let code = snippet.isCode
                let prominent = !large && !code && snippet.isShort
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    if prominent {
                        textPreview(snippet)
                            .font(AOMFont.title)
                            .lineLimit(3)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        textPreview(snippet)
                            .aomText(code ? (large ? AOMFont.body : AOMFont.callout).monospaced() : AOMFont.body, AOMColor.text)
                            .lineSpacing(AOMSpace.x0_5)
                            .lineLimit(large ? nil : 6)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, maxHeight: large ? nil : .infinity, alignment: .topLeading)
                            .mask {
                                if large {
                                    Rectangle()
                                } else {
                                    LinearGradient(stops: [.init(color: .black, location: 0.80), .init(color: .clear, location: 1)],
                                                   startPoint: .top, endPoint: .bottom)
                                }
                            }
                    }
                    if large, snippet.isCut {
                        Text("Preview shortened. Copy includes the full text.")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                }
                .padding(large ? 0 : AOMSpace.x3)
                .frame(maxWidth: .infinity, maxHeight: large ? nil : .infinity, alignment: .topLeading)
            }
        }

    }
}

/// The start of a text clip as a card or the detail shows it: cut, told from
/// code and colored once for each content. 9.2 (re-review 04-15): the detail
/// did that for 16,000 characters at every pass of the page.
@MainActor
final class ClipboardSnippet {
    let text: String
    let isCut: Bool
    let isCode: Bool
    let isShort: Bool
    private(set) lazy var colored = ClipboardCodeHighlighter.attributed(text)

    init(_ full: String, limit: Int) {
        let end = full.index(full.startIndex, offsetBy: limit, limitedBy: full.endIndex) ?? full.endIndex
        text = String(full[..<end])
        isCut = end < full.endIndex
        isCode = ClipboardStudioCard.isLikelyCode(text)
        isShort = ClipboardCardSnippet.isShort(text)
    }

    private static let known: NSCache<NSString, ClipboardSnippet> = {
        let cache = NSCache<NSString, ClipboardSnippet>()
        cache.countLimit = 300
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()
    /// 9.3.1: they go three minutes after the last one shown. Colored code is
    /// many small pieces of memory, which the limit above doesn't count.
    private static let idle = ClipboardIdleClear(after: 180) {
        Task { @MainActor in ClipboardSnippet.known.removeAllObjects() }
    }

    static func of(_ entry: ClipboardEntry, limit: Int) -> ClipboardSnippet {
        idle.touch()
        let key = "\(entry.contentVersion.uuidString):\(limit)" as NSString
        if let snippet = known.object(forKey: key) { return snippet }
        let snippet = ClipboardSnippet(entry.text ?? entry.previewText, limit: limit)
        known.setObject(snippet, forKey: key, cost: snippet.text.utf8.count)
        return snippet
    }
}

/// Dragging an item out of the library: its files, its link or its text,
/// the way the shelf hands them to other apps (#100).
@MainActor
enum ClipboardStudioDrag {
    static func provider(for entry: ClipboardEntry) -> NSItemProvider {
        guard !entry.hasExpired(at: Date()) else { return NSItemProvider() }
        let provider = externalProvider(for: entry)
        let id = entry.id
        // Private identity supplements the original public drag representation.
        provider.registerDataRepresentation(forTypeIdentifier: PasteClipboardDrag.entryType, visibility: .ownProcess) { done in
            done(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    static func canPin(_ entry: ClipboardEntry, to board: UUID, now: Date = Date()) -> Bool {
        !entry.pinboardIDs.contains(board) && !entry.hasExpired(at: now)
    }

    private static func externalProvider(for entry: ClipboardEntry) -> NSItemProvider {
        if let url = entry.fileURLs.first {
            return NSItemProvider(object: url as NSURL)
        }
        if entry.kind == .image, let type = entry.imageType { return picture(entry, type: type) }
        if entry.kind == .link, let url = URL(string: (entry.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) {
            return NSItemProvider(object: url as NSURL)
        }
        return NSItemProvider(object: (entry.text ?? entry.title) as NSString)
    }

    /// The picture as it was copied, and as TIFF for an app that takes only
    /// that. 9.2 (re-review 04-17): read when an app asks for it, off the main
    /// thread; taking hold of a card decrypted and decoded it first.
    private static func picture(_ entry: ClipboardEntry, type: String) -> NSItemProvider {
        let provider = NSItemProvider()
        let tiff = NSPasteboard.PasteboardType.tiff.rawValue
        for wanted in type == tiff ? [tiff] : [type, tiff] {
            provider.registerDataRepresentation(forTypeIdentifier: wanted, visibility: .all) { done in
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = entry.imageData(caching: false)
                    let picture = wanted == type ? data : data.flatMap { NSBitmapImageRep(data: $0)?.tiffRepresentation }
                    done(picture, picture == nil ? CocoaError(.fileReadUnknown) : nil)
                }
                return nil
            }
        }
        return provider
    }
}

/// D16: which saved pinboard and type filter to restore. A pinboard that was
/// deleted meanwhile, or a value an older build wrote, restores nothing.
enum ClipboardLibraryFilterMemory {
    static func restore(board: String, kind: String, boards: [UUID]) -> (board: UUID?, kind: ClipboardEntry.Kind?) {
        let id = UUID(uuidString: board).flatMap { boards.contains($0) ? $0 : nil }
        return (id, ClipboardEntry.Kind(rawValue: kind))
    }
}

/// 7.34 (spec UX-03): a locked history says why in one line, when AOM asks
/// again, and offers Try Again; while macOS shows its prompt it says to answer
/// it. The list comes back by itself once the key is allowed (the store
/// publishes the loaded history). Shown on the Clipboard page and the shelf.
struct ClipboardLockNotice: View {
    @ObservedObject var store: ClipboardStore
    var compact = false

    var body: some View {
        if store.storageStatus == .transientFailure {
            // One line when it fits; in a narrow shelf or a longer
            // translation the sentences wrap and the action goes under them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    lock
                    sentences(wrap: false)
                    Spacer(minLength: AOMSpace.x2)
                    action
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    HStack(alignment: .top, spacing: AOMSpace.x2) { lock; sentences(wrap: true) }
                    action
                }
            }
            .padding(.horizontal, compact ? AOMSpace.x3 : AOMSpace.x4)
            .padding(.vertical, compact ? AOMSpace.x1 + AOMSpace.x0_5 : AOMSpace.x2)
            .background(AOMColor.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            // 7.35 (review): the button keeps its own focus for VoiceOver and
            // the keyboard; the sentences read as one.
            .accessibilityElement(children: .contain)
        }
    }

    private var lock: some View {
        Image(systemName: "lock.fill")
            .foregroundStyle(AOMColor.warningText)
            .accessibilityHidden(true)
    }

    private func sentences(wrap: Bool) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(ClipboardEmptyContent.lockReason)
                .aomText(AOMFont.callout.weight(.medium), AOMColor.warningText)
            Text(ClipboardEmptyContent.lockRetryTimes)
                .aomText(AOMFont.caption, AOMColor.textGuide)
        }
        .lineLimit(wrap ? nil : 1)
        .fixedSize(horizontal: false, vertical: wrap)
        .accessibilityElement(children: .combine)
        // 7.36 (Codex Clipboard P1): VoiceOver can try again from the notice.
        .accessibilityActions {
            if !store.isLoading {
                Button("Try Again") { Task { await store.retrySavingNow() } }
            }
        }
    }

    @ViewBuilder private var action: some View {
        if store.isLoading {
            HStack(spacing: AOMSpace.x1) {
                ProgressView().controlSize(.small)
                Text("Requesting Keychain access…")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
        } else {
            Button("Try Again") { Task { await store.retrySavingNow() } }
                .controlSize(compact ? .small : .regular)
                .help("Ask macOS for access to the key that unlocks clipboard history")
        }
    }
}
