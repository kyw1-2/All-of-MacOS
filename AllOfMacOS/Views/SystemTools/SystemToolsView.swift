import AOMCore
import Combine
import SwiftUI

/// The strip and graph are the only subscribers to sensor updates. Keep the
/// same timed history when a filter hides the strip, but don't sample behind
/// search, a category, another page or a hidden window.
@MainActor
final class SystemToolsReadings: ObservableObject {
    let monitor: SystemStatusMonitor
    private var visible = false
    private(set) var running = false

    init(monitor: SystemStatusMonitor) { self.monitor = monitor }
    convenience init() { self.init(monitor: SystemStatusMonitor()) }

    func update(visible: Bool? = nil, showingStrip: Bool) {
        if let visible { self.visible = visible }
        let next = self.visible && showingStrip
        guard next != running else { return }
        running = next
        if running { monitor.start() } else { monitor.stop() }
    }
}

/// One ordered traversal of the available catalog per render. Preserve the
/// user's pin order, keep options inside their group unless searched, and
/// never advertise a missing tool solely because its ID is still pinned.
struct SystemToolsProjection {
    let pinned: [SystemToolInfo]
    let groups: [(group: SystemToolGroup, tools: [SystemToolInfo])]
    let categories: [SystemToolGroup]

    var count: Int { groups.reduce(pinned.count) { $0 + $1.tools.count } }

    init(available: [SystemToolInfo], favorites: [SystemToolID], selected: SystemToolGroup?, term: String) {
        let searching = !term.isEmpty
        // 9.16: "ekzmahem" is "다크모드" with the other input source on.
        var term = term
        if searching, !available.contains(where: { $0.matches(term) }), let other = HangulLayoutConverter.otherLayout(term) { term = other }
        let wanted = Set(favorites)
        var matches: [SystemToolID: SystemToolInfo] = [:]
        var buckets: [SystemToolGroup: [SystemToolInfo]] = [:]
        var availableGroups: Set<SystemToolGroup> = [.power]
        for info in available {
            if info.groupedInto == nil { availableGroups.insert(info.group) }
            if searching {
                guard info.matches(term) else { continue }
            } else if let selected, info.group != selected { continue }
            if wanted.contains(info.id) {
                matches[info.id] = info
            } else if searching || info.groupedInto == nil {
                buckets[info.group, default: []].append(info)
            }
        }
        // Categories describe this Mac, not just matches. Keep a selected
        // group in place if its last tool goes away while the page is open.
        categories = SystemToolGroup.allCases.filter { availableGroups.contains($0) || $0 == selected }
        pinned = favorites.compactMap { matches.removeValue(forKey: $0) }
        groups = SystemToolGroup.allCases.compactMap { group in
            if let tools = buckets[group] { return (group, tools) }
            // Hardware and sensor cards still belong here if every power
            // tool has moved to Favorites.
            if group == .power && !searching && (selected == nil || selected == .power) { return (group, []) }
            return nil
        }
    }
}

/// The landing page is a navigation surface, not every tool expanded.
enum SystemToolsLandingMode: Equatable {
    case overview, catalog, category, part, search

    static func resolve(searching: Bool, category: SystemToolGroup?, part: AOMMacPart?, fullCatalog: Bool) -> Self {
        if searching { return .search }
        if category != nil { return .category }
        if part != nil { return .part }
        return fullCatalog ? .catalog : .overview
    }
}

/// The System Tools page: the Mac drawn with a figure on each part (9.4; a
/// click shows that part's tools), Favorites, then focused
/// sections (Quick Toggles, Display, Power & Session, Apps, Storage, Network,
/// Homebrew when installed, Fix It) and a Settings-style Tweaks list. Toggles
/// show live state, commands are compact buttons, and tools that open a sheet
/// show an ellipsis. Results are toasts and the header's last-result line.
struct SystemToolsView: View {
    @StateObject private var model = SystemToolsModel()
    @StateObject private var readings = SystemToolsReadings()
    @State private var query = ""
    @State private var selectedGroup: SystemToolGroup?
    @State private var showsFullCatalog = false
    /// 9.4: the part of the Mac whose tools are shown.
    @State private var part: AOMMacPart?
    /// 7.68 (redesign P2): the processor, memory and disk chart opens under
    /// the one-line summary on request; the page starts on the toggles.
    @AppStorage("AOMSystemToolsShowsChart") private var showsChart = false
    // The category content is replaced by search, filters and setup routes.
    // Keep unsent edits in the page, never in preferences or hardware.
    @StateObject private var displaySession = DisplayWorkspaceSession(preview: PresetManager.isUIPreview)
    @State private var setupVisit = 0
    /// 7.40.2: Edit › Find… (⌘F) focuses the search through this.
    @State private var findRequest = false
    /// Read in actions, not observed: a page change never re-renders this view.
    @Environment(\.aomPageActivity) private var pageActivity

    /// Four side by side in the usual window.
    private static let moduleMinimum: CGFloat = 222
    /// 7.53.8 (A50): one normalized query decides searching, the cards and
    /// the category list — spaces or a line break alone are not a search.
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searching: Bool { !term.isEmpty }
    /// 7.53.8 (A49): the battery and sensor cards belong to Battery & Power,
    /// not to whichever of its tools are left after favorites are pinned.
    private var showsDeviceCare: Bool { !searching && (selectedGroup == nil || selectedGroup == .power) }
    private var landingMode: SystemToolsLandingMode {
        .resolve(searching: searching, category: selectedGroup, part: part, fullCatalog: showsFullCatalog)
    }
    private var showsMac: Bool { !searching && selectedGroup == nil }

    // These tile readings come from CGMainDisplayID(), independently of
    // the inspected screen or its unsent brightness draft.
    private func displayScope(for tools: [SystemToolInfo]) -> String? {
        guard selectedGroup == .display, !searching,
              tools.contains(where: { $0.id == .resolution || $0.id == .brightness }) else { return nil }
        return PresetManager.isUIPreview
            ? "Readings are from the Mac’s main display, not the sample."
            : "Brightness and resolution show the main display’s values."
    }

    var body: some View {
        AOMPage {
            let projection = SystemToolsProjection(available: SystemToolCatalog.available, favorites: model.favorites,
                                                   selected: selectedGroup, term: term)
            if !showsMac {
                // A result reports the previous action, never replaces navigation.
                AOMPageHeader(searching ? "Search Results" : selectedGroup?.name ?? "This Mac",
                              subtitle: searching ? nil : "macOS \(SystemInfo.versionText(ProcessInfo.processInfo.operatingSystemVersion)), \(SystemToolCatalog.available.count) tools",
                              status: searching ? AOMStatus(projection.count == 1 ? "1 tool" : "\(projection.count) tools", tone: .neutral) : nil,
                              help: "A switch turns something on or off. ▶ runs at once. › opens a window first, where nothing has happened yet. Search looks through all categories; a star keeps a tool at the top.") {
                    Button { AOMSetupRoute.stats.open() } label: {
                        Label("Menu Bar Stats", systemImage: "cpu")
                    }
                    .help("Show CPU, memory or network speed beside the AOM icon")
                }
            }
            if let result = model.lastResult {
                lastResultStrip(result)
            }
            if showsMac {
                SystemHealthCard(monitor: readings.monitor, chosen: part, showsChart: $showsChart,
                                 choose: { part = part == $0 ? nil : $0 }, resolve: resolveHealth)
                if showsChart { chart }
            }
            // 9.12: the categories are filters over the tools. As a list beside
            // them they were a second sidebar, and took a fifth of the width.
            if landingMode != .overview { categoryBar(projection.categories) }
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) { tools(projection) }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(setupVisit)
        .aomPage("System Tools")
        .aomKeepsPage(.tools, searching: query)
        .onReceive(AOMToolsDestination.shared.$pending.compactMap { $0 }.receive(on: DispatchQueue.main)) { _ in
            guard let request = AOMToolsDestination.shared.take() else { return }
            query = ""
            part = request.part
            showsFullCatalog = false
            selectedGroup = request.route == .displays ? .display : nil
            setupVisit += 1
        }
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findRequest = true })
        .aomPageToolbar {
            AOMToolbarSearchItem(text: $query, prompt: "Search System Tools", focusRequest: $findRequest)
        }
        .aomSheet(isPresented: $model.showFreeUpSpace, onDismiss: { model.leftFreeUpSpace() }) {
            FreeUpSpaceSheet(model: model)
        }
        .aomSheet(item: Binding(get: { model.reviewIsInPlace ? nil : model.cleanupReview },
                                set: { model.cleanupReview = $0 })) { review in
            CleanupReviewSheet(review: review, onTrash: { model.trashSelected($0) }, onCancel: { model.cleanupReview = nil })
        }
        .aomSheet(item: $model.processReview) { review in
            ProcessReviewSheet(review: review, onQuit: { model.quitProcess($0) },
                               onSort: { model.resortActivity($0) }, onClose: { model.processReview = nil })
                // 9.3.1: whether a process quit was said behind the sheet only.
                .aomToast(model.toasts)
        }
        .aomSheet(isPresented: $model.showStartupDisk) {
            StartupDiskSheet(model: model)
        }
        .aomSheet(isPresented: $model.showNetworkInfo) {
            NetworkInfoSheet(model: model)
        }
        // Survey 13-1: each sheet follows its own model and each switch its own
        // service, in a host of its own. Observed here, a backup's progress
        // redrew the whole page ten times a second.
        .modifier(HomebrewSheetHost(refresh: { model.refreshStates() }, changed: refreshIfActive))
        .modifier(VPNSheetHost(refresh: { model.refreshStates() }, changed: refreshIfActive))
        .modifier(BackupSheetHost())
        .modifier(HotspotSheetHost())
        .modifier(AwakeServicesWatch(changed: refreshIfActive))
        .aomToast(model.toasts)
        // Which tools exist is checked again at most every 30 s of selections.
        .aomPageLifecycle(minimumInterval: 30, onActivate: { SystemToolAvailability.shared.invalidate() })
        // aom://open-free-up-space opens the Free Up Space sheet.
        .onReceive(SystemToolsRequests.shared.$pendingFreeUpSpace.filter { $0 }.receive(on: DispatchQueue.main)) { _ in
            if SystemToolsRequests.shared.takeFreeUpSpace() { model.selectCleanup(.folderSizes); model.showFreeUpSpace = true }
        }
        // 8.17 (U06): the Trash watcher's Review… opens the leftovers review here.
        .onReceive(SystemToolsRequests.shared.$pendingTrashedApp.compactMap { $0 }.receive(on: DispatchQueue.main)) { _ in
            if let offer = SystemToolsRequests.shared.takeTrashedApp() { model.reviewTrashedApp(offer) }
        }
        .onAppear {
            if PresetManager.isUIPreview {
                if ProcessInfo.processInfo.arguments.contains("--aom-preview-displays") {
                    selectedGroup = .display
                }
                if let shown = AOMMacPart.allCases.first(where: { ProcessInfo.processInfo.arguments.contains("--aom-preview-mac-\($0.rawValue)") }) {
                    part = shown
                }
                if ProcessInfo.processInfo.arguments.contains("--aom-preview-homebrew") {
                    HomebrewModel.shared.loadPreviewSample()
                    HomebrewModel.shared.isPresented = true
                }
                if ProcessInfo.processInfo.arguments.contains("--aom-preview-vpn") {
                    VPNModel.shared.loadPreviewSample()
                    VPNModel.shared.isPresented = true
                }
            }
        }
        // Refreshed and polled while the page is selected and on screen.
        .aomOnPageVisibilityChange { visible in
            readings.update(visible: visible, showingStrip: showsMac)
            if visible { model.appear() } else { model.disappear() }
        }
        .onChange(of: showsMac) { _, now in readings.update(showingStrip: now) }
        // 9.3.1: with the chart folded, as it is at first, the head of the
        // page was drawn again every two seconds for a line nobody saw.
        // The readings are kept all the same: the chart opens with its minute.
        .onChange(of: showsChart, initial: true) { _, shown in readings.monitor.showsChart = shown }
        .onDisappear { readings.update(visible: false, showingStrip: false) }
    }

    private func refreshIfActive() {
        if pageActivity.isActive { model.refreshStates() }
    }

    /// Each finding of the health score goes to the tool that settles it.
    private func resolveHealth(_ area: AOMMacHealth.Area) {
        switch area {
        case .storage: model.selectCleanup(.folderSizes); model.showFreeUpSpace = true
        case .memory: model.showActivity(.memory)
        case .heat: model.showActivity(.cpu)
        case .battery: part = .battery
        // macOS's own question; nothing quits before it is answered.
        case .uptime: PaletteSystemCommand.all.first { $0.id == "system.restart" }?.run()
        }
    }

    @ViewBuilder private func tools(_ projection: SystemToolsProjection) -> some View {
        if landingMode == .part, let part {
            tools(of: part)
        } else if landingMode == .overview {
            overview(projection)
        } else {
            allTools(projection)
        }
    }

    /// One part of the Mac: what it has besides tiles, then its tools.
    @ViewBuilder private func tools(of part: AOMMacPart) -> some View {
        let tools = part.tools(in: SystemToolCatalog.available), switches = tools.filter { $0.group == .toggles }
        AOMSectionTitle(part.title) {
            HStack(spacing: AOMSpace.x2) {
                if part == .disk { Button("Startup Disk…") { model.showStartupDisk = true } }
                Button("Back to Overview") { self.part = nil; showsFullCatalog = false }
            }
            .buttonStyle(AOMSoftButtonStyle())
        }
        switch part {
        case .display:
            DisplayWorkspace(session: displaySession)
            MonitorSections()
        case .heat:
            if AOMMacHeat.now(.shared).rpm != nil { FanCurveCard() }
            SensorsView()
        case .battery:
            HardwareCareCard()
            CableCard()
            LidAwakeSection()
        case .disk: DiskHealthCard(compactDetails: true)
        case .cpu, .memory, .network: EmptyView()
        }
        if !switches.isEmpty { toggleGrid(switches) }
        grid(tools.filter { $0.group != .toggles })
    }

    @ViewBuilder private func allTools(_ projection: SystemToolsProjection) -> some View {
        if !searching && selectedGroup == .display {
            DisplayWorkspace(session: displaySession)
            MonitorSections()
        }
        let pinned = projection.pinned
        let shown = projection.groups
        if !pinned.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                AOMSectionTitle("Favorites", detail: displayScope(for: pinned))
                grid(pinned)
            }
        }
        if shown.isEmpty && pinned.isEmpty {
            AOMInlineEmpty(symbol: "magnifyingglass", message: searching ? "No matching tools." : "No tools in this category.",
                           actionTitle: "Show All Tools") { query = ""; selectedGroup = nil; part = nil; showsFullCatalog = true }
        } else {
            ForEach(shown, id: \.group) { section($0) }
        }
    }

    /// A purposeful starting point: one's own tools, direct system switches,
    /// then a named list of destinations. Every tool remains in the catalog
    /// and every search crosses categories, including grouped commands.
    private func overview(_ projection: SystemToolsProjection) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            if !projection.pinned.isEmpty {
                AOMSectionTitle("Favorites", detail: "\(projection.pinned.count)")
                grid(projection.pinned)
            }
            if let toggles = projection.groups.first(where: { $0.group == .toggles }), !toggles.tools.isEmpty {
                VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                    AOMSectionTitle("Quick Toggles")
                    toggleList(Self.frequentFirst(toggles.tools))
                }
            }
            // The catalog is a place to go: plain names with how many tools
            // each holds, so the switches above keep the weight.
            VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                AOMSectionTitle("Browse Tools") {
                    Button("All Tools") { openCatalog() }
                        .buttonStyle(AOMSoftButtonStyle())
                        .accessibilityLabel("Browse all System Tools")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.moduleMinimum), spacing: AOMSpace.x4, alignment: .leading)],
                          alignment: .leading, spacing: 0) {
                    ForEach(projection.categories.filter { $0 != .toggles }) { group in
                        categoryRow(group, count: (projection.groups.first { $0.group == group }?.tools.count ?? 0)
                                        + projection.pinned.filter { $0.group == group }.count)
                    }
                }
            }
        }
    }

    /// The switches most people reach for stand first; the rest keep the
    /// catalog's order.
    static func frequentFirst(_ tools: [SystemToolInfo]) -> [SystemToolInfo] {
        let frequent: [SystemToolID] = [.darkMode, .keepAwake, .wifi, .bluetooth]
        return frequent.compactMap { id in tools.first { $0.id == id } } + tools.filter { !frequent.contains($0.id) }
    }

    private func categoryRow(_ group: SystemToolGroup, count: Int) -> some View {
        Button { openCategory(group) } label: {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: group.symbol)
                    .font(AOMFont.body.weight(.medium))
                    .foregroundStyle(AOMColor.textSecondary)
                    .frame(width: AOMIcon.row)
                    .accessibilityHidden(true)
                Text(group.name).aomText(AOMFont.body, AOMColor.text).lineLimit(1)
                Spacer(minLength: AOMSpace.x1)
                if count > 0 { Text("\(count)").aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide) }
                Image(systemName: "chevron.right").aomText(AOMFont.caption.weight(.semibold), AOMColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .padding(.horizontal, -AOMSpace.x2)
        .accessibilityLabel(count == 1 ? "\(group.name), 1 tool" : "\(group.name), \(count) tools")
    }

    private func openCatalog() {
        query = ""
        selectedGroup = nil
        part = nil
        showsFullCatalog = true
    }

    private func openCategory(_ group: SystemToolGroup) {
        query = ""
        selectedGroup = group
        part = nil
        showsFullCatalog = false
    }

    private func section(_ entry: (group: SystemToolGroup, tools: [SystemToolInfo])) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle(entry.group == .display ? "Display Tools" : entry.group.name,
                            detail: displayScope(for: entry.tools))
            // 6.11: the battery card heads Battery & Power.
            if entry.group == .power && showsDeviceCare {
                HardwareCareCard()
                CableCard()
                LidAwakeSection()
                SensorsView(openCurve: { query = ""; selectedGroup = nil; part = .heat })
            }
            if entry.tools.isEmpty { EmptyView() }
            else if entry.group == .toggles { toggleGrid(entry.tools) }
            else if entry.group == .tweaks { tweaksCard(entry.tools) }
            else { grid(entry.tools) }
        }
        .accessibilityElement(children: .contain)
    }

    /// The processor's last minute, the memory or the startup disk (the 7.36
    /// instrument), on request.
    private var chart: some View {
        SystemMetricPanel(monitor: readings.monitor, scanning: model.running.contains(.activity)) { metric in
            switch metric {
            case .cpu: model.showActivity(.cpu)
            case .memory: model.showActivity(.memory)
            case .disk: model.showStartupDisk = true
            }
        }
        .transition(.opacity)
    }

    /// The categories by name, on one line in the usual window. A search looks
    /// through all of them and none is marked while it does.
    private func categoryBar(_ categories: [SystemToolGroup]) -> some View {
        let items = [AOMScopeItem(id: "overview", title: "Overview"),
                     AOMScopeItem(id: "all", title: "All Tools")] +
            categories.map { AOMScopeItem(id: $0.rawValue, title: $0.name) }
        let chosen = searching || landingMode == .part ? "" :
            selectedGroup?.rawValue ?? (showsFullCatalog ? "all" : "overview")
        return AOMScopeBar(items: items, selection: Binding(get: { chosen }, set: { id in
            if id == "all" {
                openCatalog()
            } else if id == "overview" {
                query = ""; selectedGroup = nil; part = nil; showsFullCatalog = false
            } else if let group = SystemToolGroup(rawValue: id) {
                openCategory(group)
            }
        }), accessibilityLabel: "Category", wrapsLabels: true)
    }

    private func lastResultStrip(_ result: SystemToolsModel.ToolResult) -> some View {
        let info = SystemToolCatalog.info(result.tool)
        return HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(result.succeeded ? AOMColor.success : AOMColor.warningText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("\(info.title) · \(AOMRelativeTime.string(result.date))").font(AOMFont.callout.weight(.medium))
                Text(result.message).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = SystemToolUndoNote.note(result.tool, kind: info.kind) {
                    Text(note).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: AOMSpace.x2)
            Button(result.succeeded ? "Run Again" : "Try Again") {
                guard result.canRepeat(current: model.lastResult, running: model.running), info.isAvailable else { return }
                model.run(result.tool)
            }
            .controlSize(.small)
            .disabled(model.running.contains(result.tool) || !info.isAvailable)
            .accessibilityLabel(result.succeeded ? "Run \(info.title) again" : "Try \(info.title) again")
            AOMIconButton("xmark", label: "Dismiss result for \(info.title)") {
                if model.lastResult == result { model.lastResult = nil }
            }
        }
        .padding(AOMSpace.x3)
        .aomCard(padding: 0)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Pieces

    /// 7.46: each tool is an object of its own (a tile with its live reading
    /// and one action), not a row inside one card.
    private func grid(_ tools: [SystemToolInfo]) -> some View {
        AOMModuleGrid(minimum: Self.moduleMinimum) {
            ForEach(tools) { info in
                if info.group == .toggles {
                    SystemToggleTile(info: info, state: model.states[info.id], isRunning: model.running.contains(info.id),
                                     isFavorite: model.isFavorite(info.id), run: { model.run(info.id) },
                                     toggleFavorite: { model.toggleFavorite(info.id) })
                } else {
                    SystemToolTile(info: info, state: model.states[info.id], isRunning: model.running.contains(info.id),
                                   isFavorite: model.isFavorite(info.id), run: { model.run(info.id) },
                                   toggleFavorite: { model.toggleFavorite(info.id) },
                                   dropApp: info.id == .uninstall ? { model.reviewUninstall($0) } : nil)
                }
            }
        }
    }

    private func toggleGrid(_ tools: [SystemToolInfo]) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            // 9.16: wider than the others, for the switch beside the name.
            AOMModuleGrid {
                ForEach(tools) { info in
                    SystemToggleTile(info: info, state: model.states[info.id], isRunning: model.running.contains(info.id),
                                     isFavorite: model.isFavorite(info.id), run: { model.run(info.id) },
                                     toggleFavorite: { model.toggleFavorite(info.id) })
                }
            }
            toggleFailures(tools)
        }
    }

    /// The overview's switches: one list in two columns, each with its own
    /// switch, in place of a capsule for every setting.
    private func toggleList(_ tools: [SystemToolInfo]) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: AOMSize.switchRow), spacing: AOMSpace.x4, alignment: .leading)],
                      alignment: .leading, spacing: 0) {
                ForEach(tools) { info in
                    SystemToggleRow(info: info, state: model.states[info.id], isRunning: model.running.contains(info.id),
                                    isFavorite: model.isFavorite(info.id), run: { model.run(info.id) },
                                    toggleFavorite: { model.toggleFavorite(info.id) })
                }
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x2)
            .aomCardBackground()
            toggleFailures(tools)
        }
    }

    private func toggleFailures(_ tools: [SystemToolInfo]) -> some View {
        ForEach(tools.filter { model.rowFailures[$0.id] != nil }) { info in
            HStack {
                Text("\(info.title): \(model.rowFailures[info.id] ?? "")").aomText(AOMFont.callout, AOMColor.warningText)
                Spacer()
                Button("Read Again") { model.reread(info.id) }.controlSize(.small)
            }
            .padding(.horizontal, AOMSpace.x3)
        }
    }

    /// Tweaks read as Settings rows: a switch, and the value beside pickers.
    private func tweaksCard(_ tools: [SystemToolInfo]) -> some View {
        AOMSection {
            ForEach(tools) { info in
                AOMSettingRow(info.title, showsDivider: info.id != tools.first?.id) {
                    HStack(spacing: AOMSpace.x2) {
                        if let state = model.states[info.id], info.kind == .toggle || info.kind == .sheet {
                            SystemToolValue(state: state)
                        }
                        switch info.kind {
                        case .sheet:
                            Button("Change…") { model.run(info.id) }
                        case .command:
                            Button("Run Now") { model.run(info.id) }
                        case .toggle:
                            if SystemToggleTile.exposesToggle(info.id, state: model.states[info.id]) {
                                Toggle(info.title, isOn: Binding(get: { model.states[info.id]?.tone == .success },
                                                                set: { _ in model.run(info.id) }))
                                    .labelsHidden()
                            } else {
                                if model.states[info.id] == nil {
                                    Text("Status unavailable").aomText(AOMFont.callout, AOMColor.textGuide)
                                }
                                Button("Read Again") { model.reread(info.id) }
                                Button("Toggle") { model.run(info.id) }
                            }
                        }
                    }
                }
                .help(info.help)
            }
        }
    }
}

extension SystemToolsModel.ToolResult {
    /// The strip can remain focused while a new action finishes. Do not
    /// replay the result it replaced or initiate a second in-flight request.
    func canRepeat(current: Self?, running: Set<SystemToolID>) -> Bool {
        self == current && !running.contains(tool)
    }
}

/// D29: whether a tool's last run can be taken back, said under its result.
enum SystemToolUndoNote {
    static let trashRecovery = "Finder’s Trash can put the items back while they are still there."

    static func note(_ id: SystemToolID, kind: SystemToolKind) -> String? {
        switch id {
        // Free Up Space empties the Trash and clears caches (both confirmed
        // first); what it moves to the Trash can still be put back.
        case .freeUpSpace: return "Items moved to the Trash can be put back; an emptied Trash or cleared caches can't."
        case .resetSavedState, .uninstall: return trashRecovery
        case .activity, .killApps, .relaunchApp: return "Quitting can't be undone. Reopening an app won't recover unsaved work."
        case .launchServices, .spotlight, .repair: return "The previous index can't be restored by AOM."
        default: break
        }
        switch kind {
        case .toggle: return "Run it again to switch it back."
        case .sheet, .command: return nil
        }
    }
}

// MARK: - What the page follows, one host each

private struct HomebrewSheetHost: ViewModifier {
    @ObservedObject private var model = HomebrewModel.shared
    let refresh: @MainActor () -> Void
    let changed: @MainActor () -> Void

    init(refresh: @escaping @MainActor () -> Void, changed: @escaping @MainActor () -> Void) {
        self.refresh = refresh
        self.changed = changed
    }

    func body(content: Content) -> some View {
        content
            .aomSheet(isPresented: $model.isPresented, onDismiss: refresh) { HomebrewSheet(model: model) }
            .onChange(of: model.outdated) { _, _ in changed() }
    }
}

private struct VPNSheetHost: ViewModifier {
    @ObservedObject private var model = VPNModel.shared
    let refresh: @MainActor () -> Void
    let changed: @MainActor () -> Void

    init(refresh: @escaping @MainActor () -> Void, changed: @escaping @MainActor () -> Void) {
        self.refresh = refresh
        self.changed = changed
    }

    func body(content: Content) -> some View {
        content
            .aomSheet(isPresented: $model.isPresented, onDismiss: refresh) { VPNSheet(model: model) }
            .onChange(of: model.lastServices) { _, _ in changed() }
    }
}

private struct BackupSheetHost: ViewModifier {
    @ObservedObject private var model = BackupModel.shared

    func body(content: Content) -> some View {
        content.aomSheet(isPresented: $model.isPresented) { BackupSheet(model: model) }
    }
}

private struct HotspotSheetHost: ViewModifier {
    @ObservedObject private var model = HotspotSaver.shared

    func body(content: Content) -> some View {
        content.aomSheet(isPresented: $model.isPresented) { HotspotSaverSheet(model: model) }
    }
}

/// Keep Awake and the sleep timer also change from menus and timers. A hidden
/// page catches up when it is selected (`SystemToolsModel.appear`).
private struct AwakeServicesWatch: ViewModifier {
    @ObservedObject private var keepAwake = KeepAwakeService.shared
    @ObservedObject private var sleepTimer = SleepTimerService.shared
    @ObservedObject private var appAwake = AppAwakeService.shared
    let changed: @MainActor () -> Void

    init(changed: @escaping @MainActor () -> Void) { self.changed = changed }

    func body(content: Content) -> some View {
        content
            .onChange(of: keepAwake.current) { _, _ in changed() }
            .onChange(of: sleepTimer.firesAt) { _, _ in changed() }
            .onChange(of: appAwake.appName) { _, _ in changed() }
    }
}


private extension SystemToolGroup {
    var overviewDetail: String {
        switch self {
        case .toggles: "Common system switches"
        case .display: "Displays, brightness and arrangement"
        case .power: "Charging, sleep, fans and battery controls"
        case .apps: "Activity, app management and login items"
        case .storage: "Find files, disks, cleanup and backups"
        case .network: "Connections, network checks and VPN"
        case .homebrew: "Installed packages and services"
        case .fixIt: "Restart or repair system components"
        case .tweaks: "Finder, Dock and screenshot preferences"
        }
    }
}
