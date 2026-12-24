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
                    case .now: AOMNowPage(model: model, actions: actions)
                    case .system: AOMSystemPage(actions: actions)
                    case .tools:
                        AOMToolsPage(model: model, actions: actions, commands: quickActions, sessionIDs: Set(sessions.map(\.id)))
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            footer
        }
        .padding(AOMSpace.x3)
        .frame(width: AOMSize.menuPanelWidth, alignment: .topLeading)
        .onChange(of: page) { _, _ in DispatchQueue.main.async { actions.resized() } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("menu.page", ["page": page.rawValue])
#endif
    }

    /// The room under the icon on its display, less the panel's own margins.
    private var heightLimit: CGFloat {
        PresetManager.isUIPreview ? .infinity : AOMStatusPanelController.shared.heightLimit - AOMSpace.x3 * 2
    }

    private var pages: some View {
        AOMSegmented("Panel page", selection: $page, fills: true, AOMPanelPage.allCases) { Text($0.title).tag($0) }
            .labelsHidden()
            .controlSize(.large)
    }

    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            Toggle(isOn: Binding(get: { model.engineOn }, set: { _ in model.toggleEngine() })) {
                Text(model.engineOn ? "AOM is on" : "Paused").font(AOMFont.body.weight(.medium))
            }
            .toggleStyle(.switch).controlSize(.small).fixedSize()
            .accessibilityLabel("AOM automation engine")
            .help(model.engineOn ? "Pause gestures, shortcuts and automations" : "Resume AOM")
            Spacer(minLength: 0)
            button("macwindow", "Open All of MacOS") { actions.close(); actions.openWindow() }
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
                Text(session.title).font(AOMFont.headline)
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
private struct AOMPanelEntryField: View {
    let submit: (String) -> Void
    @State private var entry = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "magnifyingglass").foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
            TextField("Type: timer 10, focus 90, capture", text: $entry)
                .textFieldStyle(.plain)
                .font(AOMFont.entry)
                .focused($isFocused)
                .onSubmit {
                    let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                    entry = ""
                    submit(text)
                }
                .accessibilityLabel("Quick entry")
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: AOMMenuBarPanelStyle.fieldHeight)
        .aomPanelTile(radius: AOMMenuBarPanelStyle.fieldHeight / 2)
        .onAppear { DispatchQueue.main.async { isFocused = true } }
    }
}

struct AOMNowPage: View {
    let model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    @ObservedObject private var source = AOMTodaySource.shared
    @ObservedObject private var weather = MenuBarWeather.shared
    @AppStorage(PanelCalendar.enabledKey) private var showsMonth = false

    var body: some View {
        let now = Date()
        let day = source.board(now: now)
        let board = AOMTodayBoard.shown(day.filter { $0.status != .past }, limit: AOMTodayBoard.panelLimit)
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            AOMPanelEntryField(submit: actions.openLauncher)
            AOMSkyTile(now: now, nowHour: source.nowHour(now)) { open(.home) }
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                if board.rows.isEmpty {
                    Text(AOMTodayBoard.nothingLeft(day)).aomText(AOMFont.body, AOMColor.textGuide)
                        .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
                } else {
                    ForEach(board.rows) { item in AOMBoardRow(item: item, now: now, compact: true) { open(item) } }
                }
                AOMDayRibbonView(blocks: source.ribbon(now: now), nowHour: source.nowHour(now))
                    .padding(.horizontal, AOMSpace.x1)
            }
            .padding(AOMSpace.x2)
            .aomPanelTile()
            HStack(spacing: AOMSpace.x2) {
                start("moon", "Focus") { FocusSession.shared.startPlan() }
                start("viewfinder", "Capture", after: AOMMenuBarPanelStyle.captureDelay) { CaptureCoordinator.shared.captureArea() }
                start("doc.on.clipboard", "Clipboard", after: AOMMenuBarPanelStyle.panelDelay) { ClipboardPanelController.shared.toggle() }
                start("timer", "Timer", after: AOMMenuBarPanelStyle.panelDelay) { actions.openLauncher("timer ") }
            }
            AOMPanelClipsCard(model: model, actions: actions)
            if showsMonth {
                PanelCalendarCard(resized: { DispatchQueue.main.async { actions.resized() } }) { open(.home) }
            }
        }
        .onAppear {
            source.refresh()
            if PresetManager.isUIPreview { weather.loadSample() } else { weather.refreshForToday() }
        }
        .onChange(of: weather.forToday == nil) { _, _ in DispatchQueue.main.async { actions.resized() } }
        // 9.3.1: today's events are read after the panel opened, and their rows
        // pushed the clips below its foot.
        .onChange(of: board.rows.count) { _, _ in DispatchQueue.main.async { actions.resized() } }
    }

    /// A way to start something: its symbol over its whole name.
    private func start(_ symbol: String, _ title: String, after delay: TimeInterval = 0,
                       _ run: @escaping () -> Void) -> some View {
        Button {
            actions.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run)
        } label: {
            VStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                AOMTitleMark(symbol, color: AOMColor.text).frame(height: AOMIcon.hitArea)
                Text(title).aomText(AOMFont.callout.weight(.medium), AOMColor.text).lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.vertical, AOMSpace.x2 + AOMSpace.x0_5)
            .frame(maxWidth: .infinity)
            .aomPanelTile()
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
        .accessibilityLabel(title)
    }

    private func open(_ page: AOMMainTab) {
        actions.close()
        DispatchQueue.main.async { AppDelegate.current?.showMainWindow(on: page) }
    }

    private func open(_ item: AOMBoardItem) {
        switch item.kind {
        case .agent: actions.close(); AgentAlerts.shared.open(String(item.id.dropFirst("agent.".count)))
        case .focus: open(.focus)
        case .classwork, .event, .dday, .automation: open(.home)
        }
    }
}

// MARK: - System

struct AOMSystemPage: View {
    let actions: AOMMenuBarPanelActions

    var body: some View {
        // Read every 2 s, only while this page is on screen.
        AOMPanelStatusCard(onOpenSystemTools: {
            actions.close()
            DispatchQueue.main.async { AppDelegate.current?.showMainWindow(on: .tools) }
        }, resized: actions.resized)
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
    var run: () -> Void

    /// What a round key says under its name: its figure, or On and Off. A
    /// colour alone never says it (N001).
    var word: String? { needsStep ? "Set up" : value ?? isOn.map { $0 ? "On" : "Off" } }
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
    @Environment(\.aomTilesEditing) private var startsEditing
    @ObservedObject private var clipboard = ClipboardStore.shared
    @ObservedObject private var warmth = DisplayWarmthController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            grid
            if editing { gallery }
            let quickActions = commands()
            let quickColumns = AOMPanelCommands.columns(menuStore.layout.effectivePanelColumns)
            let shown = Set(AOMPanelCommands.shown(quickActions.map(\.id), tiles: layout, sessionIDs: sessionIDs))
            let more = quickActions.filter { shown.contains($0.id) }
            if !more.isEmpty, !editing {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2, alignment: .top), count: quickColumns),
                          spacing: AOMSpace.x2) {
                    ForEach(more) { action in
                        Button(action: action.onRun) { AOMPanelCommandKey(title: action.title, symbol: action.symbol) }
                            .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
                            .disabled(!action.isEnabled)
                            .help(action.fullTitle ?? action.title)
                    }
                }
            }
            Button(editing ? "Done" : "Edit Controls") { withAnimation(AOMMotion.quickCurve) { editing.toggle() } }
                .frame(maxWidth: .infinity)
        }
        .onAppear { if startsEditing { editing = true } }
        .onChange(of: layout) { _, value in
            value.save()
            DispatchQueue.main.async { actions.resized() }
        }
        .onChange(of: editing) { _, _ in DispatchQueue.main.async { actions.resized() } }
    }

    private var grid: some View {
        let placed = layout.placed()
        let rows = layout.rowCount
        let height = CGFloat(rows) * AOMSize.tileRow + CGFloat(max(0, rows - 1)) * AOMSpace.tileGap
        return ZStack(alignment: .topLeading) {
            ForEach(placed, id: \.spec.id) { entry in
                let frame = AOMTileLayout.frame(column: entry.column, row: entry.row, size: entry.spec.size,
                                                unit: AOMSize.tileUnit, height: AOMSize.tileRow, gap: AOMSpace.tileGap)
                tile(entry.spec)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: AOMSize.menuPanelWidth - AOMSpace.x3 * 2, height: height, alignment: .topLeading)
        .animation(AOMMotion.quickCurve, value: layout)
    }

    @ViewBuilder private func tile(_ spec: AOMTileSpec) -> some View {
        let resize = { layout.resize(spec.id) }, remove = { layout.remove(spec.id) }
        let move = { layout.move(spec.id, by: $0) }
        if spec.id == "volume" {
            AOMVolumeTileHost(spec: spec, editing: editing, resize: resize, remove: remove, move: move)
        } else if spec.id == "memory" {
            AOMMemoryTileHost(spec: spec, editing: editing, open: showMemory, resize: resize, remove: remove, move: move)
        } else {
            AOMTileView(spec: spec, state: state(spec.id), editing: editing, resize: resize, remove: remove, move: move)
        }
    }

    /// Edit Controls: every tile not yet on the page, one click to add.
    private var gallery: some View {
        let missing = AOMTileLayout.available.filter { !layout.contains($0) }
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(missing.isEmpty ? "Every control is on the page" : "Add a control")
                .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                .padding(.horizontal, AOMSpace.x2)
            ForEach(missing, id: \.self) { id in
                let tile = state(id)
                Button { layout.add(id) } label: {
                    HStack(spacing: AOMSpace.x2) {
                        AOMRowIcon(symbol: tile.symbol)
                        Text(tile.title).font(AOMFont.body)
                        Spacer(minLength: 0)
                        Image(systemName: "plus.circle.fill").foregroundStyle(AOMColor.success)
                    }
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMSize.rowSingle)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .accessibilityLabel("Add \(tile.title)")
            }
        }
        .padding(AOMSpace.x2)
        .aomPanelTile()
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
                                value: model.engineOn ? nil : "Paused", needsStep: !trusted,
                                // 9.3.1: with AOM paused a press changed the
                                // setting unseen, and it came back switched.
                                isEnabled: model.engineOn || !trusted,
                                run: { trusted ? model.toggleSnapping() : { _ = AOMPermission.accessibility.openSettings() }() })
        case "saveCopies":
            // 9.0: the store's own state. "On" or "Off" hid a locked or
            // unreadable history.
            let now = AOMPanelClipboardState.current(model, clipboard)
            return AOMTileState(title: "Save Copies", subtitle: now.detail, symbol: "doc.on.clipboard.fill",
                                isOn: now.isSaving, needsStep: now.control == .settings || now.control == .retry,
                                run: {
                                    switch now.control {
                                    case .toggle: model.setClipboardSaving(!now.isSaving)
                                    case .retry: Task { await ClipboardStore.shared.retrySavingNow() }
                                    case .settings, .waiting, .pausedWithAOM: AOMSettingsLink.open(.clipboard)
                                    }
                                })
        case "captureArea":
            return AOMTileState(title: "Area", subtitle: "Capture", symbol: "viewfinder", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { CaptureCoordinator.shared.captureArea() } })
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
        case "keepAwake":
            // Under the round key there is room for a figure, not for "until 3:45 PM".
            return AOMTileState(title: "Awake", subtitle: model.keepAwakeWords ?? "Off", symbol: "cup.and.saucer.fill",
                                isOn: model.keepAwake, value: model.keepAwakeMinutesLeft.map { "\($0) min" }, run: { model.keepAwake ? model.stopAwake() : model.keepAwakeHour() })
        case "appAudio":
            let supported: Bool
            if #available(macOS 14.2, *) { supported = true } else { supported = false }
            return AOMTileState(title: "App Audio", subtitle: supported ? (model.appAudio ? "On" : "Off") : "Needs macOS 14.2",
                                symbol: "waveform", isOn: model.appAudio, needsStep: !supported,
                                run: {
                                    if #available(macOS 14.2, *) { AppAudioEngine.shared.isEnabled.toggle() }
                                    model.refresh()
                                })
        case "micMute":
            return AOMTileState(title: "Mic", subtitle: model.micMuted ? "Muted" : "On",
                                symbol: model.micMuted ? "mic.slash.fill" : "mic.fill", isOn: model.micMuted,
                                value: model.micMuted ? "Muted" : "On",
                                run: { MicMuteModule.toggleMute(); model.refresh() })
        case "recording":
            return AOMTileState(title: "Record", subtitle: model.recording ? AOMIslandModel.clock(model.recordingElapsed) : "Screen",
                                symbol: model.recording ? "stop.circle.fill" : "record.circle", isOn: model.recording,
                                value: model.recording ? AOMIslandModel.clock(model.recordingElapsed) : "Screen",
                                run: { model.recording ? model.stopRecording()
                                    : close(after: AOMMenuBarPanelStyle.captureDelay) { ScreenRecordingService.shared.toggleRecording() } })
        case "mirror":
            return AOMTileState(title: "Mirror", subtitle: "Camera and mic", symbol: "video.fill", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.panelDelay) { AOMMirror.shared.toggle() } })
        case "color":
            return AOMTileState(title: "Color", subtitle: "Pick one", symbol: "eyedropper", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { AOMColorShelf.shared.pick() } })
        case "cleaning":
            return AOMTileState(title: "Clean", subtitle: "Lock the keys", symbol: "lock.display", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { AOMCleaningMode.shared.start() } })
        default:
            return AOMTileState(title: id, subtitle: "", symbol: "questionmark", isOn: nil, run: {})
        }
    }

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
    let move: (Int) -> Void
    @ObservedObject private var monitor = SystemStatusMonitor.shared

    var body: some View {
        AOMTileView(spec: spec, state: Self.state(monitor.memory, open: open), editing: editing, resize: resize, remove: remove, move: move)
            .onAppear { monitor.follow("Memory tile", true) }
            .onDisappear { monitor.follow("Memory tile", false) }
    }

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
/// never meet.
struct AOMTileView: View {
    let spec: AOMTileSpec
    let state: AOMTileState
    let editing: Bool
    let resize: () -> Void
    let remove: () -> Void
    let move: (Int) -> Void

    private var on: Bool { state.isOn == true }
    /// The volume has a slider of its own where there is room for one.
    private var slides: Bool { spec.id == "volume" && spec.size != .unit }

    var body: some View {
        Group {
            if slides {
                AOMVolumeTile(large: spec.size == .large).allowsHitTesting(!editing)
            } else {
                Button(action: { if !editing { state.run() } }) { face }
                    .buttonStyle(AOMPanelPressStyle(scale: 0.96))
                    .disabled(!editing && !state.isEnabled)
                    .help(editing ? "Right-click to move it" : state.help)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.title)
                    .accessibilityValue(state.needsStep ? "\(state.subtitle), needs a step" : state.subtitle)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityActions {
                        if editing {
                            Button("Move Earlier") { move(-1) }
                            Button("Move Later") { move(1) }
                        }
                    }
            }
        }
        .overlay(alignment: .topTrailing) {
            if state.needsStep, !editing {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                    .padding(AOMSpace.x1 + AOMSpace.x0_5)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) { if editing { badge("minus", "Remove \(state.title)", remove) } }
        .overlay(alignment: .bottomTrailing) { if editing { badge("arrow.up.left.and.arrow.down.right", "Resize \(state.title)", resize) } }
        .contextMenu {
            if editing {
                Button("Move Earlier") { move(-1) }
                Button("Move Later") { move(1) }
            }
        }
        .accessibilityAction(named: "Resize") { resize() }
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
                if let word = state.word { Text(word).aomText(AOMFont.badge.monospacedDigit(), AOMColor.textGuide).lineLimit(1) }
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
                if let fraction = state.fraction {
                    ZStack {
                        AOMRing(fraction: fraction, tint: .steel, lineWidth: 9)
                        Text(state.value ?? "").aomText(AOMFont.metricLarge, AOMColor.text)
                    }
                    .frame(width: AOMSize.ringCard, height: AOMSize.ringCard)
                    .frame(maxWidth: .infinity)
                } else {
                    key(AOMSpace.x12, font: AOMFont.pageTitle)
                    Spacer(minLength: 0)
                }
                names
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .aomPanelTile()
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
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
