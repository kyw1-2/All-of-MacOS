import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    // MARK: Pieces

    func searchField(count: Int) -> some View {
        // One alignment line for the whole palette: the search glyph,
        // section titles, row icons and the action bar start 16 pt in,
        // and the query lines up with the row titles.
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: navigation.isRoot ? searchScope.symbol : "magnifyingglass")
                .font(AOMFont.command.weight(.medium))
                .foregroundStyle(AOMCraftColor.inkSecondary)
                .frame(width: PaletteMetrics.rowBadge)
                .accessibilityHidden(true)
            if let route = navigation.current {
                // 6.7: where you are, as Raycast's navigation title; click to go back.
                Button { pop() } label: {
                    HStack(spacing: AOMSpace.x1) {
                        Image(systemName: "chevron.left").font(AOMFont.caption.weight(.bold))
                        Text(navigation.breadcrumb.last ?? route.title).font(AOMFont.callout.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(route == .confirm ? AOMColor.dangerText : AOMColor.accent)
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMSize.tokenHeight)
                    .background((route == .confirm ? AOMColor.danger : AOMColor.accent).opacity(contrast == .increased ? 0.22 : 0.12),
                                in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Back (esc)")
                .accessibilityLabel("Back from \(route.title)")
            } else if searchScope == .all, let match = PaletteQuicklinks.match(query, in: quicklinks.links),
                      !(match.link.keyword == "brew" && match.link.template == "https://formulae.brew.sh/formula/{query}") {
                // The matched quicklink reads as a token before the search.
                Text(match.link.name)
                    .font(AOMFont.callout.weight(.medium))
                    .foregroundStyle(AOMColor.accent)
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMSize.tokenHeight)
                    .background(AOMColor.accent.opacity(contrast == .increased ? 0.22 : 0.12), in: Capsule())
                    .accessibilityLabel("Quicklink \(match.link.name)")
            }
            // 7.0: the prompt in launcher ink (the system placeholder is too faint over glass).
            let prompt = Text(navigation.current == .ai && !ai.messages.isEmpty ? "Ask a follow-up…"
                              : navigation.current?.placeholder ?? searchScope.prompt)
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
                .font(host == .launcher ? PaletteMetrics.launcherQueryFont : AOMFont.pageStatus.weight(.regular))
                .focused($isFieldFocused)
                .background {
                    if host == .launcher {
                        LauncherQueryAnchor(
                            wantsQuery: navigation.current?.isSearchable != false && !showsActions
                                && !editingQuicklinks && !editingLinkRouter,
                            focused: Binding(get: { isFieldFocused }, set: { isFieldFocused = $0 })
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                // Keep the cue on the actual input, not the row of adjacent
                // buttons. Mouse clicks stay quiet; Tab makes focus visible.
                .padding(.vertical, AOMSpace.x1)
                .aomFocusRing(isFieldFocused && !showsActions, radius: AOMRadius.control)
            if navigation.isRoot, searchScope == .all || searchScope == .files, recentFiles.isLoading {
                // Spotlight is still answering (report 04 §5.5).
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Searching files")
            }
            if navigation.current == .ai {
                // Raycast's model dropdown at the end of the field.
                AOMAIModelMenu(chat: ai)
            } else if navigation.isRoot {
                rootSearchControls
            } else if isSearching {
                Text("\(count) result\(count == 1 ? "" : "s")")
                    .font(AOMFont.caption.monospacedDigit())
                    .foregroundStyle(AOMCraftColor.inkTertiary)
            }
        }
        .padding(.horizontal, AOMSpace.x4)
        .frame(height: host == .launcher ? PaletteMetrics.launcherSearchHeight : AOMSize.rowDetail)
    }

    @ViewBuilder
    private var rootSearchControls: some View {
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
        if canShowRootPreview {
            Button {
                rootPreviewVisible.toggle()
                showsActions = false
                isFieldFocused = true
            } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(rootPreviewVisible ? AOMColor.accent : AOMCraftColor.inkSecondary)
                    .frame(width: AOMSize.tokenHeight, height: AOMSize.tokenHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("i", modifiers: .command)
            .accessibilityLabel(rootPreviewVisible ? "Hide details" : "Show details")
            .help(rootPreviewVisible ? "Hide details (⌘I)" : "Show details (⌘I)")
        }
        let tabDraft = rootTabAction() == .draft
        Button { draftAI() } label: {
            HStack(spacing: AOMSpace.x1) {
                Label("Ask AI", systemImage: "sparkles")
                    .font(AOMFont.callout.weight(.medium))
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                if tabDraft { AOMCraftKeycap(text: "⇥").accessibilityHidden(true) }
            }
            .fixedSize()
            .frame(minHeight: AOMSize.tokenHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tabDraft ? "Tab opens a draft with \(ai.model.title). Return sends it."
                       : "Draft a question for \(ai.model.title). Choose model with ⌘P.")
        .accessibilityHint("Opens a draft with \(ai.model.title) without sending")
    }

    /// 6.7: "No search results" and "nothing to list" read differently,
    /// and a screen never falls back to a web search.
    private var emptyTitle: String {
        switch navigation.current {
        case nil: return isSearching ? "No results for “\(query)”" : searchScope.emptyTitle
        case .killApps?: return isSearching ? "No running app matches “\(query)”" : "No app AOM can quit is running"
        case .killProcess?: return screens.processes == nil ? "Reading processes…" : (isSearching ? "No process matches “\(query)”" : "No process to end")
        case .uninstallApps?: return isSearching ? "No installed app matches “\(query)”" : "No app AOM can uninstall"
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
        // 7.12: an empty history isn't a search with no match.
        case .clipboard? where !isSearching && clipboardFilter == nil:
            return "What you copy shows up here. Clipboard collecting can be paused from the AOM menu."
        default: return "esc goes back to the previous screen."
        }
    }

    var emptyState: some View {
        VStack(spacing: AOMSpace.x2) {
            Image(systemName: isSearching ? "magnifyingglass" : "tray")
                .font(AOMFont.title.weight(.regular)).imageScale(.large)
                .foregroundStyle(AOMCraftColor.inkSecondary)
                .padding(.bottom, AOMSpace.x1)
                .accessibilityHidden(true)
            Text(emptyTitle).font(AOMFont.headline).foregroundStyle(AOMCraftColor.ink)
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
                Button("Show Everything") { clipboardFilter = nil; isFieldFocused = true }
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

    func resultList(_ items: [PaletteItem], selected: PaletteItem?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if showsHeader(at: index, in: items) {
                            Text(headerTitle(item, index: index))
                                .font(AOMFont.callout.weight(.semibold))
                                .foregroundStyle(AOMColor.textGuide)
                                .padding(.horizontal, AOMSpace.x2)
                                .padding(.top, index == 0 ? 0 : (browsingRoot ? AOMSpace.x1 : AOMSpace.x3))
                                .padding(.bottom, browsingRoot ? AOMSpace.x0_5 : AOMSpace.x1)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(item, selected: item.id == selected?.id, index: index)
                            .id(item.id)
                    }
                }
                .padding(AOMSpace.x2)
            }
            // 7.2 (report 05 §4): rows fade under the field and the footer
            // instead of being cut by a hard edge.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 10)
                }
            }
            .onAppear {
                // Toggling details rebuilds the list; keep the highlighted row on screen.
                if let id = selected?.id, id != items.first?.id { proxy.scrollTo(id, anchor: nil) }
            }
            .onChange(of: searchScope) { _, _ in
                if let id = items.first?.id { proxy.scrollTo(id, anchor: .top) }
            }
            .onChange(of: selectedID) { _, id in
                // 7.53.2: another row drops a pending Kill Process question
                // (a click selects and asks in one event: that row keeps it).
                if screens.killConfirmation.armed != id { screens.cancelForceQuit() }
                if let id { proxy.scrollTo(id, anchor: nil) }
                previewTheme(forSelection: id)
            }
        }
    }

    /// Section titles while browsing; while searching only where the pinned
    /// rows and the fallbacks start, since the middle is one ranked list.
    private func headerTitle(_ item: PaletteItem, index: Int) -> String {
        if !navigation.isRoot { return item.group ?? "" }
        if item.placement == .fallback {
            // 7.41 (UI/UX review L1): the fallbacks lead only when nothing on
            // this Mac matched; the header says so before offering them.
            return Self.fallbackHeader(leadsResults: index == 0 && isSearching, standard: sectionTitle(.fallback))
        }
        if !isSearching, searchScope == .apps, !item.isSuggestion { return "Running Apps" }
        return item.isSuggestion ? "Suggestions" : sectionTitle(item.section)
    }

    private func showsHeader(at index: Int, in items: [PaletteItem]) -> Bool {
        let item = items[index]
        let previous = index > 0 ? items[index - 1] : nil
        // A screen groups its rows by `group`, searching or not.
        if !navigation.isRoot {
            guard let group = item.group, !group.isEmpty, navigation.current != .confirm else { return false }
            return previous?.group != group
        }
        if !isSearching {
            guard let previous else { return true }
            return previous.isSuggestion != item.isSuggestion || (!item.isSuggestion && previous.section != item.section)
        }
        if item.placement == .fallback { return previous?.placement != .fallback }
        return false
    }

    func row(_ item: PaletteItem, selected: Bool, index: Int) -> some View {
        // The hover lives in the row (6.5): moving the pointer redraws one
        // row, not the palette and its search. 6.7: a destructive answer is
        // selected in red.
        PaletteRowButton(selected: selected,
                         tint: item.isDimmed ? Color.gray.opacity(0.55)
                             : item.primary.isDestructive && navigation.current == .confirm ? AOMColor.danger : nil,
                         plain: item.section == .calculator) {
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
                standardRow(item, selected: selected, quickRun: showsQuickRunHints && index < 9 && quickRunAllowed ? index + 1 : nil)
            }
        }
        .contextMenu {
            ForEach(Array(panelActions(item).enumerated()), id: \.offset) { _, action in
                Button(action.title) { perform(action, of: item) }
            }
            if PaletteKnowledgeStore.shared.knowledge.decayedScore(item.id, now: Date()) > 0 {
                Divider()
                Button("Forget This Suggestion") { PaletteKnowledgeStore.shared.forget(item.id); refreshToken += 1 }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(item))
        .accessibilityValue(item.checked.map { $0 ? "ticked" : "not ticked" } ?? "")
        .accessibilityHint(item.primary.title)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
    }

    func accessibilityLabel(_ item: PaletteItem) -> String {
        var parts = [item.title, item.visibleSubtitle(for: query)]
        if let accessory = item.accessory { parts.append(accessory) }
        if let keys = item.shortcut { parts.append(keys) }
        if item.isDimmed { parts.append("unavailable") }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @ViewBuilder
    func badge(_ item: PaletteItem, selected: Bool) -> some View {
        if item.section == .recent {
            Image(systemName: item.icon)
                .font(AOMFont.body.weight(.medium))
                .foregroundStyle(AOMCraftColor.inkSecondary)
                .frame(width: PaletteMetrics.rowBadge)
                .accessibilityHidden(true)
        } else if let glyph = item.glyph {
            // 7.2: an emoji is its own badge, drawn large (report 05 §4).
            Text(glyph)
                .font(.system(size: PaletteMetrics.rowBadge * 0.86))
                .frame(width: PaletteMetrics.rowBadge + 4, height: PaletteMetrics.rowBadge)
                .accessibilityHidden(true)
        } else if let image = item.image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: PaletteMetrics.rowBadge, height: PaletteMetrics.rowBadge)
                .accessibilityHidden(true)
        } else {
            // Let file and application artwork stand out. Only a known
            // destination carries the same identity colour as its sidebar.
            AOMAppIcon(item.identity ?? AOMIdentity(symbol: item.icon,
                                                    color: Self.commandColor(id: item.id) ?? Self.sectionColor(item.section)),
                       size: PaletteMetrics.rowBadge, active: !item.isDimmed,
                       style: .glyph, colored: item.section == .navigation && item.identity != nil)
        }
    }

    /// The tool a command row belongs to, from its id's prefix.
    static func commandColor(id: String) -> Color? {
        let prefix = id.split(separator: ".").first.map(String.init) ?? ""
        switch prefix {
        case "capture": return AOMModule.capture.hue
        case "clipboard": return AOMModule.clipboard.hue
        case "window": return AOMModule.tiling.hue
        case "audio": return AOMModule.audio.hue
        case "system": return AOMModule.systemTools.hue
        case "files": return AOMModule.files.hue
        // 6.7: the launcher screens' rows.
        case "kill", "uninstall", "review": return AOMModule.systemTools.hue
        case "sound": return AOMModule.audio.hue
        case "cliphistory": return AOMModule.clipboard.hue
        case "ai": return AOMColor.accent
        case "awake": return AOMModule.focus.hue
        case "battery": return AOMColor.success
        // 7.2
        case "brew", "go": return id == "go.homebrew" || id.hasPrefix("brew") ? Color(red: 0.85, green: 0.6, blue: 0.2) : nil
        case "network", "vpn": return AOMModule.systemTools.hue
        case "snippet", "snippets": return AOMModule.textActions.hue
        case "event", "schedule": return AOMColor.danger
        case "contact", "contacts": return AOMModule.tiling.hue
        case "send": return AOMColor.accent
        case "script", "scripts": return AOMBrand.graphite
        case "confirm": return id == "confirm.accept" ? AOMColor.danger : AOMBrand.graphite
        default: return nil
        }
    }

    /// The hue of a section's rows: the module that owns them, graphite for
    /// system-wide rows.
    static func sectionColor(_ section: Section) -> Color {
        switch section {
        case .commands: return AOMColor.accent
        case .automations: return AOMModule.automation.hue
        case .clipboard: return AOMModule.clipboard.hue
        case .captures: return AOMModule.capture.hue
        case .recentFiles, .files: return AOMModule.files.hue
        case .quicklinks, .bookmarks: return AOMModule.tiling.hue
        case .calculator, .navigation, .applications, .menuItems, .fallback, .recent: return AOMBrand.graphite
        case .emoji: return AOMColor.warning
        case .snippets: return AOMModule.textActions.hue
        case .scripts: return AOMBrand.graphite
        case .events: return AOMColor.danger
        case .contacts: return AOMModule.tiling.hue
        }
    }

    private var browsingRoot: Bool { host == .launcher && navigation.isRoot && !isSearching }

    /// Allow for section headers without shrinking the text or flattening density preferences.
    static func resultHeight(rowHeight: CGFloat, browsing: Bool) -> CGFloat {
        browsing ? max(30, rowHeight - AOMSpace.x2) : rowHeight
    }

    /// Compact density and the preview column keep a single title line.
    /// A regular search has room for a second, aligned path or description.
    static func stacksResult(isRoot: Bool, searching: Bool, detail: Bool, height: CGFloat) -> Bool {
        isRoot && searching && !detail && height >= 44
    }

    private func standardRow(_ item: PaletteItem, selected: Bool, quickRun: Int? = nil) -> some View {
        // 7.0: Raycast's neutral selection — the row's colours stay, so the
        // subtitle and keys read the same selected or not.
        let destructive = item.primary.isDestructive && navigation.current == .confirm
        return HStack(spacing: AOMSpace.x2 + 2) {
            if let checked = item.checked {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(checked ? AOMColor.accent : AOMCraftColor.inkSecondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }
            badge(item, selected: selected)
            let twoLines = Self.stacksResult(isRoot: navigation.isRoot, searching: isSearching,
                                             detail: showsDetailPane, height: PaletteMetrics.rowHeight)
            let layout = twoLines
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x0_5))
                : AnyLayout(HStackLayout(spacing: AOMSpace.x2))
            layout {
                Text(item.title)
                    .font(AOMFont.body.weight(selected ? .semibold : .medium))
                    .foregroundStyle(destructive ? AOMColor.dangerText : AOMCraftColor.ink)
                    .lineLimit(1)
                    .layoutPriority(1)
                if !showsDetailPane, item.section != .recent, !item.subtitle.isEmpty {
                    Text(item.visibleSubtitle(for: query))
                        .font(twoLines ? AOMFont.caption : AOMFont.callout)
                        .foregroundStyle(AOMColor.textGuide)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            if let accessory = item.accessory {
                // State such as Off or Protected is more important than a category.
                Text(accessory)
                    .font(.subheadline)
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            } else if item.section == .recent, quickRun == nil {
                Text(item.subtitle)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(AOMCraftColor.inkSecondary)
                    .lineLimit(1)
            } else if isSearching, navigation.isRoot, !showsDetailPane,
                      item.placement == .ranked, !item.pushes, item.shortcut == nil, quickRun == nil {
                Text(sectionTitle(item.section))
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textGuide)
                    .lineLimit(1)
                    .fixedSize()
            }
            if let quickRun {
                // 7.2: ⌘ held — ⌘1…⌘9 run these rows (Alfred, Raycast).
                AOMCraftKeycap(text: "⌘\(quickRun)")
            } else if let keys = item.shortcut {
                HStack(spacing: AOMSpace.x0_5 + 1) {
                    ForEach(Array(AOMShortcutKeys.parts(keys).enumerated()), id: \.offset) { _, part in
                        AOMCraftKeycap(text: part)
                    }
                }
            }
            if item.pushes, quickRun == nil, item.shortcut == nil, item.accessory == nil {
                // Raycast: a command that opens a screen.
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AOMCraftColor.inkTertiary)
                    .accessibilityHidden(true)
            }
        }
        .opacity(item.isDimmed ? 0.55 : 1)
        .frame(height: Self.resultHeight(rowHeight: PaletteMetrics.rowHeight, browsing: browsingRoot))
    }

    /// Raycast's calculator: the question and the answer side by side, large.
    private func calculatorRow(_ item: PaletteItem, selected: Bool) -> some View {
        AOMCalculatorSplitCard(expression: item.subtitle, expressionLabel: item.accessory ?? "Question",
                               answer: item.title, answerLabel: selected ? "↩ Copy Answer" : "Answer")
            .overlay {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    // 7.46: the selection is neutral, like every other row (no blue edge).
                    .strokeBorder(selected ? AOMColor.strongLine : .clear, lineWidth: 1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, -(AOMSpace.x2 + 2))
            .textSelection(.enabled)
    }

    /// 7.0: the three-zone footer — where you are, the primary action with
    /// ↩, Actions ⌘K (⌘↩ and every other action are in the panel).
    func actionBar(_ item: PaletteItem?) -> some View {
        // A follow-up draft may sit over an earlier answer. Return asks the
        // typed question; the footer must not advertise Paste Answer instead.
        if navigation.current == .ai, isSearching, !showsActions {
            return AOMLauncherFooterBar(
                breadcrumbSymbol: "sparkles", breadcrumbPath: "Ask AI",
                primaryTitle: "Ask \(ai.model.title)", status: ai.isRunning ? "Still answering" : nil,
                showsActions: hasAdditionalActions(item), bindsKeys: false,
                onPrimary: { askAI(trimmed) },
                onActionsPanel: { toggleActions(item) })
        }
        let path = navigation.current.map { _ in navigation.breadcrumb.joined(separator: " › ") }
            ?? item.map { sectionTitle($0.section) } ?? "All of MacOS"
        let status: String? = item == nil ? (isSearching ? "No match" : nil)
            : item!.isDimmed ? (item!.id.hasPrefix("kill.") ? "Protected" : "Unavailable") : nil
        // 7.36 (§15): the verb and what it acts on at the left, the keys at the right.
        let subject = item.flatMap { $0.isDimmed ? nil : Self.footerSubject(verb: $0.primary.title, target: $0.title) }
        return AOMLauncherFooterBar(
            breadcrumbSymbol: navigation.current?.symbol ?? "command",
            breadcrumbPath: path,
            subject: subject,
            compactSubject: navigation.isRoot && status == nil && item?.primary.isDestructive == false,
            primaryTitle: item?.primary.title,
            primaryDestructive: item?.primary.isDestructive ?? false,
            status: status,
            showsActions: hasAdditionalActions(item),
            bindsKeys: false,
            onPrimary: { if let item { perform(item.primary, of: item) } },
            onActionsPanel: { toggleActions(item) })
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

    /// Every action of the selected row (⌘K): ↑↓ to move, ↩ to run, esc to close.
    func actionPanel(_ item: PaletteItem, availableHeight: CGFloat) -> some View {
        let actions = panelActions(item)
        let maxHeight = max(AOMSpace.x8, availableHeight - PaletteMetrics.actionBarHeight - AOMSpace.x12)
        let listHeight = CGFloat(actions.count) * (AOMSpace.x8 + AOMSpace.x0_5)
        return VStack(alignment: .leading, spacing: 0) {
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AOMCraftColor.inkSecondary)
                .lineLimit(1)
                .padding(.horizontal, AOMSpace.x3)
                .padding(.top, AOMSpace.x2 + 2)
                .padding(.bottom, AOMSpace.x1)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: AOMSpace.x0_5) {
                        ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                            actionPanelRow(action, index: index, of: item)
                                .overlay(alignment: .top) {
                                    if index > 0, actions[index - 1].isDestructive != action.isDestructive {
                                        AOMDivider().padding(.horizontal, AOMSpace.x3)
                                    }
                                }
                                .id(index)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: actionIndex) { _, index in proxy.scrollTo(index, anchor: nil) }
            }
            .frame(height: min(listHeight, maxHeight))
        }
        .padding(.bottom, AOMSpace.x1 + 2)
        .frame(width: PaletteMetrics.actionPanelWidth, alignment: .leading)
        .background(launcherOpaqueBase, in: RoundedRectangle(cornerRadius: AOMCraftRadius.actionPopover, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AOMCraftRadius.actionPopover, style: .continuous)
                .strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMCraftColor.hairline,
                              lineWidth: contrast == .increased ? 1 : 0.5)
        }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(item.title)")
    }

    // 7.38: one action row is a method of its own; inside the panel it made
    // the panel take 0.29 s to type-check.
    private func actionPanelRow(_ action: PaletteAction, index: Int, of item: PaletteItem) -> some View {
        let isCurrent = index == actionIndex
        return Button {
            showsActions = false
            perform(action, of: item)
        } label: {
            HStack(spacing: AOMSpace.x2 + 2) {
                Image(systemName: action.symbol ?? (index == 0 ? "return" : "bolt"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(action.isDestructive ? AOMColor.dangerText : AOMCraftColor.inkSecondary)
                    .frame(width: AOMIcon.row)
                    .accessibilityHidden(true)
                Text(action.title)
                    .font(.body)
                    .foregroundStyle(action.isDestructive ? AOMColor.dangerText : AOMCraftColor.ink)
                    .lineLimit(1)
                Spacer(minLength: AOMSpace.x3)
                if index == 0 { AOMCraftKeycap(text: "↩") }
                if index == 1, !item.secondaries.isEmpty { AOMCraftKeycap(text: "⌘↩") }
                if action.title == "Send To…" { AOMCraftKeycap(text: "⌥↩") }
            }
            .padding(.horizontal, AOMSpace.x2 + 2)
            .frame(height: AOMSpace.x8)
            .background(isCurrent ? launcherSelection : .clear,
                        in: RoundedRectangle(cornerRadius: AOMCraftRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, AOMSpace.x1 + 2)
        .accessibilityAddTraits(.aomSelected(isCurrent, base: .isButton))
    }
}
