import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    // MARK: Pieces

    func searchField(count: Int, width: CGFloat, previewAvailable: Bool) -> some View {
        // Field, row and footer symbols share the 16 pt inset. Keep a
        // single field/anchor alive across narrowing, scopes and Actions.
        let compact = width < 560
        return HStack(spacing: AOMSpace.x2) {
            if let route = navigation.current {
                Button {
                    if showsActions { actionTarget = nil } else { pop() }
                } label: {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: "chevron.left")
                            .font(AOMFont.body.weight(.semibold))
                            .frame(width: PaletteMetrics.rowBadge)
                        Text(navigation.breadcrumb.last ?? route.title)
                            .font(AOMFont.callout.weight(.semibold))
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .foregroundStyle(route == .confirm ? AOMColor.dangerText : AOMCraftColor.ink)
                    .frame(minHeight: AOMSize.tokenHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: width * 0.32, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .help("Back (esc)")
                .accessibilityLabel(showsActions ? "Close actions" : "Back from \(route.title)")
                Divider().frame(height: AOMSize.tokenHeight)
            } else {
                // 9.0-f: the glyph of the scope in use leads the line.
                Image(systemName: searchScope.symbol)
                    .aomText(AOMFont.command.weight(.medium), searchScope == .all ? AOMCraftColor.inkSecondary : AOMColor.accent)
                    .frame(width: PaletteMetrics.rowBadge)
                    .accessibilityHidden(true)
                if searchScope == .all, let match = PaletteQuicklinks.match(query, in: quicklinks.links),
                   !(match.link.keyword == "brew" && match.link.template == "https://formulae.brew.sh/formula/{query}") {
                    Text(match.link.name)
                        .aomText(AOMFont.callout.weight(.semibold), AOMCraftColor.ink)
                        .lineLimit(1).truncationMode(.tail)
                        .padding(.horizontal, AOMSpace.x2)
                        .frame(maxWidth: compact ? 72 : 144, minHeight: AOMSize.tokenHeight)
                        .fixedSize(horizontal: true, vertical: false)
                        .background(launcherSelection, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                        .accessibilityLabel("Quicklink \(match.link.name)")
                }
            }
            // 7.0: the prompt in launcher ink (the system placeholder is too faint over glass).
            let rootPrompt = compact ? "Search…" : searchScope.prompt
            let prompt = Text(navigation.current == .ai && !ai.messages.isEmpty ? "Ask a follow-up…"
                              : navigation.current?.placeholder ?? rootPrompt)
                .foregroundStyle(AOMColor.textGuide)
            Group {
                // 7.2.2 (audit B11): a script's password argument is typed
                // into a secure field and never shown.
                if secureEntry {
                    SecureField("", text: $query, prompt: prompt).accessibilityLabel("Password")
                } else {
                    TextField("", text: $query, prompt: prompt).accessibilityLabel("Search")
                }
            }
                .textFieldStyle(.plain).focusEffectDisabled()
                .foregroundStyle(AOMCraftColor.ink)
                // Raycast's search line is the largest type in the panel.
                .font(host == .launcher ? (compact ? AOMFont.command : PaletteMetrics.launcherQueryFont) : AOMFont.body)
                .focused($isFieldFocused)
                .background {
                    if host == .launcher {
                        LauncherQueryAnchor(
                            wantsQuery: navigation.current?.isSearchable != false && !showsActions
                                && !editingQuicklinks && !editingLinkRouter,
                            focused: Binding(get: { isFieldFocused }, set: { isFieldFocused = $0 }),
                            prepareReturn: prepareComposedReturn
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                // Keep the cue on the actual input, not the row of adjacent
                // buttons. Mouse clicks stay quiet; Tab makes focus visible.
                .padding(.vertical, AOMSpace.x1)
                .aomFocusRing(isFieldFocused && !showsActions, radius: AOMRadius.control)
            if !showsActions, navigation.isRoot, searchScope == .all || searchScope == .files, recentFiles.isLoading {
                // Spotlight is still answering (report 04 §5.5).
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Searching files")
            }
            if !showsActions, navigation.current == .ai {
                // Raycast's model dropdown at the end of the field.
                AOMAIModelMenu(chat: ai)
            } else if !showsActions, navigation.isRoot {
                rootSearchControls(compact: compact, previewAvailable: previewAvailable)
            } else if !showsActions, isSearching {
                Text("\(count) result\(count == 1 ? "" : "s")")
                    .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
            }
        }
        .padding(.horizontal, AOMSpace.x4)
        .frame(height: host == .launcher ? PaletteMetrics.launcherSearchHeight : AOMSize.rowDetail)
    }

    @ViewBuilder
    private func rootSearchControls(compact: Bool, previewAvailable: Bool) -> some View {
        if isSearching {
            Button { query = ""; isFieldFocused = true } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .frame(width: AOMSize.tokenHeight, height: AOMSize.tokenHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear search")
            .help("Clear search (esc)")
        }
        if previewAvailable {
            let showing = rootPreviewVisible
            Button {
                rootPreviewVisible = !showing
                actionTarget = nil
                isFieldFocused = true
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(showing ? AOMColor.accent : AOMCraftColor.inkSecondary)
                    .frame(width: AOMSize.tokenHeight, height: AOMSize.tokenHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("i", modifiers: .command)
            .accessibilityLabel(showing ? "Hide details" : "Show details")
            .help(showing ? "Hide details (⌘I)" : "Show details (⌘I)")
        }
        let tabDraft = rootTabAction() == .draft
        Button { draftAI() } label: {
            HStack(spacing: AOMSpace.x1) {
                if compact {
                    Image(systemName: AOMSymbol.ask)
                        .aomText(AOMFont.body, AOMCraftColor.inkSecondary)
                        .frame(width: AOMSize.tokenHeight)
                } else {
                    Text("Ask AI").aomText(AOMFont.callout.weight(.medium), AOMCraftColor.inkSecondary)
                    if tabDraft { AOMCraftKeycap(text: "⇥").accessibilityHidden(true) }
                }
            }
            .fixedSize()
            .frame(minHeight: AOMSize.tokenHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tabDraft ? "Tab opens a draft with \(ai.model.title). Return sends it."
                       : "Draft a question for \(ai.model.title). Choose model with ⌘P.")
        .accessibilityLabel("Ask AI")
        .accessibilityHint("Opens a draft with \(ai.model.title) without sending")
    }

    /// 8.8 (R-180): the Clipboard screen while the saved history is still being read.
    private var clipboardReading: Bool {
        if case .clipboard? = navigation.current { return clipboardStore.isLoading }
        return false
    }

    /// 6.7: "No search results" and "nothing to list" read differently,
    /// and a screen never falls back to a web search.
    private var emptyTitle: String {
        if secureEntry { return "Enter a password" }
        switch navigation.current {
        case nil: return isSearching ? "No results for “\(query)”" : searchScope.emptyTitle
        case .killApps?: return isSearching ? "No running app matches “\(query)”" : "No app AOM can quit is running"
        case .killProcess?: return screens.processes == nil ? "Reading processes…" : (isSearching ? "No process matches “\(query)”" : "No process to end")
        case .uninstallApps?: return isSearching ? "No installed app matches “\(query)”" : "No app AOM can uninstall"
        // 8.8 (R-180, NN/g): never say "empty" before the saved history is read.
        case .clipboard? where clipboardStore.isLoading: return LauncherClipboardLoading.title
        case .clipboard? where clipboardFilter != nil:
            let kind = Self.filterTitle(clipboardFilter).lowercased()
            return isSearching ? "No \(kind) match “\(query)”" : "No \(kind) in clipboard history"
        case .clipboard?: return isSearching ? "Nothing copied matches “\(query)”" : "Clipboard history is empty"
        case let route?: return isSearching ? "Nothing in \(route.title) matches “\(query)”" : "Nothing here yet"
        }
    }

    private var emptyDetail: String {
        switch navigation.current {
        case nil where searchScope != .all: return "Try another name or search all sources."
        case nil: return "Try an automation name, an app, a menu item or a sum such as 12 × 11."
        case .killApps?: return "Only apps with a Dock icon are listed; Finder and AOM itself are never quit from here."
        case .killProcess?: return "Your apps, menu bar apps, helpers and command-line processes. ↩ asks, ↩ again force quits the selected one."
        case .uninstallApps?: return "Apps that come with macOS and All of MacOS itself aren't listed."
        case .clipboard? where clipboardStore.isLoading: return LauncherClipboardLoading.detail
        // 7.12: an empty history isn't a search with no match.
        case .clipboard? where !isSearching && clipboardFilter == nil:
            return "What you copy shows up here. Clipboard collecting can be paused from the AOM menu."
        default: return "esc goes back to the previous screen."
        }
    }

    var emptyState: some View {
        VStack(spacing: AOMSpace.x2) {
            Image(systemName: clipboardReading ? LauncherClipboardLoading.symbol : (isSearching ? "magnifyingglass" : "tray"))
                .font(AOMFont.title.weight(.regular)).imageScale(.large)
                .foregroundStyle(AOMCraftColor.inkSecondary)
                .padding(.bottom, AOMSpace.x1)
                .accessibilityHidden(true)
            Text(emptyTitle).font(AOMFont.headline).foregroundStyle(AOMCraftColor.ink)
                .multilineTextAlignment(.center).lineLimit(2).truncationMode(.middle)
            Text(emptyDetail)
                .font(AOMFont.callout).foregroundStyle(AOMCraftColor.inkSecondary)
                .multilineTextAlignment(.center)
            // The empty state needs a mouse-reachable way out too. 7.12: the
            // way out that fits — Clear Search only when something is typed
            // (an empty Clipboard History offered it with an empty field).
            if navigation.isRoot && searchScope != .all {
                Button(isSearching ? "Search All" : "Show All") { selectScope(.all) }
                    .buttonStyle(.borderless)
                    .padding(.top, AOMSpace.x2)
            } else if isSearching {
                Button("Clear Search") {
                    query = ""
                    isFieldFocused = true
                }
                .buttonStyle(.borderless)
                .padding(.top, AOMSpace.x2)
            } else if navigation.current == .clipboard, clipboardFilter != nil {
                Button("Show Everything") { setClipboardFilter(nil) }
                    .buttonStyle(.borderless)
                    .padding(.top, AOMSpace.x2)
            } else if navigation.depth > 0 {
                Button("Go Back") { pop() }
                    .buttonStyle(.borderless)
                    .padding(.top, AOMSpace.x2)
            }
        }
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    struct ResultStyle {
        let searching: Bool
        let companion: Bool
        let twoLines: Bool
        let height: CGFloat
    }

    func resultList(_ items: [PaletteItem], selected: PaletteItem?, companion: Bool) -> some View {
        let searching = isSearching
        let browsing = host == .launcher && navigation.isRoot && !searching
        let height = PaletteMetrics.rowHeight
        let style = ResultStyle(
            searching: searching, companion: companion,
            twoLines: Self.stacksResult(isRoot: navigation.isRoot, searching: searching, detail: companion, height: height),
            height: Self.resultHeight(rowHeight: height, browsing: browsing)
        )
        return ScrollViewReader { proxy in
            ScrollView { AOMOverlayScrollers {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(IndexedResults(items: items)) { result in
                        VStack(alignment: .leading, spacing: 0) {
                            if showsHeader(at: result.index, in: items, searching: searching) {
                                let heading = headerTitle(result.item, index: result.index, searching: searching)
                                Text(heading)
                                    .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                                    .padding(.horizontal, AOMSpace.x2)
                                    .padding(.top, result.index == 0 ? 0 : browsing ? AOMSpace.x1 : AOMSpace.x3)
                                    .padding(.bottom, AOMSpace.x1)
                                    .accessibilityAddTraits(.isHeader)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                                    .launcherFavoritesPreviewHeading(heading, resultID: result.id, index: result.index)
#endif
                            }
                            row(result.item, selected: result.id == selected?.id, index: result.index, style: style)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                                .launcherFavoritesPreviewRow(result.item, index: result.index, searching: searching)
#endif
                        }
                        .id(result.id)
                    }
                }
                .padding(AOMSpace.x2)
            }}
            .onAppear {
                if let id = selected?.id, id != items.first?.id { proxy.scrollTo(id) }
            }
            .onChange(of: searchScope) { _, _ in
                if let id = items.first?.id { proxy.scrollTo(id, anchor: .top) }
            }
            .onChange(of: selected?.id) { _, id in
                // Includes the implicit first result after editing a query
                // and the live neighbour of an app that closed.
                if let id { proxy.scrollTo(id, anchor: id == items.first?.id ? .top : nil) }
            }
            .onChange(of: selectedID) { _, id in previewTheme(forSelection: id) }
        }
    }

    /// Section titles while browsing; while searching only where the pinned
    /// rows and the fallbacks start, since the middle is one ranked list.
    private func headerTitle(_ item: PaletteItem, index: Int, searching: Bool) -> String {
        if !navigation.isRoot { return item.group ?? "" }
        if item.placement == .fallback {
            // 7.41 (UI/UX review L1): the fallbacks lead only when nothing on
            // this Mac matched; the header says so before offering them.
            return Self.fallbackHeader(leadsResults: index == 0 && searching, standard: sectionTitle(.fallback))
        }
        if !searching, item.group == LauncherFavorites.heading { return LauncherFavorites.heading }
        if !searching, searchScope == .apps, !item.isSuggestion { return "Running Apps" }
        return item.isSuggestion ? "Suggestions" : sectionTitle(item.section)
    }

    private func showsHeader(at index: Int, in items: [PaletteItem], searching: Bool) -> Bool {
        let item = items[index]
        let previous = index > 0 ? items[index - 1] : nil
        // A screen groups its rows by `group`, searching or not.
        if !navigation.isRoot {
            guard let group = item.group, !group.isEmpty, navigation.current != .confirm else { return false }
            return previous?.group != group
        }
        if !searching {
            guard let previous else { return true }
            if item.group == LauncherFavorites.heading || previous.group == LauncherFavorites.heading {
                return item.group != previous.group
            }
            return previous.isSuggestion != item.isSuggestion || (!item.isSuggestion && previous.section != item.section)
        }
        if item.placement == .fallback { return previous?.placement != .fallback }
        return false
    }

    func row(_ item: PaletteItem, selected: Bool, index: Int, style: ResultStyle) -> some View {
        // The hover lives in the row (6.5): moving the pointer redraws one
        // row, not the palette and its search. 6.7: a destructive answer is
        // selected in red.
        let subtitle = item.visibleSubtitle(for: query)
        return PaletteRowButton(selected: selected,
                         tint: item.isDimmed || showsActions ? AOMCraftColor.inkSecondary
                             : item.primary.isDestructive && navigation.current == .confirm ? AOMColor.danger : nil,
                         plain: item.section == .calculator) {
            if showsActions { actionTarget = nil; return }
            // 6.8 (Codex review K1): inside a screen a click selects and a
            // second click (or ↩) acts — one click never quits or trashes.
            if !navigation.isRoot, !selected {
                selectedID = item.id
                return
            }
            selectedID = item.id
            perform(item.primary, of: item)
        } label: {
            if item.section == .calculator {
                calculatorRow(item, selected: selected)
            } else {
                standardRow(item, subtitle: subtitle, selected: selected, style: style,
                            quickRun: showsQuickRunHints && index < 9 && quickRunAllowed ? index + 1 : nil)
            }
        }
        .contextMenu {
            ForEach(Array(panelActions(item).enumerated()), id: \.offset) { _, action in
                Button(action.title, role: action.isDestructive ? .destructive : nil) {
                    actionTarget = nil
                    perform(action, of: item)
                }
                .disabled(item.isDimmed)
            }
            if PaletteKnowledgeStore.shared.knowledge.decayedScore(item.id, now: Date()) > 0 {
                Divider()
                Button("Forget This Suggestion") { PaletteKnowledgeStore.shared.forget(item.id); refreshToken += 1 }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(item, subtitle: subtitle))
        .accessibilityValue(item.checked.map { $0 ? "ticked" : "not ticked" } ?? "")
        .accessibilityHint(showsActions ? "Close actions" : item.isDimmed ? item.disabledLabel : item.primary.title)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
    }

    func accessibilityLabel(_ item: PaletteItem, subtitle: String) -> String {
        var parts = [item.title, subtitle]
        if navigation.isRoot, launcherFavorites.contains(item.id), LauncherFavorites.allows(item, switches: .shared) {
            parts.append("Favorite")
        }
        if let accessory = item.accessory { parts.append(accessory) }
        if let keys = item.shortcut { parts.append(keys) }
        if item.isDimmed, item.accessory != item.disabledLabel { parts.append(item.disabledLabel) }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @ViewBuilder
    private func badge(_ item: PaletteItem, selected: Bool) -> some View {
        // Real app, file and capture artwork as it is; anything else is the
        // icon tile of the tool it belongs to (9.0, second pass), as Spotlight
        // and Raycast show a command's app. The first pass drew thin outlines.
        let side = PaletteMetrics.rowBadge
        Group {
            if let glyph = item.glyph {
                Text(glyph).font(AOMFont.command)
            } else if let image = item.image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else if let target = Self.rootWindowTarget(item) {
                RoundedRectangle(cornerRadius: AOMIconTile.radius(side), style: .continuous)
                    .fill(AOMTint.blue.tile)
                    .overlay {
                        LauncherPlacementMark(target: target)
                            .fill(.white, style: FillStyle(eoFill: true))
                            .frame(width: side * 0.62, height: side * 0.62 / 1.6)
                    }
            } else {
                AOMIconTile(identity: item.tile, size: side, active: !item.isDimmed)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// Allow for section headers without shrinking the text or flattening density preferences.
    static func resultHeight(rowHeight: CGFloat, browsing: Bool) -> CGFloat {
        browsing ? max(30, rowHeight - AOMSpace.x2) : rowHeight
    }

    /// Compact density and the preview column keep a single title line.
    /// A regular search has room for a second, aligned path or description.
    static func stacksResult(isRoot: Bool, searching: Bool, detail: Bool, height: CGFloat) -> Bool {
        isRoot && searching && !detail && height >= 44
    }

    private func standardRow(_ item: PaletteItem, subtitle: String, selected: Bool,
                             style: ResultStyle, quickRun: Int?) -> some View {
        let destructive = item.primary.isDestructive && navigation.current == .confirm
        let ink = destructive ? AOMColor.dangerText : item.isDimmed ? AOMColor.textGuide : AOMCraftColor.ink
        let layout = style.twoLines
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x0_5))
            : AnyLayout(HStackLayout(spacing: AOMSpace.x2))
        return HStack(spacing: AOMSpace.x2) {
            if let checked = item.checked {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .aomText(AOMFont.title, checked ? AOMColor.accent : AOMCraftColor.inkSecondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }
            badge(item, selected: selected && !showsActions)
            layout {
                Text(item.title)
                    .aomText(AOMFont.body.weight(selected ? .semibold : .regular), ink)
                    .lineLimit(1)
                    .layoutPriority(1)
                if !style.companion, item.section != .recent, !subtitle.isEmpty {
                    Text(subtitle)
                        .aomText(style.twoLines ? AOMFont.caption : AOMFont.callout, AOMColor.textGuide)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if navigation.isRoot, !showsActions, launcherFavorites.contains(item.id),
               Self.showsFavoriteMark(item, selected: selected, quickRun: quickRun),
               LauncherFavorites.allows(item, switches: .shared) {
                Image(systemName: "star.fill")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .accessibilityHidden(true)
            }
            rowMetadata(item, style: style, quickRun: quickRun)
        }
        .frame(height: style.height)
    }

    /// The selected item has a real footer button; grouped rows are already
    /// named by their header. Never displace a state, key or check mark.
    static func showsFavoriteMark(_ item: PaletteItem, selected: Bool, quickRun: Int?) -> Bool {
        !selected && item.group != LauncherFavorites.heading && quickRun == nil
            && item.accessory == nil && item.checked == nil && item.shortcut == nil
    }

    @ViewBuilder
    private func rowMetadata(_ item: PaletteItem, style: ResultStyle, quickRun: Int?) -> some View {
        if let accessory = item.accessory {
            // Unavailable / protected and other state keep full contrast.
            Text(accessory)
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
                .layoutPriority(1)
        } else if item.section == .recent, quickRun == nil {
            Text(item.subtitle)
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
        } else if style.searching, navigation.isRoot, !style.companion, item.section != .commands,
                  item.placement == .ranked, !item.pushes, item.shortcut == nil, quickRun == nil {
            // Specific origins help disambiguate a result. A generic
            // “Commands” label on every row only competes with shortcuts.
            Text(sectionTitle(item.section))
                .aomText(AOMFont.caption, AOMColor.textGuide)
                .lineLimit(1)
        }
        if let quickRun {
            AOMCraftKeycap(text: "⌃\(quickRun)")
        } else if let key = item.quickKey {
            AOMCraftKeycap(text: key)
                .accessibilityLabel("Quick Key \(key)")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("launcher.quickKey", ["key": key, "shared": quickKeys.quickKeys.ids(matching: key).count])
#endif
        } else if let keys = item.shortcut {
            // Read a chord as one unit. Avoid allocating modifier arrays
            // and drawing a separate plate and border around each key.
            Text(keys)
                .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
        } else if item.pushes, item.accessory == nil {
            Image(systemName: "chevron.right")
                .aomText(AOMFont.caption.weight(.semibold), AOMCraftColor.inkSecondary)
                .accessibilityHidden(true)
        }
    }

    /// Raycast's calculator: the question and the answer side by side, large.
    private func calculatorRow(_ item: PaletteItem, selected: Bool) -> some View {
        AOMCalculatorSplitCard(expression: item.subtitle, expressionLabel: item.accessory ?? "Question",
                               answer: item.title, answerLabel: "Answer")
            .overlay {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    // 7.46: the selection is neutral, like every other row (no blue edge).
                    .strokeBorder(selected ? AOMColor.strongLine : .clear, lineWidth: 1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, -AOMSpace.x2)
            .textSelection(.enabled)
    }

    /// Exactly the action Return will perform, also while browsing the
    /// inspector. An invalidated inspector must not expose the row default.
    func actionBar(_ item: PaletteItem?, listing: LauncherActionPanel.Listing, width: CGFloat) -> some View {
        if navigation.current == .ai, isSearching, !showsActions {
            return AOMLauncherFooterBar(
                breadcrumbSymbol: AOMSymbol.ask, breadcrumbPath: "Ask AI",
                primaryTitle: "Ask \(ai.model.title)", status: ai.isRunning ? "Still answering" : nil,
                offersActions: hasAdditionalActions(item),
                onPrimary: { askAI(trimmed) },
                onActionsPanel: { toggleActions(item) })
        }
        if isCollapsed {
            return AOMLauncherFooterBar(
                breadcrumbSymbol: "arrow.down", breadcrumbPath: "Type to search, or press ↓",
                primaryTitle: "Show Recent", offersActions: false,
                onPrimary: { compactOpened = true }, onActionsPanel: {})
        }
        if inlineActionEditor != nil {
            return AOMLauncherFooterBar(
                breadcrumbSymbol: "list.bullet", breadcrumbPath: item.map { sectionTitle($0.section) } ?? "Actions",
                primaryTitle: nil, offersActions: true, actionsOpen: true, editing: true,
                onPrimary: {}, onActionsPanel: { finishInlineActionEditor() })
        }
        let target = actionTarget
        let index = actionIndex
        let source = resultsCache.key
        let isVisible = target == nil || listing.contains(index)
        let action = isVisible ? Self.footerAction(for: item, presented: target, index: index, actions: listing.actions) : nil
        let subject = action.flatMap { command in
            item.map { Self.footerSubject(verb: command.title, target: $0.actionSubject) }
        }
        let path = navigation.current.map { _ in navigation.breadcrumb.joined(separator: " › ") }
            ?? item.map { sectionTitle($0.section) } ?? "All of MacOS"
        let label = action?.isDestructive == true ? (item?.title ?? path) : path
        let status = item?.isDimmed == true ? item?.disabledLabel : nil
        return AOMLauncherFooterBar(
            breadcrumbSymbol: target == nil ? (navigation.current?.symbol ?? "command") : "list.bullet",
            breadcrumbPath: label,
            subject: subject,
            primaryTitle: action?.title,
            primaryDestructive: action?.isDestructive == true,
            status: status,
            offersActions: target != nil || hasAdditionalActions(item),
            actionsOpen: target != nil,
            quick: quickChoice(item, width: width),
            favorite: favoriteButton(item),
            feedback: LauncherFeedback.footerShows(screens.feedback, screenNotice: screens.notice) ? screens.feedback : nil,
            onPrimary: {
                if let target {
                    chooseAction(at: index, target: target)
                } else if isPresented, !showsActions, let item, let current = selection(in: results),
                          source == resultsCache.key, current.id == item.id, current.title == item.title,
                          current.sourceIntent == item.sourceIntent,
                          current.primary.title == item.primary.title,
                          current.primary.isDestructive == item.primary.isDestructive,
                          current.primary.effect == item.primary.effect {
                    perform(current.primary, of: current)
                }
            },
            onActionsPanel: { toggleActions(item) })
    }

    private func quickChoice(_ item: PaletteItem?, width: CGFloat) -> AOMLauncherFooterBar.QuickButton? {
        guard width >= 600, navigation.isRoot, !showsActions,
              let choice = QuickChoice(item, source: resultsCache.key) else { return nil }
        return .init(choice: choice) {
            guard isPresented, !showsActions, navigation.isRoot, !editingQuicklinks, !editingLinkRouter,
                  NSApp.modalWindow == nil, let live = selection(in: results),
                  let action = choice.resolve(live, source: resultsCache.key) else { return }
            perform(action, of: live)
        }
    }

    static func footerAction(for item: PaletteItem?, presented: ActionTarget?, index: Int,
                             actions: [PaletteAction]) -> PaletteAction? {
        guard let item, !item.isDimmed else { return nil }
        guard let presented else { return item.primary }
        guard presented.matches(item, actions: actions), actions.indices.contains(index) else { return nil }
        return actions[index]
    }

    /// Pure: the footer's "Open" and "Safari" — the verb without its "…",
    /// and the target unless the verb already names it ("Quit Safari").
    static func footerSubject(verb: String, target: String) -> (verb: String, target: String) {
        var action = verb.trimmingCharacters(in: .whitespaces)
        if action.hasSuffix("…") { action.removeLast() }
        let object = target.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .newlines).first ?? ""
        guard !action.isEmpty else { return (object, "") }
        if object.isEmpty || action.localizedCaseInsensitiveContains(object) { return (action, "") }
        if object.lowercased().hasPrefix(action.lowercased() + " ") { return (object, "") }
        return (action, object)
    }

    /// One heading names the exact target and lines the action field up
    /// with its list. Nothing here mirrors the original (possibly secure)
    /// query. The original selection, search text and scroll state survive.
    func actionHeading(_ item: PaletteItem, width: CGFloat, matches: Int) -> some View {
        let fieldWidth = LauncherActionPanel.fieldWidth(in: width)
        return HStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                if width >= 600 { badge(item, selected: false) }
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(item.latestFile == nil ? "Actions for" : item.title)
                        .aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1)
                    Text(item.actionSubject)
                        .aomText(AOMFont.headline, AOMCraftColor.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, AOMSpace.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(item.actionSubject)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Divider()
            Group {
                if let editor = inlineActionEditor {
                    Label(editor.kind == .hotkey ? "Keyboard Shortcut" : "Search Alias",
                          systemImage: editor.kind == .hotkey ? "keyboard" : "textformat")
                        .aomText(AOMFont.headline, AOMCraftColor.ink)
                        .padding(.horizontal, AOMSpace.x3)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    actionFilter(matches: matches)
                }
            }
            .frame(width: fieldWidth, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(AOMCraftColor.well)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("launcher.action.header", [
            "resultFocused": isFieldFocused, "filterFocused": isActionSearchFocused,
            "aliasFocused": isAliasFieldFocused, "mode": inlineActionEditor?.kind.rawValue ?? "filter",
            "matches": matches
        ])
#endif
    }

    func actionPanel(_ item: PaletteItem, listing: LauncherActionPanel.Listing) -> some View {
        let rows = listing.rows
        let actions = listing.actions
        return VStack(alignment: .leading, spacing: 0) {
            if let editor = inlineActionEditor {
                inlineActionForm(editor, item: item)
            } else {
                if rows.isEmpty {
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text("No matching actions").aomText(AOMFont.headline, AOMColor.text)
                        Button("Clear Filter") { actionQuery = ""; isActionSearchFocused = true }
                            .buttonStyle(.link)
                    }
                    .padding(AOMSpace.x3)
                    Spacer(minLength: 0)
                } else {
                    actionRows(rows, actions: actions, item: item)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AOMCraftColor.well)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(item.title)")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
            guard PresetManager.isUIPreview, CommandLine.arguments.contains("--aom-preview-palette-actions") else { return }
            AOMPreviewLayoutReport.note("Launcher Actions", [
                "visible": size.width > 0 && size.height > 0 && actions.count > 1,
                "width": Double(size.width), "height": Double(size.height), "count": actions.count
            ])
            reportActionPanel(rows)
        }
        .onChange(of: actionQuery) { _, _ in reportActionPanel(rows) }
        .onChange(of: inlineActionEditor?.kind) { _, _ in reportActionPanel(rows) }
        .onDisappear {
            if PresetManager.isUIPreview, CommandLine.arguments.contains("--aom-preview-palette-actions") {
                AOMPreviewLayoutReport.note("Launcher Actions", ["visible": false])
            }
        }
#endif
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func reportActionPanel(_ rows: [LauncherActionPanel.Row]) {
        guard PresetManager.isUIPreview, CommandLine.arguments.contains("--aom-preview-palette-actions") else { return }
        AOMPreviewLayoutReport.note("Launcher Actions", [
            "filtered": !actionQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "visibleCount": rows.count, "editor": inlineActionEditor?.kind.rawValue ?? "none"
        ])
    }
#endif

    private func actionFilter(matches: Int) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AOMColor.textGuide)
                .accessibilityHidden(true)
            TextField("", text: $actionQuery, prompt: Text("Search actions…").foregroundStyle(AOMColor.textGuide))
                .textFieldStyle(.plain)
                .font(AOMFont.body)
                .focused($isActionSearchFocused)
                .accessibilityLabel("Search actions")
                .padding(AOMSpace.x1)
                .aomFocusRing(isActionSearchFocused, radius: AOMRadius.control)
            if !actionQuery.isEmpty {
                Button { actionQuery = ""; isActionSearchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(AOMColor.textGuide)
                        .frame(width: AOMSize.tokenHeight, height: AOMSize.tokenHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear action search")
                .help("Clear action search (Esc)")
            } else {
                Text("\(matches)")
                    .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    .fixedSize()
                    .accessibilityLabel(matches == 1 ? "1 action" : "\(matches) actions")
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowStandard)
        .onAppear { if showsActions { isActionSearchFocused = true } }
    }

    private func actionRows(_ rows: [LauncherActionPanel.Row], actions: [PaletteAction], item: PaletteItem) -> some View {
        ScrollViewReader { proxy in
            ScrollView { AOMOverlayScrollers {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    ForEach(rows) { row in
                        if let heading = row.heading {
                            Text(heading.rawValue)
                                .aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.leading, AOMSpace.x2)
                                .padding(.top, AOMSpace.x1)
                        }
                        actionPanelRow(actions[row.index], index: row.index, of: item)
                            .id(row.index)
                    }
                }
                .padding(AOMSpace.x2)
            }}
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: actionIndex) { _, index in
                if rows.contains(where: { $0.index == index }) { proxy.scrollTo(index) }
            }
        }
    }

    private func inlineActionForm(_ editor: InlineActionEditor, item: PaletteItem) -> some View {
        let configured: String? = switch editor.kind {
        case .hotkey: hotkeys.binding(for: item.id)?.display
        case .alias: aliasStore.aliases[item.id]
        case .quickKey: quickKeys.key(for: item.id)
        }
        let guide: String = switch editor.kind {
        case .hotkey: "Works in every app. Press the keys, then Save."
        case .alias: "Type this exact word in a launcher scope that contains this result."
        case .quickKey: "Type these letters to put this first. Two results may share one."
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text(guide)
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                if let configured {
                    Label("Current: \(configured)", systemImage: "checkmark.circle")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                if editor.kind == .hotkey {
                    Text(editor.proposal?.displayString ?? "Press a key combination")
                        .aomText(AOMFont.body.monospacedDigit(), AOMColor.text)
                        .padding(AOMSpace.x2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .aomObjectCard(radius: AOMRadius.control)
                        .accessibilityLabel("Proposed shortcut")
                        .accessibilityValue(editor.proposal?.displayString ?? "Not recorded")
                } else {
                    TextField(editor.kind == .quickKey ? "Quick Key" : "Alias",
                              text: Binding(get: { inlineActionEditor?.alias ?? "" }, set: { value in
                        inlineActionEditor?.alias = value
                        inlineActionEditor?.error = nil
                    }))
                    .textFieldStyle(.roundedBorder)
                    .focused($isAliasFieldFocused)
                    .accessibilityLabel(editor.kind == .quickKey ? "Quick Key" : "Search alias")
                    .onAppear { isAliasFieldFocused = true }
                }
                if let error = editor.error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .aomText(AOMFont.callout, AOMColor.dangerText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: AOMSpace.x2) {
                    if configured != nil {
                        Button("Clear") { saveInlineActionEditor(clear: true) }
                            .help("Remove the current \(editor.kind == .hotkey ? "shortcut" : editor.kind == .alias ? "alias" : "Quick Key")")
                    }
                    Spacer(minLength: 0)
                    Button("Cancel") { finishInlineActionEditor() }
                    Button("Save") { saveInlineActionEditor() }
                        .aomPrimaryButton()
                        .disabled(editor.kind == .hotkey ? editor.proposal == nil || editor.error != nil
                                  : editor.kind == .quickKey ? !AOMQuickKeys.isValid(AOMQuickKeys.canonical(editor.alias))
                                  : LauncherAliasStore.canonical(editor.alias).isEmpty)
                }
                .controlSize(.small)
            }
            .padding(AOMSpace.x3)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func actionPanelRow(_ action: PaletteAction, index: Int, of item: PaletteItem) -> some View {
        let isCurrent = index == actionIndex
        let target = actionTarget
        let keys = LauncherActionPanel.keys(index: index, selected: actionIndex, item: item, action: action)
        return Button(role: action.isDestructive ? .destructive : nil) {
            chooseAction(at: index, target: target)
        } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: action.symbol ?? (index == 0 ? "return" : "bolt"))
                    .aomText(AOMFont.callout.weight(.medium), action.isDestructive ? AOMColor.dangerText
                             : isCurrent ? AOMColor.accent : AOMCraftColor.inkSecondary)
                    .frame(width: AOMIcon.row)
                    .accessibilityHidden(true)
                Text(action.title)
                    .aomText(AOMFont.body.weight(isCurrent ? .semibold : .regular), action.isDestructive ? AOMColor.dangerText : AOMCraftColor.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: AOMSpace.x1)
                ForEach(keys, id: \.self) { key in AOMCraftKeycap(text: key) }
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1)
            .frame(minHeight: AOMSpace.x8)
            .background(isCurrent ? launcherSelection : .clear,
                        in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aomCalmHover(radius: AOMRadius.control)
        .accessibilityAddTraits(.aomSelected(isCurrent, base: .isButton))
    }
}

/// 8.8 (R-180, NN/g empty states): while Clipboard's saved history is still
/// being read the launcher says so, instead of "Clipboard history is empty"
/// turning into clips a moment later.
enum LauncherClipboardLoading {
    static let title = "Reading clipboard history…"
    static let detail = "Saved clips appear here as soon as they are read."
    static let symbol = "hourglass"
}

extension QuickCommandPalette.PaletteItem {
    /// 9.0: the icon tile of a row that has no artwork of its own.
    var tile: AOMIdentity {
        if let identity, identity.tint != nil { return identity }
        return AOMIdentity(symbol: identity?.symbol ?? icon, color: AOMBrand.graphite, tint: tileTint)
    }

    /// Pure: the tool a command belongs to, from its id and then its section.
    var tileTint: AOMTint {
        let kinds: [(prefixes: [String], tint: AOMTint)] = [
            (["capture", "record", "ocr", "ruler"], .purple),
            (["clipboard", "clip", "snippet", "emoji", "symbols"], .orange),
            (["window", "tile", "layout", "scene", "display", "space"], .blue),
            (["files", "file", "folder", "latest", "archive", "convert"], .sky),
            (["focus"], .indigo),
            (["timer"], .amber),
            (["color"], .fuchsia),
            (["tool.mirror"], .green),
            (["tool.cleaning"], .sky),
            (["make"], .teal),
            (["audio", "sound", "mic", "volume", "dictation"], .fuchsia),
            (["ai.", "ask"], .fuchsia),
            (["trigger", "automation", "action", "script"], .amber),
            (["calendar", "schedule", "event", "dday", "coach"], .rose),
            (["contacts", "contact", "browser", "bookmark", "quicklink", "link"], .teal),
            (["calculator"], .green),
            (["battery", "awake"], .green),
            (["kill", "confirm", "trash"], .red),
            (["settings", "go.", "launcher", "menu"], .graphite),
            (["system", "proc", "brew", "module"], .steel),
        ]
        if let kind = kinds.first(where: { $0.prefixes.contains { id.hasPrefix($0) } }) { return kind.tint }
        switch section {
        case .events: return .rose
        case .calculator: return .green
        case .quicklinks, .bookmarks, .contacts, .fallback: return .teal
        case .automations, .scripts: return .amber
        case .clipboard, .snippets, .emoji: return .orange
        case .captures: return .purple
        case .recentFiles, .files: return .sky
        case .commands, .menuItems, .applications: return .steel
        case .recent, .navigation: return .graphite
        }
    }
}
