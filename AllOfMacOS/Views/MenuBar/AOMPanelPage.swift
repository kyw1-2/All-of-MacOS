import AOMCore
import AppKit
import SwiftUI

/// 9.0: one panel, three pages. Now — a quick-entry field that has focus when
/// the panel opens, the next three things over the day, four ways to start
/// something, and the month if you turned it on. System — how the Mac is
/// doing, read every 2 s only while the page shows. Tools — a grid of tiles a
/// person resizes and reorders. Each page can have its own menu bar icon.
/// Second pass: the pages have names instead of three glyphs, nothing is cut
/// off, and the tiles are Control Center's.
struct AOMPanelPagesView: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    @State var page: AOMPanelPage
    /// The person's own quick commands, made only for Tools.
    let quickActions: () -> [AOMPanelQuickAction]
    /// Live sessions (recording, Keep Awake, muted mic) with their Stop.
    let sessions: [AOMPanelSession]

    var body: some View {
        AOMPanelColumn(limit: heightLimit) {
            pages
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    ForEach(sessions) { session in AOMPanelSessionRow(session: session) }
                    AOMPanelJobs(resized: actions.resized)
                    switch page {
                    case .now: AOMNowPage(model: model, actions: actions) { page = .system }
                    case .system: AOMSystemPage(actions: actions)
                    case .tools:
                        AOMToolsPage(model: model, actions: actions, commands: quickActions, sessionIDs: Set(sessions.map(\.id)))
                    }
                }
                // 9.15: room inside the clip for what stands over a tile's
                // corner; taken back outside, so nothing moves.
                .padding(AOMSpace.x2)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(-AOMSpace.x2)
            footer
        }
        .padding(AOMSpace.x3)
        .frame(width: AOMSize.menuPanelWidth, alignment: .topLeading)
        .onChange(of: page) { _, _ in
            AOMStatusPanelController.shared.page = nil
            actions.resized()
        }
        // The tile of the agents' limits opens their list, which is on Now.
        .onReceive(NotificationCenter.default.publisher(for: AOMAgentUsageList.wished)) { _ in page = .now }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("menu.page", ["page": page.rawValue])
#endif
    }

    /// The room under the icon on its display, less the panel's own margins.
    private var heightLimit: CGFloat {
        PresetManager.isUIPreview ? .infinity : AOMStatusPanelController.shared.heightLimit - AOMSpace.x3 * 2
    }

    private var pages: some View {
        HStack(spacing: AOMSpace.x2) {
            AOMSegmented("Panel page", selection: $page, AOMPanelPage.allCases) { Text($0.title).tag($0) }
                .labelsHidden()
                .controlSize(.large)
            Spacer(minLength: 0)
            Button {
                actions.close()
                actions.openWindow()
            } label: {
                Label("Open AOM", systemImage: "macwindow")
                    .labelStyle(.titleAndIcon)
                    .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                    .padding(.horizontal, AOMSpace.x3)
                    .frame(minHeight: AOMSize.rowSingle)
                    .background(AOMMenuBarPanelStyle.controlFill, in: Capsule())
                    .contentShape(Capsule())
            }
            // The look of the round buttons at the panel's foot.
            .buttonStyle(AOMPanelPressStyle())
            .accessibilityLabel("Open All of MacOS")
            .help("Open All of MacOS")
        }
    }

    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            Toggle(isOn: Binding(get: { model.engineOn }, set: { _ in model.toggleEngine() })) {
                Text(model.engineOn ? "AOM is on" : "Paused").aomText(AOMFont.body.weight(.medium), AOMColor.text)
            }
            .toggleStyle(.switch).controlSize(.small).fixedSize()
            .accessibilityLabel("AOM automation engine")
            .help(model.engineOn ? "Pause gestures, shortcuts and automations" : "Resume AOM")
            Spacer(minLength: 0)
            button("gearshape", "Settings") { actions.close(); actions.openSettings() }
            button("ellipsis", "All Commands", actions.showAllCommands)
        }
    }

    private func button(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .aomText(AOMFont.body.weight(.medium), AOMColor.text)
                .frame(width: AOMSize.rowSingle, height: AOMSize.rowSingle)
                .background(AOMMenuBarPanelStyle.controlFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(AOMPanelPressStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

/// A session that runs now, with its Stop: the panel's top rows.
private struct AOMPanelSessionRow: View {
    let session: AOMPanelSession

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            AOMIconTile(session.symbol, tint: session.tint, size: AOMIcon.launcherTile)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title).aomText(AOMFont.headline, AOMColor.text)
                if let live = session.live {
                    TimelineView(.periodic(from: .now, by: 1)) { detail(live($0.date)) }
                } else {
                    detail(session.detail)
                }
            }
            Spacer(minLength: 0)
            Button(session.stopLabel, action: session.onStop)
        }
        .padding(AOMSpace.x2 + AOMSpace.x0_5)
        .aomPanelTile()
    }

    private func detail(_ text: String) -> some View {
        Text(text).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).lineLimit(1)
    }
}

// MARK: - Now

/// The field the panel opens with. 9.2 (re-review 04-19): it keeps its own
/// text; each letter worked out the day's board and ribbon again.
struct AOMPanelEntryField: View {
    let submit: (String) -> Void
    @State private var entry = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "magnifyingglass").foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
            TextField("Search or type a command", text: $entry)
                .textFieldStyle(.plain)
                .font(AOMFont.entry)
                .focused($isFocused)
                .onSubmit {
                    let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                    entry = ""
                    submit(text)
                }
                .accessibilityLabel("Quick entry")
                .help("Try timer 10, focus 90 or capture")
            if entry.isEmpty {
                Image(systemName: "return")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .accessibilityHidden(true)
            } else {
                AOMIconButton("xmark.circle.fill", label: "Clear command") {
                    entry = ""
                    isFocused = true
                }
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: AOMMenuBarPanelStyle.fieldHeight)
        .aomPanelTile(radius: AOMMenuBarPanelStyle.fieldHeight / 2)
        .onAppear {
            guard Self.takesFocus(opening: AOMStatusPanelController.shared.page != nil, byKey: NSApp.currentEvent?.type == .keyDown) else { return }
            DispatchQueue.main.async { isFocused = true }
        }
    }

    /// Pure: whether the field takes the keys as it comes. 9.18 (AOM-UX-04):
    /// not from someone who goes through the pages with the arrow keys; the
    /// field took the next arrow from the page switch.
    static func takesFocus(opening: Bool, byKey: Bool) -> Bool { opening || !byKey }
}

struct AOMNowPage: View {
    let model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    let showSystem: () -> Void
    @ObservedObject private var source = AOMTodaySource.shared
    @ObservedObject private var weather = MenuBarWeather.shared
    @AppStorage(PanelCalendar.enabledKey) private var showsMonth = false
    @State private var focusRevision = 0

    var body: some View {
        let now = Date()
        let day = source.board(now: now)
        let board = AOMTodayBoard.shown(isFreeSample ? [] : day.filter { $0.status != .past }, limit: AOMTodayBoard.panelLimit)
        let sky = AOMSkyNow(weather, at: now, hour: source.nowHour(now))
        // 9.6.1: a day with nothing to come shows its hours' weather there.
        let showsHours = board.rows.isEmpty && sky.ahead(weather.city, at: now).count > 1
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMPanelEntryField(submit: actions.openLauncher)
            // The forecast and the agenda share one surface and one leading edge.
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if sky.reading != nil {
                    skyTile(sky, at: now, alwaysOpen: showsHours)
                        .padding(.vertical, AOMSpace.x1)
                    if !showsHours { AOMDivider().padding(.horizontal, AOMSpace.x2) }
                }
                if board.rows.isEmpty && !showsHours {
                    HStack(spacing: AOMSpace.x2) {
                        Text(AOMTodayBoard.nothingLeft(day)).aomText(AOMFont.body, AOMColor.textGuide)
                        if weather.showsInToday, weather.city == nil {
                            Button("Add Weather…") {
                                actions.close()
                                DispatchQueue.main.async { MenuBarWeather.openCityPicker() }
                            }
                            .help("Choose a city. Only its name and place are sent, to Open-Meteo.")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
                } else {
                    ForEach(board.rows) { item in AOMBoardRow(item: item, now: now, compact: true, open: { open(item) }, actions: source.actions(of: item)) }
                }
                let blocks = source.ribbon(now: now)
                if !blocks.isEmpty {
                    // Its hours begin where the rows' times do.
                    AOMDayRibbonView(blocks: blocks, nowHour: source.nowHour(now))
                        .padding(.horizontal, AOMSpace.x2)
                }
            }
            .padding(AOMSpace.x2)
            .aomPanelTile()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(showsHours ? "Hourly Forecast" : board.rows.isEmpty ? AOMTodayBoard.nothingLeft(day) : "Next")
            // The rain row and the ribbon can change height without a change in event count.
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in actions.resized() }
            AOMAgentUsageCard(close: actions.close, resized: actions.resized)
            AOMGlanceLine(showSystem: showSystem, close: actions.close)
            HStack(spacing: AOMSpace.x2) {
                focusButton
                start("viewfinder", "Capture", after: AOMMenuBarPanelStyle.captureDelay) { CaptureCoordinator.shared.captureArea() }
                start("doc.on.clipboard", "Clipboard", after: AOMMenuBarPanelStyle.panelDelay) { ClipboardPanelController.shared.toggle() }
                start("timer", "Timer", after: AOMMenuBarPanelStyle.panelDelay) { actions.openLauncher("timer ") }
            }
            .aomPanelTile()
            AOMPanelClipsCard(model: model, actions: actions)
            if showsMonth {
                PanelCalendarCard(resized: actions.resized) { open(.home) }
            }
        }
        .onAppear {
            source.refresh()
            if PresetManager.isUIPreview { weather.loadSample() } else { weather.refreshForToday() }
        }
    }

    private func skyTile(_ sky: AOMSkyNow, at now: Date, alwaysOpen: Bool = false) -> some View {
        AOMSkyTile(moment: sky, now: now, alwaysOpen: alwaysOpen) { open(.home) }
    }

    /// The sample day always has something in it.
    private var isFreeSample: Bool {
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-free-day")
        #else
        false
        #endif
    }

    /// 9.5.9: starts a session only where there is none. It ended the one that
    /// ran, a locked one too. What a press does is looked up again as it comes.
    private var focusButton: some View {
        let focus = FocusSession.shared
        let title = Self.focusTitle(isRunning: focus.run != nil, awaitsNextRound: focus.awaitsNextRound)
        return start(focus.run == nil ? "moon" : "moon.fill", title,
                     spoken: focus.run == nil ? "Start Focus, \(FocusSession.plan.focusMinutes) minutes" : title) {
            if focus.run == nil { focus.startPlan() } else if focus.awaitsNextRound { focus.startNextRound() } else { open(.focus) }
        }
        .id(focusRevision)
        .onReceive(NotificationCenter.default.publisher(for: FocusSession.didChange)) { _ in focusRevision += 1 }
    }

    static func focusTitle(isRunning: Bool, awaitsNextRound: Bool) -> String {
        !isRunning ? "Focus" : awaitsNextRound ? "Next Round" : "View Focus"
    }

    /// A way to start something: its symbol over its whole name.
    private func start(_ symbol: String, _ title: String, after delay: TimeInterval = 0, spoken: String? = nil,
                       _ run: @escaping () -> Void) -> some View {
        Button {
            actions.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run)
        } label: {
            VStack(spacing: AOMSpace.x1) {
                Image(systemName: symbol).aomText(AOMFont.section, AOMColor.text)
                    .accessibilityHidden(true)
                Text(title).aomText(AOMFont.callout.weight(.medium), AOMColor.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: AOMSize.actionRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .accessibilityLabel(spoken ?? title)
        .help(spoken ?? title)
    }

    private func open(_ page: AOMMainTab) {
        actions.close()
        DispatchQueue.main.async { AppDelegate.current?.showMainWindow(on: page) }
    }

    private func open(_ item: AOMBoardItem) {
        guard let run = source.opener(of: item, openPage: { AppDelegate.current?.showMainWindow(on: $0) }) else { return open(.home) }
        actions.close()
        DispatchQueue.main.async(execute: run)
    }
}

// MARK: - System

struct AOMSystemPage: View {
    let actions: AOMMenuBarPanelActions

    var body: some View {
        // Read every 2 s, only while this page is on screen.
        VStack(alignment: .leading, spacing: AOMMenuBarPanelStyle.tileGap) {
            AOMPanelStatusCard(onOpenSystemTools: {
                actions.close()
                DispatchQueue.main.async { AppDelegate.current?.showMainWindow(on: .tools) }
            }, resized: actions.resized)
            AOMPanelSystemMore(close: actions.close, resized: actions.resized)
        }
    }
}

// MARK: - Tools

/// UI previews open Tools in Edit Controls (`--aom-preview-menubar-panel`).
private struct AOMTilesEditingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var aomTilesEditing: Bool {
        get { self[AOMTilesEditingKey.self] }
        set { self[AOMTilesEditingKey.self] = newValue }
    }
}

/// One tile's live state.
struct AOMTileState {
    var title: String
    var subtitle: String
    var symbol: String
    /// nil for an action tile (no on/off).
    var isOn: Bool?
    /// A reading's share, drawn as a ring on the large tile.
    var fraction: Double?
    var value: String?
    /// A permission or setting is missing: a mark in the corner and the step in words.
    var needsStep = false
    /// Off while a press could change nothing; its words say why.
    var isEnabled = true
    /// 9.4 (U16): why it can't be used now, in a word or two, on the second
    /// line of the smallest tile too ("No access", "AOM paused").
    var reason: String?
    /// The large tile draws these in place of one figure.
    var bars: [Bar] = []
    var run: () -> Void

    struct Bar: Identifiable, Equatable {
        let id: String
        let title: String
        let value: String
        let fraction: Double
        let isHigh: Bool
    }

    /// What a round key says under its name: its figure, or On and Off. A
    /// colour alone never says it (N001).
    var word: String? { reason ?? (needsStep ? "Set up" : value ?? isOn.map { $0 ? "On" : "Off" }) }
    /// The whole name with its state, for the tip.
    var help: String { [title, fraction == nil ? "" : value ?? "", subtitle].filter { !$0.isEmpty }.joined(separator: ", ") }
}

struct AOMToolsPage: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    let commands: () -> [AOMPanelQuickAction]
    let sessionIDs: Set<String>
    /// 7.8 (ME-02): which quick commands, and how many a row.
    @ObservedObject private var menuStore = AOMStatusMenuStore.shared
    @State private var layout = AOMTileLayout.load()
    @State private var editing = false
    /// The orders before the last changes, for Undo.
    @State private var past: [AOMTileLayout] = []
    /// The tile in the hand: which, how far it has come, and the order it was taken from.
    @State private var held: (id: String, by: CGSize, from: CGRect, before: AOMTileLayout)?
    @Environment(\.aomTilesEditing) private var startsEditing
    @ObservedObject private var clipboard = ClipboardStore.shared
    @ObservedObject private var warmth = DisplayWarmthController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.tileGap) {
            grid
            if editing { gallery }
            let quickActions = commands()
            let quickColumns = AOMPanelCommands.columns(menuStore.layout.effectivePanelColumns)
            let shown = Set(AOMPanelCommands.shown(quickActions.map(\.id), tiles: layout, sessionIDs: sessionIDs))
            let more = quickActions.filter { shown.contains($0.id) }
            if !editing {
                // 9.12: on tiles like the controls above, Edit Controls the last of
                // them. The last line's share its width, so it is never half empty.
                VStack(spacing: AOMSpace.x2) {
                    ForEach(Array(stride(from: 0, through: more.count, by: quickColumns)), id: \.self) { start in
                        HStack(alignment: .top, spacing: AOMSpace.x2) {
                            ForEach(more[start..<min(start + quickColumns, more.count)]) { commandTile($0) }
                            if start + quickColumns > more.count { editTile }
                        }
                    }
                }
            }
            if editing { editBar }
        }
        .onAppear { if startsEditing { editing = true } }
        .onChange(of: layout) { _, value in
            value.save()
            // The panel stays as high as it is while a tile is in the hand.
            if held == nil { actions.resized() }
        }
        .onChange(of: held == nil) { _, released in if released { actions.resized() } }
        .onChange(of: editing) { _, _ in
            past = []
            actions.resized()
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("menubar.tools", ["tiles": layout.tiles.count, "editing": editing])
#endif
    }

    /// One place for both ways back (Android 16): the last change, and all of them.
    private var editBar: some View {
        HStack(spacing: AOMSpace.x2) {
            Button("Undo") { if let last = past.popLast() { withAnimation(AOMMotion.quickCurve) { layout = last } } }
                .disabled(past.isEmpty)
                .keyboardShortcut("z", modifiers: .command)
                .help("Take back the last change")
            Button("Default Controls") { change { $0 = .standard } }
                .disabled(layout == .standard)
                .help("The controls AOM came with; Undo brings yours back")
            Spacer(minLength: 0)
            Button("Done") { withAnimation(AOMMotion.quickCurve) { editing = false } }.aomPrimaryButton()
        }
    }

    private func change(_ edit: (inout AOMTileLayout) -> Void) {
        var next = layout
        edit(&next)
        guard next != layout else { return }
        past = Array((past + [layout]).suffix(20))
        withAnimation(AOMMotion.quickCurve) { layout = next }
    }

    /// The tile follows the hand, and the others make room where it is held.
    private func drag(_ id: String, from frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("aom.tiles"))
            .onChanged { value in
                if held?.id != id { held = (id, .zero, frame, layout) }
                guard let start = held else { return }
                held?.by = value.translation
                let next = layout.moving(id, to: CGPoint(x: start.from.midX + value.translation.width, y: start.from.midY + value.translation.height),
                                         unit: AOMSize.tileUnit, height: AOMSize.tileRow, gap: AOMSpace.tileGap)
                if next != layout { layout = next }
            }
            .onEnded { _ in
                guard let start = held else { return }
                withAnimation(AOMMotion.quickCurve) { held = nil }
                if start.before != layout { past = Array((past + [start.before]).suffix(20)) }
            }
    }

    private var grid: some View {
        let placed = layout.placed()
        let rows = layout.rowCount
        let height = CGFloat(rows) * AOMSize.tileRow + CGFloat(max(0, rows - 1)) * AOMSpace.tileGap
        return ZStack(alignment: .topLeading) {
            ForEach(placed, id: \.spec.id) { entry in
                let frame = AOMTileLayout.frame(column: entry.column, row: entry.row, size: entry.spec.size,
                                                unit: AOMSize.tileUnit, height: AOMSize.tileRow, gap: AOMSpace.tileGap)
                let inHand = held.flatMap { $0.id == entry.spec.id ? $0 : nil }
                tile(entry.spec)
                    .frame(width: frame.width, height: frame.height)
                    .scaleEffect(inHand == nil ? 1 : 1.04)
                    .highPriorityGesture(drag(entry.spec.id, from: frame), including: editing ? .all : .subviews)
                    .offset(x: inHand.map { $0.from.minX + $0.by.width } ?? frame.minX, y: inHand.map { $0.from.minY + $0.by.height } ?? frame.minY)
                    .transaction { if inHand != nil { $0.animation = nil } }
                    .zIndex(inHand == nil ? 0 : 1)
            }
        }
        .coordinateSpace(.named("aom.tiles"))
        .frame(width: AOMSize.menuPanelWidth - AOMSpace.x3 * 2, height: height, alignment: .topLeading)
        .animation(AOMMotion.quickCurve, value: layout)
    }

    @ViewBuilder private func tile(_ spec: AOMTileSpec) -> some View {
        let resize = { change { $0.resize(spec.id) } }, remove = { change { $0.remove(spec.id) } }
        let menu = { lines(spec) }
        if spec.id == "volume" {
            AOMVolumeTileHost(spec: spec, editing: editing, resize: resize, remove: remove, actions: menu)
        } else if spec.id == "brightness" {
            AOMBrightnessTileHost(spec: spec, editing: editing, resize: resize, remove: remove, actions: menu)
        } else if spec.id == "memory" {
            AOMMemoryTileHost(spec: spec, editing: editing, open: showMemory, resize: resize, remove: remove, actions: menu)
        } else if spec.id == "agentLimits" {
            AOMAgentLimitsTileHost(spec: spec, editing: editing, resize: resize, remove: remove, actions: menu)
        } else if let toggle = AOMPanelSwitch(rawValue: spec.id) {
            AOMSwitchTileHost(toggle: toggle, spec: spec, editing: editing, resize: resize, remove: remove, actions: menu)
        } else if spec.id == "focus" {
            AOMFocusTileHost(spec: spec, editing: editing, open: showFocus, resize: resize, remove: remove, actions: menu)
        } else {
            AOMTileView(spec: spec, state: state(spec.id), editing: editing, resize: resize, remove: remove, actions: menu)
        }
    }

    /// A right-click: its settings first, then its size and place.
    private func lines(_ spec: AOMTileSpec) -> [AOMBarAction] {
        let id = spec.id, index = layout.tiles.firstIndex { $0.id == id } ?? 0
        var lines = [AOMBarAction.settings(state(id).title, at: .of(id), close: actions.close)]
        lines.append(AOMBarAction(id: "tile.size", title: "Size", identity: .neutral("square.resize"), run: {}, startsGroup: true,
                                  choices: AOMTileSize.allCases.map { size in
                                      AOMBarAction(id: "tile.size." + size.rawValue, title: size.title, identity: .neutral(""),
                                                   run: { change { $0.resize(id, to: size) } }, isOn: size == spec.size)
                                  }))
        lines.append(AOMBarAction(id: "tile.earlier", title: "Move Earlier", identity: .neutral("arrow.left"),
                                  run: { change { $0.move(id, by: -1) } }, isEnabled: index > 0))
        lines.append(AOMBarAction(id: "tile.later", title: "Move Later", identity: .neutral("arrow.right"),
                                  run: { change { $0.move(id, by: 1) } }, isEnabled: index < layout.tiles.count - 1))
        lines.append(AOMBarAction(id: "tile.remove", title: "Remove from Panel", identity: .neutral("minus.circle"), run: { change { $0.remove(id) } }))
        if !editing {
            lines.append(AOMBarAction(id: "tile.edit", title: "Edit Controls", identity: .neutral("slider.horizontal.3"),
                                      run: { withAnimation(AOMMotion.quickCurve) { editing = true } }, startsGroup: true))
        }
        return lines
    }

    private func commandTile(_ action: AOMPanelQuickAction) -> some View {
        Button(action: action.onRun) {
            AOMPanelCommandKey(title: action.title, symbol: action.symbol)
                .frame(minHeight: AOMSize.tileRow).aomPanelTile()
        }
        .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
        .disabled(!action.isEnabled)
        .help(action.fullTitle ?? action.title)
    }

    private var editTile: some View {
        Button { withAnimation(AOMMotion.quickCurve) { editing = true } } label: {
            AOMPanelCommandKey(title: "Edit", symbol: "slider.horizontal.3")
                .frame(minHeight: AOMSize.tileRow).aomPanelTile()
        }
        .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
        .help("Edit Controls")
        .accessibilityLabel("Edit Controls")
    }

    /// Edit Controls: every tile not yet on the page, by what it is about; one
    /// click adds it.
    private var gallery: some View {
        let groups = AOMTileGroup.allCases.compactMap { group -> (AOMTileGroup, [String])? in
            let missing = group.tiles.filter { !layout.contains($0) }
            return missing.isEmpty ? nil : (group, missing)
        }
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if groups.isEmpty {
                Text("Every control is on the page").aomText(AOMFont.callout, AOMColor.textGuide).padding(.horizontal, AOMSpace.x2)
            }
            ForEach(groups, id: \.0) { group, missing in
                Text(group.rawValue).aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                    .padding(.horizontal, AOMSpace.x2)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x1), count: 2), spacing: 0) {
                    ForEach(missing, id: \.self) { addKey($0) }
                }
            }
        }
        .padding(AOMSpace.x2)
        .aomPanelTile()
    }

    private func addKey(_ id: String) -> some View {
        let tile = state(id)
        return Button { change { $0.add(id) } } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: tile.symbol).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).frame(width: AOMSpace.x5)
                VStack(alignment: .leading, spacing: 0) {
                    Text(tile.title).aomText(AOMFont.body, AOMColor.text)
                    if let reason = tile.reason { Text(reason).aomText(AOMFont.caption, AOMColor.textGuide) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "plus.circle.fill").foregroundStyle(AOMColor.success).accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .accessibilityLabel("Add \(tile.title)")
        .accessibilityHint(tile.reason ?? "")
    }

    // MARK: Tile states

    private func state(_ id: String) -> AOMTileState {
        switch id {
        case "memory":
            // Its name in Edit Controls; the tile reads the Mac itself.
            return AOMMemoryTileHost.state(nil, open: showMemory)
        case "snap":
            let trusted = model.accessibilityTrusted
            return AOMTileState(title: "Drag to Snap",
                                subtitle: AOMPanelTileState.snap(engineOn: model.engineOn, trusted: trusted, on: model.snapping,
                                                                 areas: model.snapAreas, listening: model.snapListening),
                                symbol: "rectangle.split.2x2.fill", isOn: model.engineOn && trusted && model.snapping,
                                needsStep: !trusted,
                                // 9.3.1: with AOM paused a press changed the
                                // setting unseen, and it came back switched.
                                isEnabled: model.engineOn || !trusted,
                                reason: !trusted ? "No access" : model.engineOn ? nil : "AOM paused",
                                run: { trusted ? model.toggleSnapping() : { _ = AOMPermission.accessibility.openSettings() }() })
        case "saveCopies":
            // 9.0: the store's own state. "On" or "Off" hid a locked or
            // unreadable history.
            let now = AOMPanelClipboardState.current(model, clipboard)
            return AOMTileState(title: "Save Copies", subtitle: now.detail, symbol: "doc.on.clipboard.fill",
                                isOn: now.isSaving, needsStep: now.control == .settings || now.control == .retry,
                                reason: now.control == .pausedWithAOM ? "AOM paused" : now.hasProblem ? "Not saving" : nil,
                                run: {
                                    switch now.control {
                                    case .toggle: model.setClipboardSaving(!now.isSaving)
                                    case .retry: Task { await ClipboardStore.shared.retrySavingNow() }
                                    case .settings, .waiting, .pausedWithAOM: AOMSettingsLink.open(.clipboard)
                                    }
                                })
        case "captureArea":
            return AOMTileState(title: "Area", subtitle: model.screenAllowed ? "Capture" : Self.needsScreen, symbol: "viewfinder", isOn: nil,
                                value: Self.keys(.captureArea) ?? "Capture", needsStep: !model.screenAllowed, reason: model.screenAllowed ? nil : "No access",
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { CaptureCoordinator.shared.captureArea() } })
        case "copyText":
            return AOMTileState(title: "Copy Text", subtitle: model.screenAllowed ? "From the screen" : Self.needsScreen, symbol: "text.viewfinder", isOn: nil,
                                value: Self.keys(.ocr) ?? "Capture", needsStep: !model.screenAllowed, reason: model.screenAllowed ? nil : "No access",
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { CaptureCoordinator.shared.captureText() } })
        case "wifi", "bluetooth", "darkMode":
            // Their names in Edit Controls; the tiles ask macOS themselves.
            return AOMSwitchTileHost.state(AOMPanelSwitch(rawValue: id) ?? .wifi, isOn: nil, run: {})
        case "focus":
            return AOMFocusTileHost.state(isRunning: false, awaitsNextRound: false, minutesLeft: nil, run: {})
        case "lock":
            return AOMTileState(title: "Lock", subtitle: "The screen", symbol: "lock.fill", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.panelDelay) {
                                    ActionExecutor.executeActions([TriggerAction(actionType: .lockScreen)]) { _ in }
                                } })
        case "clipboard":
            return AOMTileState(title: "Clips", subtitle: "\(clipboard.entries.count) saved", symbol: "list.clipboard.fill", isOn: nil,
                                value: clipboard.entries.count.formatted(),
                                run: { close(after: AOMMenuBarPanelStyle.panelDelay) { ClipboardPanelController.shared.toggle() } })
        case "warmth":
            return AOMTileState(title: "Warm", subtitle: warmth.isActive ? "On" : "Off",
                                symbol: "sun.horizon.fill", isOn: warmth.isActive,
                                run: { warmth.choose(warmth.isActive ? DisplayWarmth.neutralKelvin : DisplayWarmth.warmKelvin) })
        case "shelf":
            return AOMTileState(title: "Shelf", subtitle: "\(model.shelfCount) item\(model.shelfCount == 1 ? "" : "s")", symbol: "tray.fill", isOn: nil,
                                value: model.shelfCount == 0 ? "Empty" : model.shelfCount.formatted(),
                                run: { close(after: AOMMenuBarPanelStyle.panelDelay) { FilesShelfPanelController.shared.show() } })
        case "volume":
            // Its name in Edit Controls; the tile follows the output itself.
            return AOMVolumeTileHost.state(AudioOutputReadback())
        case "brightness":
            // Its name in Edit Controls; the tile reads the displays itself.
            return AOMBrightnessTileHost.state("All displays", count: 0, isKnown: true)
        case "keepAwake":
            // Under the round key there is room for a figure, not for "until 15:45".
            return AOMTileState(title: "Awake", subtitle: model.keepAwakeWords ?? "Off", symbol: "cup.and.saucer.fill",
                                isOn: model.keepAwake, value: model.keepAwakeMinutesLeft.map { "\($0) min" }, run: { model.keepAwake ? model.stopAwake() : model.keepAwakeHour() })
        case "appAudio":
            let supported: Bool
            if #available(macOS 14.2, *) { supported = true } else { supported = false }
            return AOMTileState(title: "App Audio", subtitle: supported ? (model.appAudio ? "On" : "Off") : "Needs macOS 14.2",
                                symbol: "waveform", isOn: model.appAudio, isEnabled: supported, reason: supported ? nil : "macOS 14.2",
                                run: {
                                    if #available(macOS 14.2, *) { AppAudioEngine.shared.isEnabled.toggle() }
                                    model.refresh()
                                })
        case "micMute":
            guard model.micMuted || model.hasMicrophone else {
                return AOMTileState(title: "Mic", subtitle: "No microphone to mute", symbol: "mic.fill", isEnabled: false, reason: "No mic", run: {})
            }
            return AOMTileState(title: "Mic", subtitle: model.micMuted ? "Muted" : "On",
                                symbol: model.micMuted ? "mic.slash.fill" : "mic.fill", isOn: model.micMuted,
                                value: model.micMuted ? "Muted" : "On",
                                run: { MicMuteModule.toggleMute(); model.refresh() })
        case "recording":
            let allowed = model.recording || model.screenAllowed
            return AOMTileState(title: "Record", subtitle: model.recording ? AOMIslandModel.clock(model.recordingElapsed) : allowed ? "Screen" : Self.needsScreen,
                                symbol: model.recording ? "stop.circle.fill" : "record.circle", isOn: model.recording,
                                value: model.recording ? AOMIslandModel.clock(model.recordingElapsed) : "Screen",
                                needsStep: !allowed, reason: allowed ? nil : "No access",
                                run: { model.recording ? model.stopRecording()
                                    : close(after: AOMMenuBarPanelStyle.captureDelay) { ScreenRecordingService.shared.toggleRecording() } })
        case "mirror":
            return AOMTileState(title: "Mirror", subtitle: "Camera and mic", symbol: "video.fill", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.panelDelay) { AOMMirror.shared.toggle() } })
        case "color":
            return AOMTileState(title: "Color", subtitle: "Pick one", symbol: "eyedropper", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { AOMColorShelf.shared.pick() } })
        case "agentLimits":
            // Its name in Edit Controls; the tile follows the monitor itself.
            return AOMAgentLimitsTileHost.state([], isOn: true)
        case "cleaning":
            return AOMTileState(title: "Clean", subtitle: "Lock the keys", symbol: "lock.display", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { AOMCleaningMode.shared.start() } })
        default:
            return AOMTileState(title: id, subtitle: "", symbol: "questionmark", isOn: nil, run: {})
        }
    }

    /// 9.15: the keys that do the same, where the others say their state: two
    /// tiles without a second line stood lower than their neighbours.
    private static func keys(_ kind: CaptureShortcutAction) -> String? {
        CaptureShortcuts.shared.shortcut(for: kind)?.displayString
    }

    /// A press asks macOS for it, as the capture itself does.
    private static let needsScreen = "Needs Screen Recording"

    private func showFocus() { close { AppDelegate.current?.showMainWindow(on: .focus) } }

    private func showMemory() { close { AppDelegate.current?.showMainWindow(on: .tools) } }

    private func close(after delay: TimeInterval = 0, _ work: @escaping () -> Void) {
        actions.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

/// The Memory tile reads the Mac while it is on the page. 9.2 (re-review
/// 04-7): the whole page did, every 2 seconds, with or without this tile.
private struct AOMMemoryTileHost: View {
    let spec: AOMTileSpec
    let editing: Bool
    let open: () -> Void
    let resize: () -> Void
    let remove: () -> Void
    let actions: () -> [AOMBarAction]
    @ObservedObject private var monitor = SystemStatusMonitor.shared

    var body: some View {
        AOMTileView(spec: spec, state: Self.state(PresetManager.isUIPreview ? Self.sample : monitor.memory, open: open), editing: editing,
                    resize: resize, remove: remove, actions: actions)
            .aomTileReads("Memory tile") { if !PresetManager.isUIPreview { monitor.follow($0, true, metrics: .memory) } } end: { monitor.follow($0, false) }
    }

    /// The same figures as the System page's in a picture.
    private static let sample = SystemStatus.Memory(used: 10_200_547_328, total: 17_179_869_184, pressureLevel: 1)

    static func state(_ memory: SystemStatus.Memory?, open: @escaping () -> Void) -> AOMTileState {
        let percent = memory.map { $0.total > 0 ? Int(Double($0.used) / Double($0.total) * 100) : 0 }
        return AOMTileState(title: "Memory", subtitle: memory.map { "Pressure \($0.pressure.lowercased())" } ?? "Reading",
                            symbol: "memorychip", isOn: nil,
                            fraction: percent.map { Double($0) / 100 }, value: percent.map { "\($0)%" }, run: open)
    }
}

/// One tile (9.0-q; N013, N064, N065, N128, P417). 1×1 is a round key with its
/// name and state under it; 2×1 the key beside its name and state; 2×2 draws a
/// reading as a ring, or the key over its words. The tile is one solid colour
/// whatever it says; only the key takes the accent while on, with "On" in
/// words. A name takes two lines before it loses its middle, and is whole in
/// the tip. Pressed dips to 96 %; editing shows remove at the top left (as iOS
/// does) and resize at the bottom right, so the badges of neighbouring tiles
/// never meet. 9.15: both stand over the corner, half in the gap, clear of the name.
struct AOMTileView: View {
    let spec: AOMTileSpec
    let state: AOMTileState
    let editing: Bool
    let resize: () -> Void
    let remove: () -> Void
    /// What a right-click offers, its settings first.
    let actions: () -> [AOMBarAction]

    private var on: Bool { state.isOn == true }
    /// The volume and the brightness have a slider where there is room for one.
    private var slides: Bool { ["volume", "brightness"].contains(spec.id) && spec.size != .unit }

    var body: some View {
        Group {
            if slides {
                Group {
                    if spec.id == "volume" { AOMVolumeTile(large: spec.size == .large) } else { AOMBrightnessTile(large: spec.size == .large) }
                }
                .allowsHitTesting(!editing)
            } else if editing {
                face.contentShape(RoundedRectangle(cornerRadius: AOMMenuBarPanelStyle.tileRadius, style: .continuous))
                    .help("Drag to move")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.title)
                    .accessibilityHint("In the menu: its size and place")
            } else {
                Button(action: state.run) { face }
                    .buttonStyle(AOMPanelPressStyle(scale: 0.96))
                    .disabled(!state.isEnabled)
                    .help(state.help)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.title)
                    .accessibilityValue(state.needsStep ? "\(state.subtitle), needs a step" : state.subtitle)
                    .accessibilityAddTraits(.isButton)
            }
        }
        .aomActionMenu(ring: AOMMenuBarPanelStyle.tileRadius, actions)
        .accessibilityActions { AOMSpokenActions(actions) }
        .overlay(alignment: .topTrailing) {
            if state.needsStep, !editing {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                    .padding(AOMSpace.x1 + AOMSpace.x0_5)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) { if editing { badge("minus", "Remove \(state.title)", remove).offset(x: -AOMSpace.x1, y: -AOMSpace.x1) } }
        .overlay(alignment: .bottomTrailing) { if editing { badge("arrow.up.left.and.arrow.down.right", "Resize \(state.title)", resize).offset(x: AOMSpace.x1, y: AOMSpace.x1) } }
    }

    /// The key a symbol sits on: the accent while on, a well at rest.
    private func key(_ side: CGFloat, font: Font) -> some View {
        Image(systemName: state.symbol)
            .font(font)
            .foregroundStyle(on ? AOMColor.onAccent(AOMColor.accent) : AOMColor.text)
            .frame(width: side, height: side)
            .background(on ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill, in: Circle())
    }

    @ViewBuilder private var face: some View {
        switch spec.size {
        case .unit:
            VStack(spacing: AOMSpace.x0_5) {
                key(AOMMenuBarPanelStyle.tileDisc, font: AOMFont.section)
                Text(state.title).aomText(AOMFont.caption.weight(.medium), AOMColor.text)
                    .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                // The resize badge stands there while editing.
                if let word = state.word, !editing { Text(word).aomText(AOMFont.badge.monospacedDigit(), AOMColor.textGuide).lineLimit(1) }
            }
            .padding(.horizontal, AOMSpace.x1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aomPanelTile()
        case .wide:
            HStack(spacing: AOMSpace.x2) {
                key(AOMMenuBarPanelStyle.tileDisc, font: AOMFont.section)
                names
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aomPanelTile()
        case .large:
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                if !state.bars.isEmpty {
                    ForEach(state.bars) { bar($0) }
                    Spacer(minLength: 0)
                } else if let fraction = state.fraction {
                    ZStack {
                        AOMRing(fraction: fraction, tint: .gray, lineWidth: 9)
                        Text(state.value ?? "").aomText(AOMFont.metricLarge, AOMColor.text)
                    }
                    .frame(width: AOMSize.ringCard, height: AOMSize.ringCard)
                    .frame(maxWidth: .infinity)
                } else {
                    key(AOMSpace.x12, font: AOMFont.pageTitle)
                    Spacer(minLength: 0)
                }
                if state.bars.isEmpty { names } else { Text(state.title).aomText(AOMFont.headline.weight(.semibold), AOMColor.text).lineLimit(1) }
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .aomPanelTile()
        }
    }

    private func bar(_ bar: AOMTileState.Bar) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            HStack(spacing: AOMSpace.x1) {
                Text(bar.title).aomText(AOMFont.caption, AOMColor.text)
                Spacer(minLength: 0)
                Text(bar.value).aomText(AOMFont.caption.monospacedDigit(), bar.isHigh ? AOMColor.warningText : AOMColor.textGuide)
            }
            .lineLimit(1)
            ProgressView(value: bar.fraction).controlSize(.small).tint(bar.isHigh ? AOMColor.warning : AOMTint.gray.bottomColor).labelsHidden()
        }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(state.title).aomText(AOMFont.headline.weight(.semibold), AOMColor.text).lineLimit(2).truncationMode(.middle)
            Text(state.subtitle).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).lineLimit(2).truncationMode(.middle)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func badge(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(AOMFont.badge.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: AOMSize.tokenHeight, height: AOMSize.tokenHeight)
                .background(AOMTint.ink.tile, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(AOMPressStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}
