import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// An item listed as what it is (9.4): words as their first three lines, code
/// in its columns, a link as its page's name over its site, a colour as a field
/// of it, a picture as the picture, a file by its own icon and name. The time
/// and the app it came from stand at the end. Every row was the app's icon and
/// one cut-off line before, so ten copies from Notes looked the same.
/// 9.3 (U2): under the pointer stand the two actions used most and "…", as at
/// the end of every row; 9.4: over the time, so the words don't move for them.
struct ClipboardLibraryRow: View {
    let entry: ClipboardEntry
    let title: AttributedString
    /// The words of the search, marked where they are in the item's own.
    let terms: [String]
    /// Nil for what AOM itself made.
    let source: String?
    /// Not in the Pinned section, whose title already says it.
    let showsPin: Bool
    let isSelected: Bool
    /// The keys are on it while others are picked.
    let isAtCursor: Bool
    /// Whether it is among those being picked; nil: nothing is.
    let mark: Bool?
    let isPicking: Bool
    let onPick: () -> Void
    let onCopy: () -> Void
    let onDrag: () -> NSItemProvider
    /// Some of what can be done to this one, whatever else is chosen.
    let own: @MainActor (Set<AOMVerb>) -> [AOMBarAction]
    /// The menu.
    let actions: @MainActor () -> [AOMBarAction]
    @State private var isHovered = false
    @State private var isMenuOpen = false
    /// One of the lists at the end of the row is.
    @State private var isListOpen = false

    @Environment(\.aomCompactRows) private var compactRows
    @ObservedObject private var preferences = ClipboardPreferences.shared

    var body: some View {
        let showsActions = !isPicking && (isHovered || isListOpen)
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            ClipboardRowFace(entry: entry, title: title, terms: terms, mark: mark)
                .frame(maxWidth: .infinity, alignment: .leading)
            end.opacity(showsActions ? 0 : 1)
        }
        .overlay(alignment: .topTrailing) {
            if showsActions {
                AOMRowActions(target: "Clip", symbols: own(ClipActionList.row), isOpen: $isListOpen, actions: actions)
                    .background(AOMColor.raised, in: Capsule())
                    .overlay { Capsule().strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
            }
        }
        .padding(.vertical, compactRows ? AOMSpace.x0_5 : AOMSpace.x2)
        .frame(minHeight: compactRows ? AOMSize.rowStandard : AOMSize.clipRowMin)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .help(ClipboardVeil.name(entry))
        .simultaneousGesture(TapGesture(count: 2).onEnded { if !isPicking { onCopy() } })
        .onDrag(onDrag)
        .overlay {
            // The list would choose this one alone.
            if isPicking { Color.clear.contentShape(Rectangle()).onTapGesture(perform: onPick).accessibilityHidden(true) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(mark.map { $0 ? "Selected" : "Not selected" } ?? "")
        .aomActionMenu(isOpen: $isMenuOpen, actions)
        .listRowSeparator(.hidden)
        .aomRowPlate(isSelected, ringed: isMenuOpen || isAtCursor)
    }

    private var end: some View {
        VStack(alignment: .trailing, spacing: AOMSpace.x1) {
            Text(AOMRelativeTime.string(entry.lastCopiedAt))
                .aomText(AOMFont.caption.monospacedDigit(), .aomGuide)
                .lineLimit(1)
            HStack(spacing: AOMSpace.x1) {
                if showsPin, !entry.pinboardIDs.isEmpty {
                    Image(systemName: "pin.fill").font(AOMFont.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
                if let icon = AppMetadataCache.shared.icon(for: entry.sourceBundleID), source != nil {
                    Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(width: AOMIcon.row, height: AOMIcon.row)
                        .accessibilityLabel(origin)
                } else {
                    Text(source ?? "").aomText(AOMFont.caption, .aomGuide).lineLimit(1).accessibilityLabel(origin)
                }
            }
        }
        .fixedSize()
        .help(origin)
    }

    /// "Text · Notes": what it is and where it came from, in words.
    private var origin: String { [entry.kind.displayName, source].compactMap { $0 }.aomMetaLine() }
}

/// The item itself, as large as a list lets it be.
private struct ClipboardRowFace: View {
    let entry: ClipboardEntry
    let title: AttributedString
    let terms: [String]
    let mark: Bool?

    var body: some View {
        if ClipboardVeil.hides(entry) { veiled } else { face }
    }

    /// What it is, in the place of what it says.
    private var veiled: some View {
        beside(symbol("eye.slash")) {
            line(AttributedString(ClipboardVeil.words(entry)), AOMFont.headline, false)
            if let count = entry.kind == .text ? ClipboardCardSnippet.immediateCount(entry.text) : nil {
                line(AttributedString(count == 1 ? "1 character" : "\(count.formatted()) characters"), AOMFont.callout, true)
            }
        }
    }

    @ViewBuilder private var face: some View {
        switch entry.kind {
        case .text: words
        case .link: link
        case .color: color
        case .image: picture
        case .file: file
        }
    }

    // MARK: Words

    @ViewBuilder private var words: some View {
        let text = AOMClipWords.opening(entry.text ?? entry.title, limit: 400)
        let isCode = AOMClipWords.looksLikeCode(text)
        HStack(alignment: .top, spacing: AOMSpace.x2) {
            // Nothing of the words is under it.
            AOMPickMark(isPicked: mark)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                // A name someone typed; the one AOM made is the first line itself.
                if isNamed { line(title, AOMFont.headline, false) }
                if isCode {
                    Text(ClipboardCardTitle.marking(text, terms))
                        .aomText(AOMFont.mono, AOMColor.text)
                        .lineLimit(isNamed ? 2 : 4)
                        // Lines keep their columns and end at the edge.
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, AOMSpace.x3)
                        .padding(.vertical, AOMSpace.x2)
                        .background(AOMColor.sunken)
                        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                } else {
                    Text(ClipboardCardTitle.marking(AOMClipWords.closed(text), terms))
                        .aomText(isNamed ? AOMFont.callout : AOMFont.body, isNamed ? AOMColor.textGuide : AOMColor.text)
                        .lineLimit(isNamed ? 2 : 3)
                        .multilineTextAlignment(.leading)
                }
            }
        }
    }

    private var isNamed: Bool {
        guard let text = entry.text, !entry.title.isEmpty else { return false }
        return entry.title != ClipboardCardText.automaticTitle(text)
    }

    /// The page's name over its site. A bare address is its site over the way
    /// to the page: "https://" and a cut-off middle said neither.
    private var link: some View {
        beside(symbol("link")) {
            if isNamed || AOMClipWords.site(entry.text) == nil || !terms.isEmpty {
                line(title, AOMFont.headline, false, .middle)
                line(AttributedString(AOMClipWords.site(entry.text) ?? "Link"), AOMFont.callout, true)
            } else {
                line(AttributedString(AOMClipWords.site(entry.text) ?? ""), AOMFont.headline, false)
                if let way = AOMClipWords.way(entry.text) { line(AttributedString(way), AOMFont.callout, true, .middle) }
            }
        }
    }

    // MARK: Things

    private var color: some View {
        let ink = entry.text.flatMap { ClipboardColorEditor.color($0) } ?? .black
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        return HStack(spacing: AOMSpace.x3) {
            shape.fill(Color(nsColor: ink))
                .overlay { shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
                .frame(width: AOMSize.clipSwatch.width, height: AOMSize.clipSwatch.height)
                .overlay(alignment: .topLeading) { AOMPickMark(isPicked: mark).offset(x: -AOMSpace.x2, y: -AOMSpace.x1) }
                .accessibilityHidden(true)
            Text(title).aomText(AOMFont.metric, AOMColor.text).lineLimit(1)
        }
    }

    /// One height whatever its proportions, so the list never jumps when it
    /// has been read.
    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            AOMClipPicture(entry: entry, contentMode: .fit)
                .clipShape(shape)
                .overlay { shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
                .overlay(alignment: .topLeading) { AOMPickMark(isPicked: mark).offset(x: -AOMSpace.x2, y: -AOMSpace.x1) }
                .frame(maxWidth: AOMSize.clipPicture.width, alignment: .leading)
                .frame(height: AOMSize.clipPicture.height)
                .accessibilityHidden(true)
            line(title, AOMFont.callout, true)
        }
    }

    private var file: some View {
        let files = entry.fileURLs
        let type = files.first.flatMap { UTType(filenameExtension: $0.pathExtension) } ?? .data
        return beside(Image(nsImage: NSWorkspace.shared.icon(for: files.count > 1 ? .folder : type)).resizable()
            .frame(width: Self.side, height: Self.side)) {
            line(title, AOMFont.headline, false, .middle)
            line(AttributedString(files.count > 1 ? "\(files.count) files" : type.localizedDescription ?? "File"), AOMFont.callout, true)
        }
    }

    // MARK: Parts

    private static let side: CGFloat = 32

    private func beside<Lead: View, Words: View>(_ lead: Lead, @ViewBuilder _ words: () -> Words) -> some View {
        HStack(spacing: AOMSpace.x3) {
            lead
                .overlay(alignment: .bottomTrailing) { AOMPickMark(isPicked: mark).offset(x: AOMSpace.x1, y: AOMSpace.x1) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5, content: words)
        }
    }

    private func line(_ text: AttributedString, _ font: Font, _ guide: Bool, _ cut: Text.TruncationMode = .tail) -> some View {
        Text(text).aomText(font, guide ? AOMColor.textGuide : AOMColor.text).lineLimit(1).truncationMode(cut)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .aomText(AOMFont.body, AOMColor.textGuide)
            .frame(width: Self.side, height: Self.side)
            .background(AOMColor.track, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
    }
}
