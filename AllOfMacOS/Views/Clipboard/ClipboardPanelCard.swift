import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import QuickLookUI

// MARK: - Paste-style Luxury Card View

@MainActor
struct ClipboardCardView: View, Equatable {
    let entry: ClipboardEntry
    let compact: Bool
    let side: CGFloat
    // Plain values: a card re-renders only when its own inputs change, not on
    // every scroll-driven or unrelated panel update (that made scrolling and
    // clicks lag behind Paste's).
    let isSelected: Bool
    let quickNumber: Int?
    let showsQuickNumber: Bool
    let searchActive: Bool
    let searchQuery: String
    let isPreviewing: Bool
    let isSuggested: Bool
    let boards: [ClipboardPinboard]
    /// Both link-card switches are on: link cards may look pages up.
    let linkCards: Bool
    /// 7.22: the item looks like a credential and is not revealed: its text
    /// is replaced by a lock until Show (or ⌥-click) reveals it.
    let concealed: Bool
    // Action targets only; deliberately not observed.
    let store: ClipboardStore
    let state: ClipboardPanelState
    let controller: ClipboardPanelController

    @State private var isHovered = false
    @State var isEditingTitle = false
    @State var editedTitle = ""
    @State private var decoded: (version: UUID, thumbnail: ClipboardThumbnailCache.Preview)?
    private var imagePreview: ClipboardThumbnailCache.Preview? {
        decoded?.version == entry.contentVersion ? decoded?.thumbnail : nil
    }
    @State private var characterCount: (version: UUID, count: Int)?
    @FocusState var titleFocused: Bool

    static let radius = ShelfCardMetrics.radius

    /// Hover, selection and scrolling elsewhere in the shelf leave unchanged
    /// cards alone instead of re-running every visible card body.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        // 9.2: this item's own state. It was the whole history's revision and
        // the card's place, so a new copy drew every card on screen again.
        lhs.entry.looksLike(rhs.entry)
            && lhs.compact == rhs.compact && lhs.side == rhs.side && lhs.isSelected == rhs.isSelected
            && lhs.quickNumber == rhs.quickNumber && lhs.showsQuickNumber == rhs.showsQuickNumber
            && lhs.searchActive == rhs.searchActive && lhs.searchQuery == rhs.searchQuery && lhs.isPreviewing == rhs.isPreviewing
            && lhs.isSuggested == rhs.isSuggested && lhs.boards == rhs.boards && lhs.linkCards == rhs.linkCards
            && lhs.concealed == rhs.concealed
    }

    var mark: Color { AppMetadataCache.shared.markColor(for: entry.sourceBundleID, name: entry.sourceName) }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.aomContrast) private var contrast
    private var headerTitle: String { ClipboardCardTitle.header(entry, concealed: concealed) }
    var appIcon: NSImage? {
        AppMetadataCache.shared.icon(for: entry.sourceBundleID)
    }

    /// 7.22: " · paste once" or " · 42 min left" after the time. `leaves`: also
    /// that of a secret, which nobody has set (9.4).
    nonisolated static func lifetimeSuffix(_ entry: ClipboardEntry, leaves: Date?, now: Date) -> String {
        if entry.pastesOnce { return " · paste once" }
        guard let expiry = leaves else { return "" }
        let left = max(0, expiry.timeIntervalSince(now))
        if left < 3_600 { return " · \(max(1, Int(left / 60))) min left" }
        if left < 86_400 { return " · \(Int(left / 3_600)) h left" }
        return " · \(Int(left / 86_400)) d left"
    }

    // 7.38: built in typed steps (header, content, card, accessibility); one
    // 200-line chain took 0.6–1.2 s to type-check.
    var body: some View {
        card
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.aomSelected(isSelected))
            // 7.40: selecting and pasting were click and double-click only.
            .accessibilityAction(.default) { selectCard() }
            .accessibilityActions { AOMSpokenActions { controller.actions(on: entry) } }
            .accessibilityIdentifier("PasteStyleClipCard_\(entry.id.uuidString)")
    }

    /// The label the card always had (a localized key, as before).
    private var accessibilityText: LocalizedStringKey {
        concealed ? "Hidden secret item, \(entry.sourceName ?? "Unknown app")"
            : "\(entry.kind.displayName): \(entry.title), \(entry.sourceName ?? "Unknown app")"
    }

    /// Header over content, with the quick number, rings, clicks, previews and menu.
    private var card: some View {
        VStack(spacing: 0) {
            header
            contentArea
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if showsQuickNumber, let quickNumber {
                Text("\(ClipboardPreferences.shared.quickModifier.symbol)\(quickNumber)")
                    .font(AOMFont.callout.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1)
                    .aomMediaBadge(radius: AOMRadius.control)
                    .padding(AOMSpace.x2).allowsHitTesting(false)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(AOMColor.hairline, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        // Paste draws a ring outside the card: accent while the shelf has
        // focus, gray while typing in the search field.
        .overlay {
            if isSelected {
                ClipboardCardAnchor(id: entry.id).allowsHitTesting(false).accessibilityHidden(true)
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .strokeBorder(searchActive ? AOMColor.textGuide : AOMColor.accent, lineWidth: 2)
                    .padding(-2)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        // Paste selects on the first click immediately. An exclusive
        // double-tap gesture made every single click wait for the system
        // double-click interval (~0.5 s) before selecting; both recognisers
        // now run side by side, so the first click selects at once and the
        // second click of a double-click pastes.
        // One recognizer: the second click of a double-click pastes, every
        // other click selects. Two competing tap recognizers re-selected the
        // card on the pasting click (and toggled ⌘/extended ⇧ selections).
        .onTapGesture {
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { pasteByDoubleClick() } else { selectCard() }
        }
        .onHover { isHovered = $0 }
        .task(id: concealed ? nil : entry.contentVersion) {
            if !concealed, entry.kind == .text, entry.text != nil, ClipboardCardSnippet.immediateCount(entry.text) == nil {
                // Grapheme counting is linear for native non-ASCII strings.
                // A large Korean clip must not block the key/scroll loop.
                let count = await ClipboardPreviewCache.shared.characterCount(of: entry)
                guard !Task.isCancelled else { return }
                characterCount = count.map { (entry.contentVersion, $0) }
            } else { characterCount = nil }
        }
        .task(id: entry.contentVersion) {
            guard entry.kind == .image else { return }
            let snapshot = entry
            let preview = await ClipboardThumbnailCache.shared.preview(of: snapshot)
            guard !Task.isCancelled else { return }
            decoded = preview.map { (snapshot.contentVersion, $0) }
        }
        .aomPopover(isPresented: Binding(
            get: { isPreviewing },
            set: { if !$0 && state.preview?.id == entry.id { controller.closePreview() } }
        ), attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            ClipboardPreviewSheet(entry: entry, store: store, state: state, controller: controller)
        }
        // 9.3 (U2): the same list as on the Clipboard page. With several cards
        // chosen it is about all of them.
        .aomActionMenu(ring: isSelected ? nil : Self.radius) { controller.actions(on: entry) }
        // Rename in the menu or ⌘R starts the in-place title edit (3.4.0).
        // The state is not observed here, so the request arrives as an event.
        .onReceive(state.$renameRequestID) { id in
            guard let id, id == entry.id, !isEditingTitle else { return }
            DispatchQueue.main.async { if state.renameRequestID == id { state.renameRequestID = nil } }
            beginTitleEdit()
        }
        // 9.3.1: scrolled away or filtered out while its title was typed, the
        // card left the shelf waiting for a field that was gone: no key and no
        // click did anything until it was closed. Leaving it saves, as a click
        // elsewhere does.
        .onDisappear { commitTitle() }
    }

    private var header: some View {
        let style = AppMetadataCache.shared.bannerStyle(for: entry.sourceBundleID, name: entry.sourceName,
                                                         dark: scheme == .dark, increasedContrast: contrast == .increased)
        return ClipboardCardHeader(style: style, icon: appIcon, iconHelp: entry.sourceName,
                                   height: compact ? ShelfCardMetrics.headerCompact : ShelfCardMetrics.header,
                                   iconSide: compact ? ShelfCardMetrics.iconCompact : ShelfCardMetrics.icon) {
            if isEditingTitle {
                TextField("Title", text: $editedTitle)
                    .textFieldStyle(.plain).focusEffectDisabled().focused($titleFocused)
                    .font(compact ? AOMFont.callout.weight(.semibold) : AOMFont.title)
                    .onSubmit { commitTitle() }.onExitCommand { cancelTitle() }
                    .onChange(of: titleFocused) { _, focused in
                        if !focused && isEditingTitle { commitTitle() }
                    }
            } else {
                HStack(spacing: AOMSpace.x1) {
                    if isSuggested {
                        Image(systemName: "lightbulb.fill").font((compact ? AOMFont.badge : AOMFont.caption).weight(.semibold))
                            .help("Suggested for the app you are pasting into")
                            .accessibilityLabel("Suggested")
                    }
                    Text(headerTitle).font(compact ? AOMFont.callout.weight(.semibold) : AOMFont.title).lineLimit(1)
                }
            }
            // "16 minutes ago", refreshed while the shelf is open.
            TimelineView(.everyMinute) { context in
                Text(ClipboardRelativeDate.string(entry.lastCopiedAt, now: context.date)
                     + Self.lifetimeSuffix(entry, leaves: store.leaves(entry), now: context.date))
                    .font(compact ? AOMFont.caption : AOMFont.callout).lineLimit(1)
            }
        }
    }

    /// The clip's preview, its search match, metadata and drop target.
    private var contentArea: some View {
        ZStack(alignment: .bottom) {
            if entry.kind == .image || entry.kind == .color { TransparencyGrid() }
            else { AOMColor.raised }
            previewContent
                .overlay(alignment: .bottomLeading) {
                    let search = ClipboardSearchQuery(searchQuery)
                    if !concealed, let ocr = entry.recognizedText, !searchQuery.isEmpty,
                       search.highlightValues.contains(where: { ocr.localizedStandardContains($0) }) {
                        Text(search.highlighted(ocr, limit: 220))
                            .font(AOMFont.caption).lineLimit(3).padding(AOMSpace.x1 + AOMSpace.x0_5)
                            .aomMediaBadge(radius: AOMRadius.control)
                            .padding(AOMSpace.x1 + AOMSpace.x0_5).allowsHitTesting(false)
                    }
                }
                .padding(entry.kind == .image || entry.kind == .color ? 0 : compact ? AOMSpace.x2 : AOMSpace.x3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .overlay(alignment: .bottom) {
                    // A solid-colour fade is far cheaper than a per-card mask.
                    if entry.kind == .text || entry.kind == .link {
                        LinearGradient(colors: [AOMColor.raised.opacity(0), AOMColor.raised],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: AOMSpace.x8).allowsHitTesting(false)
                    }
                }
            if entry.kind == .image, !compact || side >= 150 {
                HStack {
                    Spacer()
                    Text(metadataLabel).font(AOMFont.caption.weight(.medium)).monospacedDigit().lineLimit(1)
                        .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5).frame(height: AOMIcon.row)
                        .aomMediaBadge()
                }.padding(AOMSpace.x2).allowsHitTesting(false)
            } else if ![.color, .image, .link].contains(entry.kind) {
                HStack(spacing: AOMSpace.x1) {
                    Spacer(minLength: 0)
                    Text(metadataLabel).font(compact ? AOMFont.caption : AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                        .truncationMode(entry.kind == .file ? .head : .tail)
                    if entry.kind != .image { Spacer(minLength: 0) }
                    // 8.4: the selected card keeps Rename visible, not only on hover.
                    if (isHovered || isSelected) && entry.kind != .image {
                        Button { beginTitleEdit() } label: { Image(systemName: "pencil").font(AOMFont.badge) }
                            .buttonStyle(.plain).help("Rename Item")
                    }
                }
                .padding(.horizontal, AOMSpace.x3 - AOMSpace.x0_5).padding(.bottom, AOMSpace.x2).padding(.top, AOMSpace.x4)
                .background {
                    if entry.kind != .image {
                        LinearGradient(colors: [AOMColor.raised.opacity(0), AOMColor.raised],
                                       startPoint: .top, endPoint: .bottom)
                    }
                }
                .allowsHitTesting(isHovered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .modifier(ClipboardCardDrag(entry: entry, concealed: concealed, provider: { dragProvider(entry) }))
        .onDrop(of: [PasteClipboardDrag.entryType], isTargeted: nil) { providers in
            guard let board = state.board, let provider = providers.first else { return false }
            state.spring.drop()
            provider.loadDataRepresentation(forTypeIdentifier: PasteClipboardDrag.entryType) { data, _ in
                guard let data, let raw = String(data: data, encoding: .utf8), let moved = UUID(uuidString: raw) else { return }
                Task { @MainActor in store.moveItem(moved, before: entry.id, in: board) }
            }
            return true
        }
    }

    private var metadataLabel: String {
        if concealed { return "Hidden" }
        if entry.kind == .image { return imagePreview?.dimensions ?? "Image" }
        if entry.kind == .file {
            return entry.fileURLs.count == 1 ? Self.abbreviatedPath(entry.fileURLs[0]) : "\(entry.fileURLs.count) files"
        }
        if entry.kind == .link { return URL(string: entry.text ?? "")?.host ?? "Link" }
        guard entry.text != nil else { return "0 characters" }
        let cached = characterCount?.version == entry.contentVersion ? characterCount?.count : nil
        guard let count = cached ?? ClipboardCardSnippet.immediateCount(entry.text) else { return "Text" }
        return count == 1 ? "1 character" : "\(count.formatted()) characters"
    }

    @ViewBuilder
    private var previewContent: some View {
        if concealed {
            ClipboardConcealedContent(compact: compact || side < 150, length: entry.text?.prefix(24).count) {
                state.revealedSecrets.insert(entry.id)
            }
        } else if compact && side < 150 {
            if entry.kind == .color, let hex = entry.text {
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .fill(Color(hex: hex) ?? .clear)
                    .overlay {
                        Text(hex).font(AOMFont.badge).monospaced()
                            .padding(.horizontal, AOMSpace.x1).aomMediaBadge(radius: AOMRadius.panel)
                    }
            } else if entry.kind == .image {
                thumbnailContent
            } else {
                Text(entry.kind == .link ? (URL(string: entry.text ?? "")?.host ?? entry.previewText) : entry.previewText)
                    .aomText(AOMFont.badge.weight(.regular), AOMColor.text)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else if entry.kind == .image {
            thumbnailContent
        } else if entry.kind == .file {
            // Real Finder icons (stacked for several files), name below.
            VStack(spacing: AOMSpace.x2) {
                ZStack {
                    ForEach(Array(entry.fileURLs.prefix(3).enumerated().reversed()), id: \.offset) { offset, url in
                        Image(nsImage: AppMetadataCache.shared.fileIcon(for: url))
                            .resizable().interpolation(.high).scaledToFit()
                            .frame(width: compact ? AOMFeatureSize.fileIcon - AOMSpace.x1 : AOMFeatureSize.fileIconLarge + AOMSpace.x3,
                                   height: compact ? AOMFeatureSize.fileIcon - AOMSpace.x1 : AOMFeatureSize.fileIconLarge + AOMSpace.x3)
                            .rotationEffect(.degrees(Double(offset) * -6))
                            .offset(x: CGFloat(offset) * 7, y: CGFloat(offset) * -3)
                    }
                }
                Text(entry.fileURLs.count == 1 ? (entry.fileURLs.first?.lastPathComponent ?? entry.title)
                     : "\(entry.fileURLs.first?.lastPathComponent ?? "") and \(entry.fileURLs.count - 1) more")
                    .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                    .lineLimit(2).truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
            .padding(.bottom, AOMSpace.x4 + AOMSpace.x0_5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entry.kind == .link {
            // Offline site tile unless link cards are on (P03); then the
            // page's title, site and image, fetched once per session.
            ClipboardLinkCardContent(entry: entry, compact: compact, side: side, mark: mark,
                                     title: linkTitle, userTitled: isUserTitledLink, fetches: linkCards)
        } else if entry.kind == .color, let hex = entry.text {
            Rectangle().fill(Color(hex: hex) ?? .clear)
                .overlay {
                    Text(hex).font(AOMFont.monoNumber)
                        .padding(.horizontal, AOMSpace.x2)
                        .padding(.vertical, AOMSpace.x1)
                        .aomMediaBadge(radius: AOMRadius.control)
                }
        } else {
            // Bound both syntax recognition and layout to the actual card.
            // Keep the longer search excerpt when a term falls farther down.
            let text = entry.text ?? entry.previewText
            let snippet = String(text.prefix(cardTextBudget))
            let code = searchQuery.isEmpty && AOMLauncherClipDetail.looksLikeCode(snippet)
            let prominent = !code && !compact && ClipboardCardSnippet.isShort(snippet)
            cardText(snippet, full: text, code: code)
                .font(prominent ? AOMFont.title : (compact ? AOMFont.caption : AOMFont.body))
                .fontDesign(code ? .monospaced : nil)
                .lineSpacing(AOMSpace.x0_5)
                .lineLimit(cardLineLimit)
                .multilineTextAlignment(prominent ? .center : .leading)
                .foregroundStyle(AOMColor.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: prominent ? .center : .topLeading)
                .padding(.bottom, prominent ? AOMSpace.x4 : 0)
        }
    }

    private func cardText(_ snippet: String, full: String, code: Bool) -> Text {
        if !searchQuery.isEmpty {
            return Text(ClipboardSearchQuery(searchQuery).highlighted(full, limit: cardTextBudget))
        }
        return code ? Text(ClipboardCodeHighlighter.attributed(snippet)) : Text(verbatim: snippet)
    }

    private var linkTitle: String {
        let automatic = entry.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        if entry.title != automatic, !entry.title.isEmpty { return entry.title }
        return URL(string: automatic ?? "")?.host?.replacingOccurrences(of: "www.", with: "") ?? "Link"
    }

    /// The user renamed this link; a fetched page title never replaces that.
    private var isUserTitledLink: Bool {
        !entry.title.isEmpty && entry.title != entry.text?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Paste head-truncates paths so the file name stays visible.
    static func abbreviatedPath(_ url: URL) -> String {
        (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    private var cardLineLimit: Int { max(2, Int((side - (compact ? 60 : 96)) / (compact ? 15 : 19))) }
    private var cardTextBudget: Int { cardLineLimit * (compact ? 40 : 48) }

    @ViewBuilder private var thumbnailContent: some View {
        if let image = imagePreview?.image {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    // Paste highlights matching text inside images (P04).
                    if !searchQuery.isEmpty, let lines = entry.recognizedLines, !lines.isEmpty {
                        ClipboardImageMatchOverlay(lines: lines, terms: ClipboardSearchQuery(searchQuery).highlightValues,
                                                   imageSize: CGSize(width: image.width, height: image.height))
                    }
                }
        } else {
            Image(systemName: "photo").foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    func selectCard() {
        guard !isEditingTitle else { return }
        controller.selectCard(entry.id, modifiers: NSEvent.modifierFlags)
    }

    private func pasteByDoubleClick() {
        guard !isEditingTitle else { return }
        controller.paste(ids: [entry.id],
                         plainText: ClipboardPreferences.shared.isPlain(NSEvent.modifierFlags), dismissAfterCopy: true)
    }

    func beginTitleEdit() {
        // Renaming must not reveal an automatic title derived from the secret.
        editedTitle = concealed ? "" : entry.title
        isEditingTitle = true
        state.editingTitleID = entry.id
        titleFocused = true
    }

    private func cancelTitle() {
        isEditingTitle = false
        state.editingTitleID = nil
        titleFocused = false
    }

    func commitTitle() {
        guard isEditingTitle else { return }
        let trimmed = editedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != entry.title { store.rename(entryID: entry.id, title: trimmed) }
        isEditingTitle = false
        if state.editingTitleID == entry.id { state.editingTitleID = nil }
        titleFocused = false
    }

    /// A picture as it is stored, which can be a reference to its file.
    private static func imageRepresentation(_ entry: ClipboardEntry) -> (type: String, stored: Data)? {
        for item in entry.items {
            for type in [NSPasteboard.PasteboardType.png.rawValue, "public.jpeg", "public.heic",
                         NSPasteboard.PasteboardType.tiff.rawValue] {
                if let stored = item[type] { return (type, stored) }
            }
        }
        return nil
    }

    private func dragProvider(_ entry: ClipboardEntry) -> NSItemProvider {
        guard !ClipboardSecretDisplay.conceals(entry, revealed: state.revealedSecrets) else { return NSItemProvider() }
        let provider: NSItemProvider
        if let image = Self.imageRepresentation(entry) {
            // Hand over the stored bytes; decoding a large image with NSImage
            // on the main thread stalled the start of every drag. 9.3.1: read
            // and decrypted for the app it is dropped on, and not at all for
            // a pinboard, which needs only its ID.
            provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: image.type, visibility: .all) { completion in
                let data = ClipboardBlobVault.shared.resolve(image.stored)
                completion(data, data == nil ? CocoaError(.fileReadNoSuchFile) : nil)
                return nil
            }
        } else {
            provider = NSItemProvider(object: (entry.text ?? entry.previewText) as NSString)
        }
        // Internal pinboard drags supplement the user's original clipboard
        // representation rather than replacing file/image/text export.
        provider.registerDataRepresentation(
            forTypeIdentifier: PasteClipboardDrag.entryType,
            visibility: .ownProcess
        ) { completion in
            completion(Data(entry.id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }
}

private extension Color {
    init?(hex: String) {
        guard let color = ClipboardColorEditor.color(hex) else { return nil }
        self.init(nsColor: color)
    }
}
