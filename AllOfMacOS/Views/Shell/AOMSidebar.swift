import AOMCore
import AppKit
import SwiftUI
import Combine

/// Native page selection with one launcher button, one route per page
/// and a persistent utility footer. A keyboard hint is shown in context,
/// but never takes space from a badge or obscures a tool's name.
///
/// It takes the few values it draws instead of observing AppState, and
/// `==` compares them, so selecting an automation, typing a search or any
/// other app-state change no longer reconfigures every sidebar row.
struct AOMSidebar: View, Equatable {
    /// Not observed: only written to (selection, menu toggles).
    let appState: AppState
    let selected: AOMMainTab
    let engineOn: Bool
    let snappingOn: Bool
    let paletteKeys: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selected == rhs.selected && lhs.engineOn == rhs.engineOn
            && lhs.snappingOn == rhs.snappingOn && lhs.paletteKeys == rhs.paletteKeys
    }

    @State private var pending = AOMSidebarSelection()
    private var selection: Binding<AOMMainTab?> {
        Binding(get: { selected }, set: { value in
            if let apply = pending.request(value, from: selected, in: appState.navigation) {
                DispatchQueue.main.async { apply() }
            }
        })
    }

    /// 7.2.2 (Codex audit R09): Activity leaves the sidebar unless kept there;
    /// ⌘8, Workspace's activity link and the launcher still open it.
    /// 7.40.2: shown by default, in its group, like every other page.
    @AppStorage("AOMSidebarShowsActivity") private var showsActivity = true
    /// 7.14: the pinned pages, in order (route raw values, comma-separated).
    @AppStorage(AOMSidebarFavorites.key) private var favoritesRaw = ""
    @Environment(\.openSettings) private var openSettings

    @Environment(\.aomContrast) private var sidebarContrast
    /// 9.0-d: groups folded by the person, and the 56 pt icon rail (⌥⌘S).
    @AppStorage(AOMSidebarDensity.collapsedKey) private var collapsedRaw = ""
    @AppStorage(AOMSidebarDensity.railKey) private var rail = false
    /// 9.4: tiles that show what the tool last held, and a value beside them.
    @AppStorage(AOMSidebarContent.key) private var showsContent = AOMSidebarContent.showsByDefault
    /// 9.18: the pages that stand in the sidebar, the others under More Pages;
    /// or all of them, in their five groups.
    @AppStorage(AOMSidebarFirstPages.key) private var firstRaw = ""
    @AppStorage(AOMSidebarFirstPages.allKey) private var showsAllPages = AOMSidebarFirstPages.showsAllByDefault
    @AppStorage(AOMWorkspaceDestination.key) private var homeToday = true
    @AppStorage(AOMSidebarFirstPages.moreKey) private var moreOpen = false

    /// The system's own sidebar header: a quiet semibold word, no capitals.
    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(AOMFont.caption.weight(.semibold))
            .foregroundStyle(sidebarContrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
    }

    private func isOpen(_ group: AOMFeatureGroup) -> Bool { AOMSidebarFolding(raw: collapsedRaw).isOpen(group) }

    private func fold(_ group: AOMFeatureGroup) {
        var folding = AOMSidebarFolding(raw: collapsedRaw)
        folding.set(group, open: !folding.isOpen(group))
        withAnimation(AOMMotion.panelCurve) { collapsedRaw = folding.raw }
    }

    /// The page may have been chosen by its key, the launcher or a link.
    private func openGroup(of tab: AOMMainTab) {
        guard !AOMSidebarFavorites.decode(favoritesRaw).contains(tab) else { return }
        guard showsAllPages else {
            if !moreOpen, !AOMSidebarFirstPages(raw: firstRaw).contains(tab) { moreOpen = true }
            return
        }
        guard let group = AOMFeatureGroup.allCases.first(where: { $0.tabs.contains(tab) }) else { return }
        var folding = AOMSidebarFolding(raw: collapsedRaw)
        folding.set(group, open: true)
        if folding.raw != collapsedRaw { collapsedRaw = folding.raw }
    }

    /// 9.16: the heading is the button, with its arrow always there; macOS
    /// shows one only under the pointer. Folded, it says how many pages are in
    /// it, or which one is on screen.
    private func groupHeader(_ section: AOMSidebarRoutes.Group) -> some View {
        foldingHeader(section.id.title, of: section.tabs, open: isOpen(section.id), pages: "the pages of \(section.id.title)") { fold(section.id) }
    }

    private func foldingHeader(_ title: String, of tabs: [AOMMainTab], open: Bool, pages: String, fold: @escaping () -> Void) -> some View {
        let held = open ? nil : tabs.contains(selected) ? selected.title : "\(tabs.count)"
        return Button(action: fold) {
            HStack(spacing: AOMSpace.x1) {
                sectionHeader(title)
                if let held { Text(held).font(AOMFont.caption.monospacedDigit()).foregroundStyle(.aomGuide).lineLimit(1) }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(AOMFont.badge.weight(.semibold)).foregroundStyle(AOMColor.textSecondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: AOMIcon.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(open ? "Hide \(pages)" : "Show \(pages)")
        .accessibilityLabel(title)
        .accessibilityValue(open ? "Expanded" : "Collapsed, \(tabs.count) pages")
    }

    /// 9.18 (AOM-UX-01; HIG Sidebars: group with disclosure controls, let
    /// people choose what is in it): the pages used least, folded until asked
    /// for. A page opened by its key, the launcher, a link or a search opens them.
    @ViewBuilder
    private func moreSection(_ tabs: [AOMMainTab], pinned: [AOMMainTab], short: Bool) -> some View {
        let fold = { withAnimation(AOMMotion.panelCurve) { moreOpen.toggle() } }
        if rail {
            Section {
                Button(action: fold) {
                    Label(moreOpen ? "Fewer Pages" : "More Pages", systemImage: moreOpen ? "chevron.up" : "ellipsis")
                        .foregroundStyle(AOMColor.textGuide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(moreOpen ? "Hide the other pages" : "Show \(tabs.count) more pages")
                .accessibilityLabel("More Pages")
                .accessibilityValue(moreOpen ? "Expanded" : "Collapsed, \(tabs.count) pages")
                if moreOpen { ForEach(tabs) { tab in navigationItem(tab, pinned: pinned, short: short) } }
            }
        } else {
            Section {
                if moreOpen { ForEach(tabs) { tab in navigationItem(tab, pinned: pinned, short: short) } }
            } header: {
                foldingHeader("More Pages", of: tabs, open: moreOpen, pages: "the other pages", fold: fold)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                    .background {
                        // The minimum-size check measures what stands last.
                        if !moreOpen, AOMPreviewSection.enabled {
                            AOMPreviewSection(name: "sidebar.last", facts: ["selected": false])
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
#endif
            }
        }
    }

    @ViewBuilder
    private func groupSection(_ section: AOMSidebarRoutes.Group, pinned: [AOMMainTab], short: Bool) -> some View {
        if rail {
            Section { ForEach(section.tabs) { tab in navigationItem(tab, pinned: pinned, short: short) } }
        } else {
            Section {
                if isOpen(section.id) { ForEach(section.tabs) { tab in navigationItem(tab, pinned: pinned, short: short) } }
            } header: { groupHeader(section) }
        }
    }

    private var railToggle: some View {
        Button { withAnimation(AOMMotion.panelCurve) { rail.toggle() } } label: {
            Label(rail ? "Show Sidebar Names" : "Icon Sidebar", systemImage: rail ? "sidebar.left" : "sidebar.squares.left")
                .labelStyle(.iconOnly)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(rail ? "Show page names (⌥⌘S)" : "Icons only (⌥⌘S)")
    }

    /// The smallest window, where all thirteen pages fit only as small rows.
    @State private var isShort = false
    /// The row size of System Settings › Appearance.
    @Environment(\.sidebarRowSize) private var rowSize

    /// Pure: whether the rows are macOS's small ones. Someone who chose Large
    /// keeps large rows and scrolls (9.2: a small window overruled the choice).
    nonisolated static func usesSmallRows(isShort: Bool, chosen: SidebarRowSize) -> Bool { isShort && chosen != .large }

    /// Pure: the height below which thirteen rows of the usual size don't fit.
    nonisolated static func isShort(height: CGFloat) -> Bool { height < 710 }

    var body: some View {
        sidebar(short: Self.usesSmallRows(isShort: isShort, chosen: rowSize))
            // Only the answer: a window being resized changes the height at
            // every step, and the whole list followed it.
            .onGeometryChange(for: Bool.self, of: { Self.isShort(height: $0.size.height) }) { isShort = $0 }
    }

    private func sidebar(short: Bool) -> some View {
        let routes = AOMSidebarRoutes(raw: favoritesRaw, showsActivity: showsActivity, selected: selected)
        let pinned = routes.favorites
        let places = routes.places(first: AOMSidebarFirstPages(raw: firstRaw))
        let groups = routes.moduleSections
        // 9.0-d: Now (Today, Recap) first, then Favorites, then Make,
        // Arrange, Run and Machine, each foldable. 9.18: unless all pages are
        // asked for, Today, Favorites, the first pages and More Pages.
        return ScrollViewReader { proxy in
        List(selection: selection) {
            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { tab in navigationItem(tab, pinned: pinned, short: short) }
                        .onMove { source, destination in
                            favoritesRaw = AOMSidebarFavorites.moving(favoritesRaw, expected: pinned,
                                                                     from: source, to: destination)
                        }
                } header: { if !rail { sectionHeader("Favorites") } }
            }
            if showsAllPages {
                ForEach(groups) { section in groupSection(section, pinned: pinned, short: short) }
            } else {
                let others = places.first.filter { $0 != .home }
                if !others.isEmpty { Section { ForEach(others) { tab in navigationItem(tab, pinned: pinned, short: short) } } }
                if !places.more.isEmpty { moreSection(places.more, pinned: pinned, short: short) }
            }
        }
        // 9.0 (second pass; HIG Sidebars, WWDC25 310 "remove these visual
        // effect views"): no background of AOM's own. The flat wash of the
        // first pass hid the glass macOS draws here.
        .listStyle(.sidebar)
        .aomWindowPart(.sidebar)
        .aomSoftSelection()
        .onChange(of: selected, initial: true) { _, tab in
            openGroup(of: tab)
            guard tab != .home else { return }
            // A shortcut/deep link may have opened a folded group. Scroll
            // only as far as needed, after the row is inserted, and never
            // overtake a later page choice.
            DispatchQueue.main.async {
                guard appState.navigation.selected == tab else { return }
                proxy.scrollTo(tab, anchor: nil)
            }
        }
        .onChange(of: showsAllPages) { _, _ in
            openGroup(of: selected)
            if selected != .home {
                DispatchQueue.main.async {
                    guard appState.navigation.selected == selected else { return }
                    proxy.scrollTo(selected, anchor: nil)
                }
            }
        }
        .modifier(AOMSidebarRailLabels(rail: rail))
        // The smallest window takes macOS's small sidebar rows, unless the
        // person chose Large; elsewhere their own size stands. (The list's
        // minimum row height alone is ignored below the system's row.)
        .environment(\.defaultMinListRowHeight, short ? AOMSize.sidebarRowShort : AOMSize.sidebarRow)
        .transformEnvironment(\.sidebarRowSize) { if short { $0 = .small } }
        .contentMargins(.top, AOMSpace.x1, for: .scrollContent)
        .aomSidebarTop {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if rail { railToggle.frame(maxWidth: .infinity) }
                AOMSidebarLauncher(keys: paletteKeys, iconOnly: rail)
                homeButton(.today, short: short)
                homeButton(.allTools, short: short)
                if !rail {
                    HStack {
                        sectionHeader("Your tools")
                        Spacer()
                        Button(showsAllPages ? "Compact" : "Show All") {
                            withAnimation(AOMMotion.panelCurve) { showsAllPages.toggle() }
                        }
                        .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                        .help(showsAllPages ? "Show your short list and More Pages" : "Keep every tool visible in its group")
                        .accessibilityLabel(showsAllPages ? "Use compact sidebar list" : "Show all tool pages")
                    }
                    .padding(.horizontal, AOMSpace.x1)
                    .padding(.top, AOMSpace.x2)
                } else {
                    Button {
                        withAnimation(AOMMotion.panelCurve) { showsAllPages.toggle() }
                    } label: {
                        Label(showsAllPages ? "Compact tool list" : "Show all tool pages", systemImage: "list.bullet")
                            .labelStyle(.iconOnly)
                    }.buttonStyle(.borderless)
                    .frame(maxWidth: .infinity)
                    .help(showsAllPages ? "Compact tool list" : "Show all tool pages")
                }
            }
            .padding(.horizontal, rail ? 0 : AOMSpace.rowInset)
            .padding(.bottom, AOMSpace.x2)
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("sidebar.navigation", ["destinations": AOMWorkspaceDestination.allCases.map(\.title),
                                                      "homeSelected": selected == .home,
                                                      "pageCount": groups.flatMap(\.tabs).count + pinned.count])
#endif
        }
        .contentMargins(.bottom, AOMSpace.x2, for: .scrollContent)
        .aomSidebarBar(edge: .bottom, spacing: AOMSpace.x2) {
            if rail {
                VStack(spacing: AOMSpace.x1) {
                    AOMContextSwitcher(rail: true)
                    settingsButton
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, AOMSpace.x2)
            } else {
                sidebarFooter(pinned: pinned, short: short)
            }
        }
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.groups", ["groups": routes.sections.map(\.id.rawValue), "rail": rail,
                                              "collapsed": collapsedRaw, "all": showsAllPages,
                                              "first": places.first.map(\.rawValue), "moreOpen": moreOpen])
#endif
        }
    }

    /// Today and the directory are siblings, not a mode hidden under a
    /// page. Both are keyboard buttons even when the List has another row.
    private func homeButton(_ destination: AOMWorkspaceDestination, short: Bool) -> some View {
        let active = selected == .home && destination == AOMWorkspaceDestination.visible(showingToday: homeToday)
        return Button {
            pending.invalidate()
            homeToday = destination == .today
            appState.selectedMainTab = .home
        } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: destination.symbol).font(AOMFont.body.weight(.medium))
                    .foregroundStyle(AOMColor.text).frame(width: AOMIcon.hitArea)
                    .accessibilityHidden(true)
                if !rail {
                    Text(destination.title).aomText(AOMFont.body.weight(active ? .semibold : .regular), AOMColor.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if destination == .today { statusBadge(for: .home) }
                }
            }
            .frame(maxWidth: .infinity, minHeight: short ? AOMSize.sidebarRowShort : AOMSize.sidebarRow, alignment: rail ? .center : .leading)
            .background(AOMRowPlate(selected: active, radius: AOMRadius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control))
        .accessibilityLabel(destination.title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(destination == .today ? "Open today's workspace and current activity" : "Browse every tool, utility and setup topic")
    }

    private var settingsButton: some View {
        AOMIconButton("gearshape", label: "Settings") { openSettings() }
        .help("Settings (⌘,)")
        .aomCoachAnchor("shell.settings")
    }

    /// One row: whether AOM is on, then the context, More and Settings. The
    /// first pass had two rows, three unlabelled circles and a cut-off name.
    private func sidebarFooter(pinned: [AOMMainTab], short: Bool) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x1) {
                engineSwitch
                Spacer(minLength: 0)
                AOMContextSwitcher()
            }
            HStack(spacing: AOMSpace.x2) {
                Button { openSettings() } label: {
                    Label("Settings", systemImage: "gearshape").labelStyle(.titleAndIcon)
                }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Settings (⌘,)")
                .aomCoachAnchor("shell.settings")
                Spacer(minLength: 0)
                moreMenu(pinned)
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("sidebar.footer", ["compact": short])
#endif
    }

    /// Favorites, the icon rail and the setup guide: rarely used, so behind
    /// one button instead of three.
    private func moreMenu(_ pinned: [AOMMainTab]) -> some View {
        AOMIconMenu(label: "Sidebar Options", help: "The pages shown, favorites, icon sidebar, sidebar content and the setup guide") {
            Toggle("Show All Pages in Sidebar", isOn: $showsAllPages)
            Menu("Pages Above More") { firstPageChoices }.disabled(showsAllPages)
            Divider()
            Menu("Favorites (\(pinned.count) of \(AOMSidebarFavorites.limit))") { favoriteChoices(pinned) }
            Button("Icon Sidebar") { withAnimation(AOMMotion.panelCurve) { rail.toggle() } }
            Toggle("Show Content in Sidebar", isOn: $showsContent)
            Divider()
            Button("Setup Guide") { AOMGuideRequest.shared.show() }
        }
        .aomCoachAnchor("home.setupGuide")
    }

    private var engineSwitch: some View {
        Toggle(isOn: Binding(get: { engineOn }, set: { on in
            if on != appState.globalEnabled { appState.toggleGlobalEnabled() }
        })) {
            Text(engineOn ? "AOM is on" : "Paused").font(AOMFont.callout.weight(.medium))
        }
        .toggleStyle(.switch).controlSize(.mini).fixedSize()
        .accessibilityLabel("AOM automation engine")
        .help(engineOn ? "Pause gestures, shortcuts and automations" : "Resume AOM")
        .aomCoachAnchor("shell.pause")
    }

    /// Every page has the same way into Favorites. It used to require
    /// discovering a secondary click on the right page first.
    @ViewBuilder
    private func favoriteChoices(_ favorites: [AOMMainTab]) -> some View {
        if favorites.count >= AOMSidebarFavorites.limit {
            Text("Uncheck a favorite to add another.")
        }
        ForEach(AOMFeatureGroup.allCases) { group in
            Section(group.title) {
                ForEach(group.tabs.filter { $0 != .home }, id: \.self) { tab in
                    Toggle(tab.title, isOn: Binding(get: { favorites.contains(tab) }, set: { pinned in
                        favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: pinned)
                    }))
                    .disabled(!favorites.contains(tab) && favorites.count >= AOMSidebarFavorites.limit)
                }
            }
        }
    }

    /// Which pages stand over More Pages. Today always does.
    @ViewBuilder
    private var firstPageChoices: some View {
        ForEach(AOMMainTab.displayOrder.filter { $0 != .home }) { tab in
            Toggle(tab.title, isOn: isFirst(tab))
        }
        Divider()
        Button("Use the Usual Pages") { firstRaw = "" }.disabled(firstRaw.isEmpty)
    }

    private func isFirst(_ tab: AOMMainTab) -> Binding<Bool> {
        Binding(get: { AOMSidebarFirstPages(raw: firstRaw).contains(tab) }, set: { first in
            var pages = AOMSidebarFirstPages(raw: firstRaw)
            pages.set(tab, first: first)
            withAnimation(AOMMotion.panelCurve) {
                firstRaw = pages.raw
                // Its row goes where it can still be seen.
                if !first, tab == selected { moreOpen = true }
            }
        })
    }

    @ViewBuilder
    private func statusBadge(for tab: AOMMainTab) -> some View {
        switch tab {
        case .home: AOMWorkspaceSidebarBadge { AOMSidebarValue(tab: tab) }
        case .gestures:
            if !engineOn { AOMSidebarStatusBadge(text: "Paused", tone: .neutral) }
        case .capture: AOMLiveSidebarBadge(.recording) { AOMSidebarValue(tab: tab) }
        case .clipboard:
            if engineOn { AOMLiveSidebarBadge(.clipboard) { AOMSidebarValue(tab: tab) } }
            else { AOMSidebarStatusBadge(text: "Paused").accessibilityLabel("History paused with AOM") }
        case .audio: AOMLiveSidebarBadge(.audio) { AOMSidebarValue(tab: tab) }
        case .folderRules, .textActions, .files, .focus:
            if let module = AOMModule(tab: tab), let status = AOMModuleStatusBoard.status(for: module) {
                AOMModuleSidebarBadge(status: status) { AOMSidebarValue(tab: tab) }
            }
        case .tools: AOMSidebarValue(tab: tab)
        default: EmptyView()
        }
    }

    /// The row's context menu (design-3.4.0 b.4): open, the module's own
    /// switch as a checked item, and whether Workspace shows its tile.
    @ViewBuilder
    private func rowMenu(_ tab: AOMMainTab, pinned: [AOMMainTab]) -> some View {
        Button("Open \(tab.title)") { appState.selectedMainTab = tab }
        switch tab {
        case .gestures:
            Toggle("Automation", isOn: Binding(get: { engineOn },
                                               set: { if $0 != appState.globalEnabled { appState.toggleGlobalEnabled() } }))
        case .snapping:
            Toggle("Drag to Snap", isOn: Binding(get: { snappingOn },
                                                 set: { appState.setSnappingEnabled($0) }))
                .disabled(!engineOn)
        case .clipboard:
            let store = ClipboardStore.shared
            if !store.settings.enabled {
                Button("Clipboard History Settings…") { AOMSettingsLink.open(.clipboard) }
            } else {
                Toggle(engineOn ? "Collect Clipboard History" : "History Paused with AOM", isOn: Binding(
                    get: { engineOn && store.settings.enabled && !store.paused },
                    set: { collect in
                        WorkspaceHistoryState.setCollection(collect, in: store, engineOn: appState.globalEnabled)
                    }))
                    .disabled(!WorkspaceHistoryState.current(store).allowsCollection(store.paused, engineOn: engineOn))
            }
        case .audio:
            if AppAudioMixerService.shared.isSupported {
                Toggle("App Mixing", isOn: Binding(get: { AppAudioMixerService.shared.soundEnabled },
                                                  set: { AppAudioMixerService.shared.soundEnabled = $0 }))
            }
        case .folderRules, .textActions, .files, .focus:
            if let module = AOMModule(tab: tab), let status = AOMModuleStatusBoard.status(for: module),
               status.isOn != nil, let setOn = status.setOn {
                Toggle(module.title, isOn: Binding(get: { status.isOn ?? false }, set: { setOn($0) }))
            }
        case .insights:
            // A pinned page is always in Favorites. This preference only
            // controls whether Activity stays visible after it is unpinned.
            Toggle(pinned.contains(.insights) ? "Keep in Sidebar After Unpinning" : "Keep in Sidebar",
                   isOn: $showsActivity)
        default:
            EmptyView()
        }
        if tab != .home {
            Divider()
            if !showsAllPages, !pinned.contains(tab) { Toggle("Keep Above More Pages", isOn: isFirst(tab)) }
            if let index = pinned.firstIndex(of: tab) {
                Button("Remove from Favorites") {
                    favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: false)
                }
                if index > 0 {
                    Button("Move Up") {
                        favoritesRaw = AOMSidebarFavorites.moving(favoritesRaw, expected: pinned,
                                                                 from: IndexSet(integer: index), to: index - 1)
                    }
                }
                if index < pinned.count - 1 {
                    Button("Move Down") {
                        favoritesRaw = AOMSidebarFavorites.moving(favoritesRaw, expected: pinned,
                                                                 from: IndexSet(integer: index), to: index + 2)
                    }
                }
            } else {
                Button(pinned.count >= AOMSidebarFavorites.limit ? "Favorites Full (\(AOMSidebarFavorites.limit))" : "Add to Favorites") {
                    favoritesRaw = AOMSidebarFavorites.updating(favoritesRaw, tab: tab, pinned: true)
                }
                .disabled(pinned.count >= AOMSidebarFavorites.limit)
            }
        }
    }

    private func navigationItem(_ tab: AOMMainTab, pinned: [AOMMainTab], short: Bool) -> some View {
        let shortcut = AOMSidebarRoutes.shortcuts[tab]
        let hint = shortcut.map { "\(tab.subtitle) (\($0))" } ?? tab.subtitle
        return Label {
            AOMSidebarRowTitle(title: tab.title, selected: selected == tab, shortcut: shortcut, short: short) {
                statusBadge(for: tab)
            }
        } icon: {
            // The tool's symbol in its own ink, as Finder lists places; macOS
            // 27 brought colour back to sidebar icons (N015, N019).
            // The smallest window has room for all thirteen pages only with
            // macOS's small icon: a row is its icon and the list's margins.
            // 9.4: or what the tool last held (`AOMSidebarTile`).
            AOMSidebarTile(tab: tab, size: short ? AOMIcon.row : AOMIcon.sidebarTile)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .background {
            // The minimum-size check measures the sidebar's last row (9.0: System Tools).
            if tab == AOMMainTab.displayOrder.last, AOMPreviewSection.enabled {
                AOMPreviewSection(name: "sidebar.last", facts: ["selected": selected == tab])
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
#endif
        .id(tab)
        .tag(tab)
        .aomRowPlate(selected == tab)
        .help("\(tab.title) · \(hint)")
        .accessibilityHint(Text(hint))
        .contextMenu { rowMenu(tab, pinned: pinned) }
    }
}

/// Pure: which groups of the sidebar are folded. Choosing a page of a folded
/// group opens the group, so its row can be seen, and it stays open: until
/// 9.16 it closed again behind the person at the next page chosen elsewhere.
/// Only its heading folds it, also while one of its pages is on screen.
struct AOMSidebarFolding: Equatable {
    private var folded: Set<AOMFeatureGroup>

    /// The groups' raw values, comma-separated, as they are stored.
    init(raw: String) { folded = Set(raw.split(separator: ",").compactMap { AOMFeatureGroup(rawValue: String($0)) }) }

    var raw: String { AOMFeatureGroup.allCases.filter(folded.contains).map(\.rawValue).joined(separator: ",") }

    func isOpen(_ group: AOMFeatureGroup) -> Bool { !folded.contains(group) }

    mutating func set(_ group: AOMFeatureGroup, open: Bool) {
        if open { folded.remove(group) } else { folded.insert(group) }
    }
}

/// Pure: the pages that stand in the sidebar by themselves; the others are
/// under More Pages (9.18). Every page keeps its key, and its place in the
/// View menu, the launcher and All Tools. Today is always one of them.
struct AOMSidebarFirstPages: Equatable {
    static let key = "AOMSidebarFirstPages"
    static let allKey = "AOMSidebarShowsAllPages"
    static let showsAllByDefault = true
    static let moreKey = "AOMSidebarMoreOpen"

    /// What most people open AOM's window for.
    static let usual: Set<AOMMainTab> = [.home, .capture, .clipboard, .snapping, .menuBar, .gestures, .audio]

    private var chosen: Set<AOMMainTab>

    /// The pages' raw values, comma-separated, as they are stored; empty: the usual ones.
    init(raw: String) {
        let pages = raw.split(separator: ",").compactMap { AOMMainTab(rawValue: String($0)) }
        chosen = pages.isEmpty ? Self.usual : Set(pages).union([.home])
    }

    var raw: String {
        chosen == Self.usual ? "" : AOMMainTab.displayOrder.filter(chosen.contains).map(\.rawValue).joined(separator: ",")
    }

    func contains(_ tab: AOMMainTab) -> Bool { chosen.contains(tab) }

    mutating func set(_ tab: AOMMainTab, first: Bool) {
        guard tab != .home else { return }
        if first { chosen.insert(tab) } else { chosen.remove(tab) }
    }
}

/// 9.0-d: the icon rail draws each row's glyph alone, centred.
private struct AOMSidebarRailLabels: ViewModifier {
    let rail: Bool

    func body(content: Content) -> some View {
        if rail { content.labelStyle(.iconOnly) } else { content }
    }
}

private extension View {
    /// 9.15: the search stands over the list, not on it. As a bar on the list
    /// macOS drew its scrolled-under line at rest, and the first heading stood
    /// on that line on every page.
    func aomSidebarTop<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        VStack(spacing: 0) {
            bar()
            self
        }
    }

    @ViewBuilder
    func aomSidebarBar<Bar: View>(edge: VerticalEdge, spacing: CGFloat = 0,
                                  @ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(macOS 26.0, *) {
            safeAreaBar(edge: edge, spacing: spacing, content: bar)
        } else {
            safeAreaInset(edge: edge, spacing: spacing, content: bar)
        }
    }
}

/// Decode the user's routes once for rows, context menus and the editor.
/// A favorite leaves its original section. Hiding Activity never masks an
/// active selection, nor does reordering change the View menu's shortcuts.
struct AOMSidebarRoutes {
    struct Group: Identifiable {
        let id: AOMFeatureGroup
        let tabs: [AOMMainTab]
    }

    static let launcherSymbol = "command.square"

    /// Outline resolution consults AppKit for symbol availability. System
    /// symbols don't change with the selected page, appearance or shortcuts.
    private static let symbols = Dictionary(uniqueKeysWithValues: AOMMainTab.allCases.map {
        ($0, $0.identity.outlineSymbol)
    })

    static func symbol(for tab: AOMMainTab) -> String { symbols[tab] ?? tab.identity.outlineSymbol }

    static let shortcuts: [AOMMainTab: String] = {
        var result: [AOMMainTab: String] = [:]
        for tab in AOMMainTab.allCases { result[tab] = tab.pageShortcutLabel }
        return result
    }()

    let favorites: [AOMMainTab]
    let sections: [Group]

    init(raw: String, showsActivity: Bool, selected: AOMMainTab) {
        let pinned = AOMSidebarFavorites.decode(raw)
        favorites = pinned
        sections = AOMFeatureGroup.allCases.compactMap { group in
            let tabs = group.tabs.filter {
                !pinned.contains($0) && ($0 != .insights || showsActivity || selected == .insights)
            }
            return tabs.isEmpty ? nil : Group(id: group, tabs: tabs)
        }
    }

    /// Home has two explicit routes above this list. Keep every other
    /// visible page exactly once, including favorites in their own section.
    var moduleSections: [Group] {
        sections.compactMap { section in
            let tabs = section.tabs.filter { $0 != .home }
            return tabs.isEmpty ? nil : Group(id: section.id, tabs: tabs)
        }
    }

    /// The same pages without their groups: those that come first, and the rest.
    func places(first pages: AOMSidebarFirstPages) -> (first: [AOMMainTab], more: [AOMMainTab]) {
        let all = sections.flatMap(\.tabs)
        return (all.filter(pages.contains), all.filter { !pages.contains($0) })
    }
}

private struct AOMSidebarRowTitle<Badge: View>: View {
    let title: String
    let selected: Bool
    let shortcut: String?
    /// The smallest window's row: macOS would set its text in 11 pt.
    let short: Bool
    @ViewBuilder var badge: Badge
    @State private var hovering = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            Text(title)
                .font(short ? AOMFont.body : nil)
                .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.text))
                .fontWeight(selected ? .semibold : .regular)
                .lineLimit(1)
                .frame(height: short ? AOMSize.sidebarRowShort - AOMSpace.x2 : nil)
                .layoutPriority(1)
            Spacer(minLength: 0)
            badge
            if let shortcut, selected || hovering {
                ViewThatFits(in: .horizontal) {
                    Text(shortcut)
                        .font(AOMFont.callout)
                        .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(AOMColor.textGuide))
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
                .accessibilityHidden(true)
            }
        }
        .padding(.leading, AOMSpace.x1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
