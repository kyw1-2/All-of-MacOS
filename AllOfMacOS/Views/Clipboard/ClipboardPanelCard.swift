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
    /// Store revision: content edits (rename, pin, OCR, image edit) bump it,
    /// so equality never has to compare megabytes of pasteboard data.
    let revision: Int
    let number: Int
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

    /// Paste's card corner (design-3.4.0 b.17: the shelf keeps Paste's look).
    static let radius: CGFloat = ShelfCardMetrics.radius

    /// Hover, selection and scrolling elsewhere in the shelf leave unchanged
    /// cards alone instead of re-running every visible card body.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry.id == rhs.entry.id && lhs.revision == rhs.revision && lhs.number == rhs.number
            && lhs.compact == rhs.compact && lhs.side == rhs.side && lhs.isSelected == rhs.isSelected
            && lhs.quickNumber == rhs.quickNumber && lhs.showsQuickNumber == rhs.showsQuickNumber
            && lhs.searchActive == rhs.searchActive && lhs.searchQuery == rhs.searchQuery && lhs.isPreviewing == rhs.isPreviewing
            && lhs.isSuggested == rhs.isSuggested && lhs.boards == rhs.boards && lhs.linkCards == rhs.linkCards
            && lhs.concealed == rhs.concealed
    }

    var accent: Color { AppMetadataCache.shared.bannerColor(for: entry.sourceBundleID, name: entry.sourceName) }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var headerTitle: String { ClipboardCardTitle.header(entry, concealed: concealed) }
    var appIcon: NSImage? {
        AppMetadataCache.shared.icon(for: entry.sourceBundleID)
    }

    /// 7.22: " · paste once" or " · 42 min left" after the time.
    nonisolated static func lifetimeSuffix(_ entry: ClipboardEntry, now: Date) -> String {
        if entry.pastesOnce { return " · paste once" }
        guard let expiry = entry.expiresAt else { return "" }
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
            .accessibilityAction(named: "Paste") { pasteByDoubleClick() }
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
                RoundedRectangle(cornerRadius: Self.radius + 3, style: .continuous)
                    .strokeBorder(searchActive ? AOMColor.textGuide : AOMColor.accent, lineWidth: 2)
                    .padding(-3)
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
                let content = await ClipboardPreviewCache.shared.content(for: entry)
                guard !Task.isCancelled else { return }
                characterCount = content.characterCount.map { (entry.contentVersion, $0) }
            } else { characterCount = nil }
        }
        .task(id: entry.contentVersion) {
            guard entry.kind == .image else { return }
            let snapshot = entry
            let data = await Task.detached(priority: .userInitiated) { snapshot.imageData }.value
            guard !Task.isCancelled, let data else { return }
            let preview = await ClipboardThumbnailCache.shared.cancellablePreview(id: snapshot.id, revision: snapshot.contentVersion, data: data)
            guard !Task.isCancelled else { return }
            decoded = preview.map { (snapshot.contentVersion, $0) }
        }
        .aomPopover(isPresented: Binding(
            get: { isPreviewing },
            set: { if !$0 && state.preview?.id == entry.id { controller.closePreview() } }
        ), attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            ClipboardPreviewSheet(entry: entry, store: store, state: state, controller: controller)
        }
        .contextMenu { entryMenu(entry) }
        // Rename in the menu or ⌘R starts the in-place title edit (3.4.0).
        // The state is not observed here, so the request arrives as an event.
        .onReceive(state.$renameRequestID) { id in
            guard let id, id == entry.id, !isEditingTitle else { return }
            DispatchQueue.main.async { if state.renameRequestID == id { state.renameRequestID = nil } }
            beginTitleEdit()
        }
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
                        Image(systemName: "sparkles").font((compact ? AOMFont.badge : AOMFont.caption).weight(.semibold))
                            .help("Suggested for the app you are pasting into")
                            .accessibilityLabel("Suggested")
                    }
                    Text(headerTitle).font(compact ? AOMFont.callout.weight(.semibold) : AOMFont.title).lineLimit(1)
                }
            }
            // "16 minutes ago", refreshed while the shelf is open.
            TimelineView(.everyMinute) { context in
                Text(ClipboardRelativeDate.string(entry.lastCopiedAt, now: context.date)
                     + Self.lifetimeSuffix(entry, now: context.date))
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
                    if !concealed, let ocr = entry.recognizedText, !searchQuery.isEmpty,
                       ClipboardSearchQuery(searchQuery).highlightValues.contains(where: { ocr.localizedStandardContains($0) }) {
                        Text(ClipboardSearchQuery(searchQuery).highlighted(ocr, limit: 220))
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
                RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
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
            ClipboardLinkCardContent(entry: entry, compact: compact, side: side, accent: accent,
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
        if !trimmed.isEmpty { store.rename(entryID: entry.id, title: trimmed) }
        isEditingTitle = false
        state.editingTitleID = nil
        titleFocused = false
    }

    /// Paste 6.5 card menu: Paste to App ↩ · Paste as Plain Text ⇧↩ · Copy ⌘C |
    /// Edit ⌘E · Rename ⌘R · Delete ⌫ | Pin ▸ | Preview Space · Share ▸.
    /// AOM-only commands follow in their own section. With several cards
    /// selected, the paste/copy/pin/delete commands act on the whole selection.
    @ViewBuilder private func entryMenu(_ entry: ClipboardEntry) -> some View {
        // The menu is built with the card body; keep it O(1) and resolve the
        // exact targets only when a command actually runs.
        let selectionCount = state.selected.contains(entry.id) ? state.selected.count : 1
        let many = selectionCount > 1
        let suffix = many ? " \(selectionCount) Items" : ""
        var targets: [UUID] { controller.actionTargets(for: entry) }
        Button("\(controller.pasteActionTitle)\(suffix)") {
            controller.paste(ids: targets, dismissAfterCopy: true)
        }.keyboardShortcut(.return, modifiers: [])
        Button("Paste as Plain Text") { controller.paste(ids: targets, plainText: true, dismissAfterCopy: true) }
            .keyboardShortcut(.return, modifiers: ClipboardPreferences.shared.plainModifier.eventModifiers)
            .disabled(!many && entry.text == nil && entry.fileURLs.isEmpty)
        // 8.13 (spec C01, after Pastebot's filters): the text rewritten for this
        // paste only; the item keeps its own text and formatting.
        if many || ((entry.kind == .text || entry.kind == .link) && !concealed) {
            Menu("Paste As") {
                ForEach(ClipboardRecipe.allCases) { recipe in
                    Button(recipe.title) { controller.paste(ids: targets, recipe: .builtIn(recipe), dismissAfterCopy: true) }
                        .help(recipe.help)
                }
                // 8.17 (U01): the person's own recipes, and Original to skip an app's recipe.
                PasteRecipeMenuSection { controller.paste(ids: targets, recipe: .recipe($0), dismissAfterCopy: true) }
                Divider()
                Button("Original") { controller.paste(ids: targets, dismissAfterCopy: true, autoRecipe: false) }
                    .help("Pastes the item as it is, without the recipe set for this app")
            }
        }
        Button("Copy\(suffix)") {
            do { _ = try store.write(entryIDs: targets); state.status = ClipboardPanelState.multiCopyStatus(count: targets.count) }
            catch { state.status = error.localizedDescription }
        }.keyboardShortcut("c", modifiers: .command)
        Divider()
        if !many {
            if state.isFiltering {
                Button("Show in History") { state.showInHistory(entry.id) }
            }
            Button(entry.kind == .image ? "Edit Image…" : "Edit…") { controller.editEntry(entry) }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(concealed || entry.kind == .file)
            if !concealed, entry.kind == .image {
                Button("Remove Background") { controller.removeBackground(entry) }
            }
            Button("Rename") { controller.requestRename(entry) }
                .keyboardShortcut("r", modifiers: .command)
            // 8.16 (N03): float it over other apps; never a secret.
            if !concealed, entry.text != nil, !entry.hasImageRepresentation, entry.fileURLs.isEmpty {
                Button("Pin as Card") { ReferenceCardController.shared.pin(entry: entry) }
            }
        }
        Button("Delete\(suffix)", role: .destructive) {
            if many { state.pendingDeletion = targets } else { controller.delete(targets) }
        }.keyboardShortcut(.delete, modifiers: [])
        // 7.22: per-item lifetime (Paste Once, an hour, tomorrow…).
        Menu("Expire") {
            ForEach(ClipboardStore.Lifetime.allCases) { lifetime in
                Button {
                    let ids = targets
                    store.setLifetime(lifetime, entryIDs: ids)
                    state.status = ClipboardPanelState.lifetimeStatus(lifetime, count: ids.count)
                } label: {
                    let current = !many && ClipboardPanelState.lifetime(of: entry) == lifetime
                    Label(lifetime.title, systemImage: current ? "checkmark" : "")
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        if ClipboardIntelligence.shared.itemClass(entry) == .secret {
            if concealed {
                Button("Show Secret") { state.revealedSecrets.insert(entry.id) }
            } else if ClipboardPreferences.shared.concealSecrets {
                Button("Hide Secret") { state.revealedSecrets.remove(entry.id) }
            }
        }
        Divider()
        Menu(many ? "Pin \(selectionCount) Items" : (entry.pinboardIDs.isEmpty ? "Pin" : "Pinboards")) {
            ForEach(boards) { board in
                let pinned = !many && entry.pinboardIDs.contains(board.id)
                // One pinboard per item (Paste): pinning elsewhere moves it.
                let moves = !many && !pinned && !entry.pinboardIDs.isEmpty && store.settings.onePinboardPerItem
                Button {
                    let ids = targets
                    let allPinned = ids.allSatisfy { id in store.entries.first { $0.id == id }?.pinboardIDs.contains(board.id) == true }
                    var deleted = 0
                    for id in ids {
                        if allPinned { deleted += store.unpin(entryID: id, boardID: board.id) ? 1 : 0 }
                        else { store.pin(entryID: id, boardID: board.id) }
                    }
                    if deleted > 0 {
                        state.status = "Removed from \(board.name). \(deleted == 1 ? "It was" : "\(deleted) items were") older than the history limit, so \(deleted == 1 ? "it was" : "they were") deleted. ⌘Z brings \(deleted == 1 ? "it" : "them") back."
                    } else if allPinned {
                        state.status = ids.count == 1 ? "Unpinned from \(board.name)." : "Unpinned \(ids.count) items from \(board.name)."
                    } else {
                        state.status = moves ? "Moved to \(board.name)."
                            : (ids.count == 1 ? "Pinned to \(board.name)." : "Pinned \(ids.count) items to \(board.name).")
                    }
                } label: {
                    Label { Text(pinned ? "Unpin from \(board.name)" : moves ? "Move to \(board.name)" : board.name) } icon: {
                        Image(nsImage: PasteClipboardPalette.swatch(board.color, selected: pinned))
                    }
                }
            }
            if !boards.isEmpty { Divider() }
            Button("New Pinboard…") { state.editor = .init(operation: .newBoard, title: "New Pinboard", text: "") }
        }
        Divider()
        if !many {
            Button("Preview") { controller.openPreview(entry) }.keyboardShortcut(.space, modifiers: [])
            // Paste's Show In: the lists this item lives in, other than this one.
            let searching = state.isSearching
            ForEach(ClipboardPanelState.showInTargets(for: entry, viewing: state.board, searching: searching, boards: boards),
                    id: \.self) { target in
                Button("Show in \(target.flatMap { id in boards.first { $0.id == id }?.name } ?? "Clipboard")") {
                    state.showIn(target, entryID: entry.id)
                }
            }
            if !concealed, !entry.fileURLs.isEmpty || entry.kind == .link {
                Button(entry.kind == .link ? "Open Link" : "Open") { controller.openExternally(entry) }
                    .keyboardShortcut("o", modifiers: .command)
            }
            if !concealed, !entry.fileURLs.isEmpty {
                Button("Reveal in Finder") { if !PresetManager.isUIPreview { NSWorkspace.shared.activateFileViewerSelecting(entry.fileURLs) } }
            }
            if !concealed { ShareLink(item: shareItem(entry)) { Text("Share…") } }
            Divider()
        }
        Button(many ? "Add \(selectionCount) Items to Paste Stack" : "Add to Paste Stack") {
            state.queueSelection(targets)
            controller.showStack(startCollecting: false)
        }
        if !many {
            if !concealed, entry.kind == .image {
                Button("Copy Text from Image") {
                    do { try store.copyRecognizedText(entryID: entry.id); state.status = "Image text copied." }
                    catch { state.status = error.localizedDescription }
                }.disabled(entry.recognizedText?.isEmpty != false)
            }
            Button("Duplicate") {
                if store.duplicate(entryID: entry.id) != nil { state.status = "Duplicated." }
            }
        }
    }

    private static func imageRepresentation(_ entry: ClipboardEntry) -> (String, Data)? {
        for item in entry.items {
            for type in [NSPasteboard.PasteboardType.png.rawValue, "public.jpeg", "public.heic",
                         NSPasteboard.PasteboardType.tiff.rawValue] {
                if let data = item[type].flatMap({ ClipboardBlobVault.shared.resolve($0) }) { return (type, data) }
            }
        }
        return nil
    }

    private func shareItem(_ entry: ClipboardEntry) -> String {
        if let url = entry.fileURLs.first { return url.absoluteString }
        return entry.text ?? entry.title
    }

    private func dragProvider(_ entry: ClipboardEntry) -> NSItemProvider {
        guard !ClipboardSecretDisplay.conceals(entry, revealed: state.revealedSecrets) else { return NSItemProvider() }
        let provider: NSItemProvider
        if let (type, data) = Self.imageRepresentation(entry) {
            // Hand over the stored bytes; decoding a large image with NSImage
            // on the main thread stalled the start of every drag.
            provider = NSItemProvider(item: data as NSData, typeIdentifier: type)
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
