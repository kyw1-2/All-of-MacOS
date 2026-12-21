import AOMCore
import AppKit
import SwiftUI

/// 9.0-c (redesign spec, "메뉴 바"; Tahoe's Control Center pages and its
/// Edit Controls gallery): one panel, three pages. Now — a quick-entry
/// field that has focus when the panel opens, the next three things, a mini
/// day ribbon, and Start Focus, Capture and Clipboard. System — the status
/// meters, read every 2 s only while the page shows. Tools — a grid of tiles
/// a person resizes (1×1 round key, 2×1, 2×2) and reorders. Each page can
/// have its own menu bar icon; with only Now on, the page buttons at the top
/// reach the other two, so one icon still does all that 8.18's panel did.
struct AOMPanelPagesView: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    @State var page: AOMPanelPage
    /// The person's own quick commands (8.18's panel), shown on Tools.
    let quickActions: [AOMMenuBarCraftPanel.QuickAction]
    /// Live sessions (recording, Keep Awake, muted mic) with their Stop.
    let liveSessions: [AOMMenuBarCraftPanel.LiveSession]

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            header
            ForEach(liveSessions) { session in AOMPanelSessionRow(session: session) }
            switch page {
            case .now: AOMNowPage(actions: actions)
            case .system: AOMSystemPage(actions: actions)
            case .tools: AOMToolsPage(model: model, actions: actions, quickActions: quickActions)
            }
            footer
        }
        .padding(AOMSpace.x3)
        .frame(width: AOMSize.menuPanelWidth, alignment: .topLeading)
        .onChange(of: page) { _, _ in DispatchQueue.main.async { actions.resized() } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("menu.page", ["page": page.rawValue])
#endif
    }

    private var header: some View {
        HStack(spacing: AOMSpace.x2) {
            Toggle(isOn: Binding(get: { model.engineOn }, set: { _ in model.toggleEngine() })) {
                Text("AOM").font(AOMFont.headline)
            }
            .toggleStyle(.switch).controlSize(.small).fixedSize()
            .accessibilityLabel("AOM automation engine")
            .help(model.engineOn ? "Pause gestures, shortcuts and automations" : "Resume AOM")
            Spacer(minLength: 0)
            HStack(spacing: AOMSpace.x1) {
                ForEach(AOMPanelPage.allCases) { item in
                    Button { page = item } label: {
                        Image(systemName: item.symbol)
                            .font(AOMFont.body)
                            .foregroundStyle(page == item ? Color.white : AOMColor.text)
                            .frame(width: AOMSize.rowSingle, height: AOMSize.rowSingle)
                            .background(Circle().fill(page == item ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill))
                            .contentShape(Circle())
                    }
                    .buttonStyle(AOMPanelPressStyle())
                    .help(item.title)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: AOMSpace.x2) {
            Button("Open All of MacOS") { actions.close(); actions.openWindow() }
                .buttonStyle(.borderless)
            Spacer(minLength: 0)
            Button { actions.close(); actions.openSettings() } label: {
                Image(systemName: "gearshape").frame(width: AOMSize.rowSingle, height: AOMSize.rowSingle)
            }
            .buttonStyle(.borderless).help("Settings").accessibilityLabel("Settings")
            Button(action: actions.showAllCommands) {
                Image(systemName: "ellipsis.circle").frame(width: AOMSize.rowSingle, height: AOMSize.rowSingle)
            }
            .buttonStyle(.borderless).help("All Commands").accessibilityLabel("All Commands")
        }
        .font(AOMFont.body)
    }
}

/// A session that runs now, with its Stop: the panel's top rows.
private struct AOMPanelSessionRow: View {
    let session: AOMMenuBarCraftPanel.LiveSession

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: session.symbol).foregroundStyle(session.tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title).font(AOMFont.headline)
                Text(session.detail).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(session.stopLabel, action: session.onStop).controlSize(.small)
        }
        .padding(AOMSpace.x2)
        .background(RoundedRectangle(cornerRadius: AOMRadius.tile, style: .continuous).fill(AOMMenuBarPanelStyle.groupFill))
    }
}

// MARK: - Now

struct AOMNowPage: View {
    let actions: AOMMenuBarPanelActions
    @ObservedObject private var source = AOMTodaySource.shared
    @State private var entry = ""
    @FocusState private var entryFocused: Bool

    var body: some View {
        let now = Date()
        let board = AOMTodayBoard.shown(source.board(now: now).filter { $0.status != .past }, limit: AOMTodayBoard.panelLimit)
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            TextField("Type: focus 90, d-day 1/9 final, capture", text: $entry)
                .textFieldStyle(.plain)
                .font(AOMFont.entry)
                .focused($entryFocused)
                .padding(.horizontal, AOMSpace.x3)
                .frame(height: AOMMenuBarPanelStyle.fieldHeight)
                .background(RoundedRectangle(cornerRadius: AOMRadius.tile, style: .continuous).fill(AOMMenuBarPanelStyle.controlFill))
                .onSubmit {
                    let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                    entry = ""
                    actions.openLauncher(text)
                }
                .accessibilityLabel("Quick entry")
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text("Next").aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                if board.rows.isEmpty {
                    Text("Nothing planned today").aomText(AOMFont.body, AOMColor.textGuide)
                        .frame(minHeight: AOMSize.rowDetail)
                } else {
                    ForEach(board.rows) { item in
                        AOMBoardRow(item: item, now: now, compact: true) { open(item) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text("Today").aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                AOMDayRibbonView(blocks: source.ribbon(now: now), nowHour: source.nowHour(now), mini: true)
            }
            HStack(spacing: AOMSpace.x2) {
                Button {
                    actions.close()
                    FocusSession.shared.startPlan()
                } label: { Label("Start Focus", systemImage: "moon.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button {
                    actions.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + AOMMenuBarPanelStyle.captureDelay) {
                        CaptureCoordinator.shared.captureArea()
                    }
                } label: { Label("Capture", systemImage: "viewfinder").frame(maxWidth: .infinity) }
                Button {
                    actions.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + AOMMenuBarPanelStyle.panelDelay) {
                        ClipboardPanelController.shared.toggle()
                    }
                } label: { Label("Clipboard", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
        }
        .onAppear {
            source.refresh()
            DispatchQueue.main.async { entryFocused = true }
        }
    }

    private func open(_ item: AOMBoardItem) {
        actions.close()
        switch item.kind {
        case .agent: AgentAlerts.shared.open(String(item.id.dropFirst("agent.".count)))
        case .focus: AppDelegate.current?.showMainWindow(on: .focus)
        case .event, .dday, .automation: AppDelegate.current?.showMainWindow(on: .home)
        }
    }
}

// MARK: - System

struct AOMSystemPage: View {
    let actions: AOMMenuBarPanelActions

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("System").aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
            // Meters every 2 s, only while this page is on screen.
            AOMPanelStatusCard(onOpenSystemTools: {
                actions.close()
                DispatchQueue.main.async { AppDelegate.current?.showMainWindow(on: .tools) }
            })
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
    /// A permission or setting is missing: an orange corner and the step in words.
    var needsStep = false
    var run: () -> Void
}

struct AOMToolsPage: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    let quickActions: [AOMMenuBarCraftPanel.QuickAction]
    @State private var layout = AOMTileLayout.load()
    @State private var editing = false
    @Environment(\.aomTilesEditing) private var startsEditing
    @StateObject private var monitor = SystemStatusMonitor()
    @ObservedObject private var clipboard = ClipboardStore.shared
    @ObservedObject private var warmth = DisplayWarmthController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                Text("Tools").aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                Spacer(minLength: 0)
                Button(editing ? "Done" : "Edit Controls…") { withAnimation(AOMMotion.quickCurve) { editing.toggle() } }
                    .buttonStyle(.borderless).font(AOMFont.callout)
            }
            grid
            if editing { gallery }
            if !quickActions.isEmpty, !editing {
                Text("Your Commands").aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2), count: 4), spacing: AOMSpace.x2) {
                    ForEach(quickActions) { action in
                        Button(action: action.onRun) {
                            VStack(spacing: AOMSpace.x1) {
                                Image(systemName: action.symbol).font(AOMFont.title)
                                Text(action.title).font(AOMFont.caption).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: AOMSize.tileUnit - AOMSpace.x3)
                            .background(RoundedRectangle(cornerRadius: AOMRadius.tile, style: .continuous)
                                .fill(AOMMenuBarPanelStyle.groupFill))
                        }
                        .buttonStyle(AOMPanelPressStyle(scale: 0.96))
                        .disabled(!action.isEnabled)
                        .help(action.fullTitle ?? action.title)
                    }
                }
            }
        }
        .onAppear {
            monitor.start()
            if startsEditing { editing = true }
        }
        .onDisappear { monitor.stop() }
        .onChange(of: layout) { _, value in
            value.save()
            DispatchQueue.main.async { actions.resized() }
        }
        .onChange(of: editing) { _, _ in DispatchQueue.main.async { actions.resized() } }
    }

    private var grid: some View {
        let placed = layout.placed()
        let rows = layout.rowCount
        let height = CGFloat(rows) * AOMSize.tileUnit + CGFloat(max(0, rows - 1)) * AOMSpace.tileGap
        return ZStack(alignment: .topLeading) {
            ForEach(placed, id: \.spec.id) { entry in
                let frame = AOMTileLayout.frame(column: entry.column, row: entry.row, size: entry.spec.size,
                                                unit: AOMSize.tileUnit, gap: AOMSpace.tileGap)
                AOMTileView(spec: entry.spec, state: state(entry.spec.id), editing: editing,
                            resize: { layout.resize(entry.spec.id) }, remove: { layout.remove(entry.spec.id) },
                            move: { layout.move(entry.spec.id, by: $0) })
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: AOMSize.menuPanelWidth - AOMSpace.x3 * 2, height: height, alignment: .topLeading)
        .animation(AOMMotion.quickCurve, value: layout)
    }

    /// Edit Controls: every tile not yet on the page, one click to add.
    private var gallery: some View {
        let missing = AOMTileLayout.available.filter { !layout.contains($0) }
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(missing.isEmpty ? "Every control is on the page" : "Add a control")
                .aomText(AOMFont.caption, AOMColor.textGuide)
            ForEach(missing, id: \.self) { id in
                let tile = state(id)
                Button { layout.add(id) } label: {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: "plus.circle.fill").foregroundStyle(AOMColor.success)
                        Image(systemName: tile.symbol).frame(width: AOMIcon.sidebarGlyph)
                        Text(tile.title).font(AOMFont.body)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: AOMSize.rowSingle)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add \(tile.title)")
            }
        }
    }

    // MARK: Tile states

    private func state(_ id: String) -> AOMTileState {
        switch id {
        case "memory":
            let memory = monitor.memory
            let percent = memory.map { $0.total > 0 ? Int(Double($0.used) / Double($0.total) * 100) : 0 }
            return AOMTileState(title: "Memory", subtitle: memory.map { "Pressure \($0.pressure.lowercased())" } ?? "Reading",
                                symbol: "memorychip", isOn: nil,
                                run: { close { AppDelegate.current?.showMainWindow(on: .tools) } })
                .with(value: percent.map { "\($0)%" })
        case "snap":
            let trusted = model.accessibilityTrusted
            return AOMTileState(title: "Drag to Snap",
                                subtitle: AOMPanelTileState.snap(engineOn: model.engineOn, trusted: trusted, on: model.snapping,
                                                                 areas: model.snapAreas, listening: model.snapListening),
                                symbol: "rectangle.split.2x2", isOn: model.engineOn && trusted && model.snapping,
                                needsStep: !trusted,
                                run: { trusted ? model.toggleSnapping() : { _ = AOMPermission.accessibility.openSettings() }() })
        case "saveCopies":
            let saving = clipboard.settings.enabled && !clipboard.paused && model.engineOn
            return AOMTileState(title: "Save Copies", subtitle: saving ? "On" : "Off", symbol: "doc.on.clipboard",
                                isOn: saving, needsStep: !clipboard.settings.enabled,
                                run: { clipboard.settings.enabled ? model.setClipboardSaving(!saving)
                                    : AOMModuleSwitches.openSettings(.clipboard) })
        case "captureArea":
            return AOMTileState(title: "Area", subtitle: "Capture", symbol: "viewfinder", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.captureDelay) { CaptureCoordinator.shared.captureArea() } })
        case "clipboard":
            return AOMTileState(title: "Clips", subtitle: "\(clipboard.entries.count) saved", symbol: "list.clipboard", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.panelDelay) { ClipboardPanelController.shared.toggle() } })
        case "warmth":
            return AOMTileState(title: "Warm", subtitle: warmth.isActive ? "On" : "Off",
                                symbol: warmth.isActive ? "sun.horizon.fill" : "sun.horizon", isOn: warmth.isActive,
                                run: { warmth.choose(warmth.isActive ? DisplayWarmth.neutralKelvin : DisplayWarmth.warmKelvin) })
        case "shelf":
            return AOMTileState(title: "Shelf", subtitle: "\(model.shelfCount) items", symbol: "tray", isOn: nil,
                                run: { close(after: AOMMenuBarPanelStyle.panelDelay) { FilesShelfPanelController.shared.show() } })
        case "keepAwake":
            return AOMTileState(title: "Awake", subtitle: model.keepAwakeRemaining ?? "Off", symbol: "cup.and.saucer",
                                isOn: model.keepAwake, run: { model.keepAwake ? model.stopAwake() : model.keepAwakeHour() })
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
                                symbol: model.micMuted ? "mic.slash.fill" : "mic", isOn: model.micMuted,
                                run: { MicMuteModule.toggleMute(); model.refresh() })
        case "recording":
            return AOMTileState(title: "Record", subtitle: model.recording ? AOMIslandModel.clock(model.recordingElapsed) : "Screen",
                                symbol: model.recording ? "stop.circle.fill" : "record.circle", isOn: model.recording,
                                run: { model.recording ? model.stopRecording()
                                    : close(after: AOMMenuBarPanelStyle.captureDelay) { ScreenRecordingService.shared.toggleRecording() } })
        default:
            return AOMTileState(title: id, subtitle: "", symbol: "questionmark", isOn: nil, run: {})
        }
    }

    private func close(after delay: TimeInterval = 0, _ work: @escaping () -> Void) {
        actions.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

private extension AOMTileState {
    /// The large tile's figure, when there is one.
    func with(value: String?) -> AOMTileState {
        var copy = self
        if let value { copy.title = "\(title) \(value)" }
        return copy
    }
}

/// One tile. 1×1 is a round key with its name under it; 2×1 a rounded
/// tile with its glyph, name and state; 2×2 puts the name and figure
/// large. On is the accent fill, off a grey one; a needed step adds an
/// orange corner. Pressed dips to 96 %; editing shows resize and remove.
struct AOMTileView: View {
    let spec: AOMTileSpec
    let state: AOMTileState
    let editing: Bool
    let resize: () -> Void
    let remove: () -> Void
    let move: (Int) -> Void

    private var on: Bool { state.isOn == true }

    var body: some View {
        Button(action: { if !editing { state.run() } }) { face }
            .buttonStyle(AOMPanelPressStyle(scale: 0.96))
            .overlay(alignment: .topTrailing) {
                if state.needsStep, !editing {
                    Circle().fill(AOMColor.warning).frame(width: AOMSize.islandDot, height: AOMSize.islandDot)
                        .padding(AOMSpace.x2)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topLeading) { if editing { badge("arrow.up.left.and.arrow.down.right", "Resize \(state.title)", resize) } }
            .overlay(alignment: .topTrailing) { if editing { badge("minus.circle.fill", "Remove \(state.title)", remove) } }
            .contextMenu {
                if editing {
                    Button("Move Earlier") { move(-1) }
                    Button("Move Later") { move(1) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.title)
            .accessibilityValue(state.needsStep ? "\(state.subtitle), needs a step" : state.subtitle)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Resize") { resize() }
    }

    @ViewBuilder private var face: some View {
        switch spec.size {
        case .unit:
            VStack(spacing: AOMSpace.x1) {
                Image(systemName: state.symbol)
                    .font(AOMFont.title)
                    .foregroundStyle(on ? Color.white : AOMColor.text)
                    .frame(width: AOMSize.tileUnit - AOMSpace.x6, height: AOMSize.tileUnit - AOMSpace.x6)
                    .background(Circle().fill(on ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill))
                Text(state.title).font(AOMFont.caption).foregroundStyle(AOMColor.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .wide:
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: state.symbol)
                    .font(AOMFont.body.weight(.semibold))
                    .foregroundStyle(on ? AOMColor.accent : AOMColor.text)
                    .frame(width: AOMSize.rowSingle, height: AOMSize.rowSingle)
                    .background(Circle().fill(on ? Color.white : AOMMenuBarPanelStyle.controlFill))
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.title).font(AOMFont.headline).lineLimit(1)
                    Text(state.subtitle).font(AOMFont.caption).lineLimit(1)
                        .foregroundStyle(on ? Color.white.opacity(0.85) : AOMColor.textGuide)
                }
                .foregroundStyle(on ? Color.white : AOMColor.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: AOMRadius.tile, style: .continuous)
                .fill(on ? AOMColor.accent : AOMMenuBarPanelStyle.groupFill))
        case .large:
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Image(systemName: state.symbol).font(AOMFont.title).foregroundStyle(on ? Color.white : AOMColor.text)
                Spacer(minLength: 0)
                Text(state.title).font(AOMFont.metricLarge).lineLimit(2).minimumScaleFactor(0.8)
                Text(state.subtitle).font(AOMFont.caption).lineLimit(1)
                    .foregroundStyle(on ? Color.white.opacity(0.85) : AOMColor.textGuide)
            }
            .foregroundStyle(on ? Color.white : AOMColor.text)
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: AOMRadius.tile, style: .continuous)
                .fill(on ? AOMColor.accent : AOMMenuBarPanelStyle.groupFill))
        }
    }

    private func badge(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(AOMFont.body.weight(.semibold))
                .foregroundStyle(Color.white, AOMColor.textSecondary)
                .frame(width: AOMSize.tokenHeight, height: AOMSize.tokenHeight)
                .background(Circle().fill(Color.black.opacity(0.55)))
        }
        .buttonStyle(.plain)
        .offset(x: symbol.hasPrefix("minus") ? AOMSpace.x1 : -AOMSpace.x1, y: -AOMSpace.x1)
        .help(label)
        .accessibilityLabel(label)
    }
}
