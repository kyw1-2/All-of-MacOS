import AOMCore
import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// The display hardware may become available after DDC discovery. Never apply
/// a draft made for software dimming to a newly discovered backlight.
enum DisplayBrightnessPath: Equatable {
    case backlight, combined, software

    static func resolve(builtIn: Bool, native: Bool, ddc: Bool) -> Self {
        if !builtIn && ddc { return .combined }
        if native || ddc { return .backlight }
        return .software
    }

    static func current(_ target: DisplayTarget) -> Self {
        resolve(builtIn: target.isBuiltIn,
                native: DisplayControlService.hasNativeBrightness(target.displayID),
                ddc: MonitorControls.shared.level(target.displayID, .brightness) != nil)
    }

    var minimum: Float { self == .software ? 0.1 : 0 }

    var label: String { aomLabelMetadata.label }

    private var aomLabelMetadata: (label: String, detail: String) {
        switch self {
        case .backlight: return ("Backlight", "Adjusts the display’s backlight.")
        case .combined: return ("DDC + dimming", "Below 10%, software dimming extends the monitor’s range.")
        case .software: return ("Software dimming", "Dims the image down to 10%, not the backlight.")
        }
    }

    var rangeLabel: String { self == .software ? "10–100%" : "0–100%" }

    var detail: String { aomLabelMetadata.detail }

    func percent(_ level: Float?) -> Int? {
        guard let level else { return self == .software ? 100 : nil }
        guard level.isFinite else { return nil }
        return Int((max(minimum, min(level, 1)) * 100).rounded())
    }
}

/// This is AOM's last known level, not a promise of a new DDC hardware
/// read-back. A changed control path invalidates even a numerically equal draft.
struct DisplayBrightnessReading: Equatable {
    let path: DisplayBrightnessPath
    let level: Int?

    static func read(_ target: DisplayTarget) -> Self {
        let path = DisplayBrightnessPath.current(target)
        return Self(path: path, level: path.percent(DisplayControlService.combinedBrightness(target.displayID)))
    }

    /// A wake can repopulate the DDC cache without changing the route.
    /// Native and software levels are not populated by that discovery.
    func needsDiscoveryRead(_ discovered: DisplayBrightnessPath) -> Bool {
        discovered == .combined || discovered != path
    }

    /// 9.3.1: macOS moves a backlight by itself with the light in the room. A
    /// step of a few percent is no reason to refuse the level just chosen.
    static let roomLight = 3

    func invalidation(since old: Self) -> String? {
        if path != old.path {
            return "Brightness control changed from \(old.path.label) to \(path.label). Draft cleared."
        }
        if let level, let last = old.level, path == .backlight, abs(level - last) <= Self.roomLight { return nil }
        if level != old.level {
            if level == nil { return "Brightness unavailable. Draft cleared. Check the connection." }
            return "Brightness changed elsewhere. Draft cleared. Review the level and try again."
        }
        return nil
    }

    /// What was asked for beside what the display reports, when they differ
    /// by more than rounding (9.0-t).
    func shortfall(asked: Int) -> String? {
        guard let level, abs(level - asked) > 1 else { return nil }
        return "Asked for \(asked)%; the display reports \(level)%."
    }

    func comparison(draft: Int) -> String? {
        guard let level else { return nil }
        return level == draft ? "\(level)%" : "Last known \(level)% → Draft \(draft)%"
    }
}

/// Track only unapplied edits. A late callback from a removed row must not
/// mark a replacement display dirty when macOS reuses a display ID.
struct DisplayDraftState {
    private(set) var generation = UUID()
    private var edited = Set<CGDirectDisplayID>()
    var cleared = false

    var hasEdits: Bool { !edited.isEmpty }

    mutating func mark(_ id: CGDirectDisplayID, edited value: Bool, generation revision: UUID) {
        guard generation == revision else { return }
        if value { edited.insert(id) } else { edited.remove(id) }
    }

    mutating func reload(parametersChanged: Bool, retaining retained: Set<CGDirectDisplayID> = []) {
        // A reconnect can send several notifications in quick succession.
        cleared = parametersChanged && (cleared || !edited.isSubset(of: retained))
        edited.formIntersection(retained)
        generation = UUID()
    }
}

/// A display name is only a label. An old slider must never attach to a
/// replacement panel or to a new Core Graphics assignment after a reconnect.
struct DisplayWorkspaceKey: Hashable {
    let uuid: String
    let displayID: CGDirectDisplayID
    let builtIn: Bool

    init(_ screen: DisplayWorkspaceScreen) {
        uuid = screen.target.id
        displayID = screen.id
        builtIn = screen.target.isBuiltIn
    }
}

/// Page-local lifetime. Row editors survive selection, category and search
/// changes. A removed editor cannot write back to a new editor for the same ID.
@MainActor
final class DisplayWorkspaceSession: ObservableObject {
    let preview: Bool
    @Published private(set) var screens: [DisplayWorkspaceScreen]?
    @Published private(set) var selection: DisplayWorkspaceKey?
    @Published var drafts = DisplayDraftState()
    private var editors = [DisplayWorkspaceKey: DisplayBrightnessEditor]()

    init(preview: Bool) { self.preview = preview }

    var selectedScreen: DisplayWorkspaceScreen? {
        screens?.first { DisplayWorkspaceKey($0) == selection }
    }

    func editor(for screen: DisplayWorkspaceScreen) -> DisplayBrightnessEditor? {
        editors[DisplayWorkspaceKey(screen)]
    }

    func select(_ screen: DisplayWorkspaceScreen) {
        let key = DisplayWorkspaceKey(screen)
        guard editors[key] != nil else { return }
        selection = key
    }

    func reconcile(_ next: [DisplayWorkspaceScreen], discardDrafts: Bool = false) {
        let keys = Set(next.map(DisplayWorkspaceKey.init))
        let keep = editors.filter { keys.contains($0.key) && (!discardDrafts || $0.value.applying) }
        drafts.reload(parametersChanged: !discardDrafts, retaining: Set(keep.keys.map(\.displayID)))
        let revision = drafts.generation
        editors = keep
        for screen in next {
            let key = DisplayWorkspaceKey(screen)
            let editor = keep[key] ?? DisplayBrightnessEditor(target: screen.target, preview: preview)
            editor.onEdit = { [weak self] edited in
                self?.drafts.mark(screen.id, edited: edited, generation: revision)
            }
            editors[key] = editor
        }
        if selection.map({ keys.contains($0) }) != true {
            selection = (next.first(where: \.isMain) ?? next.first).map(DisplayWorkspaceKey.init)
        }
        screens = next
    }

    func reload(discardDrafts: Bool = false) {
        if preview {
            #if DEBUG || AOM_INTERNAL_PREVIEWS
            let samples = AOMDisplayPreviewSamples.pair()
            let next = samples.enumerated().map { index, sample in
                DisplayWorkspaceScreen(target: sample.target, number: index + 1,
                    bounds: CGRect(x: CGFloat(index) * 1920, y: 0, width: 1920, height: 1080),
                    isMain: index == 0, mirrored: false)
            }
            let initial = screens == nil
            reconcile(next, discardDrafts: discardDrafts)
            for (index, screen) in next.enumerated() {
                guard let editor = editor(for: screen), editor.mode == nil else { continue }
                editor.mode = samples[index].mode
                editor.receive(DisplayBrightnessReading(path: index == 0 ? .combined : .software,
                                                         level: index == 0 ? 54 : 80))
                if initial && index == 0 { editor.draft = 72 }
            }
            #endif
            return
        }
        reconcile(DisplayWorkspaceScreen.read(), discardDrafts: discardDrafts)
        readAll()
    }

    func readAll(afterDiscovery: Bool = false) {
        guard !preview else { return }
        for editor in editors.values { editor.read(afterDiscovery: afterDiscovery) }
    }
}

struct DisplayWorkspace: View {
    @ObservedObject var session: DisplayWorkspaceSession
    @ObservedObject private var preview = DisplayPreview.shared
    @State private var confirmRefresh = false
    /// 9.2 (re-review 09-23): a page behind another one reads nothing. What it
    /// missed is read when it comes back.
    @State private var isShown = false
    @State private var needsReload = true

    private func reload(discardDrafts: Bool = false) {
        needsReload = false
        confirmRefresh = false
        session.reload(discardDrafts: discardDrafts)
        if !session.preview { preview.checkSource() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if let screens = session.screens {
                AOMSectionTitle("Connected Displays", detail: DisplayWorkspaceScreen.summary(screens)) {
                    Button {
                        if session.drafts.hasEdits { confirmRefresh = true } else { reload() }
                    } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .help("Read displays again. You’ll be asked before discarding drafts.")
                }
                .confirmationDialog("Discard brightness drafts?", isPresented: $confirmRefresh) {
                    Button("Discard and Refresh", role: .destructive) { reload(discardDrafts: true) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Refreshing clears unsaved brightness changes on all displays.")
                }
                if screens.isEmpty {
                    AOMInlineEmpty(symbol: "display", message: "No display was found. Reconnect it, then refresh.",
                                   actionTitle: "Refresh") { reload() }
                }
                if session.drafts.cleared {
                    HStack {
                        Label("A display changed. Its unsent brightness draft was cleared.", systemImage: "info.circle")
                            .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: AOMSpace.x1)
                        Button("Dismiss") { session.drafts.cleared = false }
                    }
                }
                if let issue = preview.issue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let selected = session.selectedScreen, let editor = session.editor(for: selected) {
                    if screens.count > 1 {
                        navigator(screens, selected: selected)
                    }
                    DisplayWorkspaceRow(screen: selected, editor: editor, preview: preview,
                                        previewName: screens.first { $0.id == preview.source }?.title)
                        .id(DisplayWorkspaceKey(selected))
#if DEBUG || AOM_INTERNAL_PREVIEWS
                        .aomPreviewSection("display.draft", [
                            "sample": session.preview, "count": screens.count,
                            "selected": selected.number ?? 0, "hasDraft": session.drafts.hasEdits
                        ])
#endif
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Reading displays")
            }
        }
        .aomPageLifecycle(onActivate: {
            isShown = true
            if needsReload { reload() } else { session.readAll() }
        }, onDeactivate: { isShown = false })
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            if isShown { reload() } else { needsReload = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isShown { session.readAll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: DisplayMediaKeys.controlsDiscovered)) { _ in
            if isShown { session.readAll(afterDiscovery: true) }
        }
    }

    private func navigator(_ screens: [DisplayWorkspaceScreen], selected: DisplayWorkspaceScreen) -> some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            if DisplayWorkspaceScreen.layout(screens, in: CGSize(width: 224, height: 124)) != nil {
                DisplayArrangementNavigator(screens: screens, first: selected.id) { id in
                    if let screen = screens.first(where: { $0.id == id }) { session.select(screen) }
                }
                .frame(width: 224)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                ForEach(screens) { screen in
                    if let editor = session.editor(for: screen) {
                        DisplayChoice(screen: screen, editor: editor, selected: selected.id == screen.id,
                                      action: { session.select(screen) })
                            .id(DisplayWorkspaceKey(screen))
                    }
                }
            }
        }
    }
}

/// A two-line device list, not a second set of controls. Duplicate names have
/// stable numbers for this arrangement and keep independent drafts.
private struct DisplayChoice: View {
    let screen: DisplayWorkspaceScreen
    @ObservedObject var editor: DisplayBrightnessEditor
    let selected: Bool
    let action: () -> Void
    @FocusState private var focused: Bool

    private var state: String {
        if editor.applying { return "Applying…" }
        if editor.awaitingControls { return "Checking…" }
        if editor.problem != nil { return "Check level" }
        if editor.changed { return "Draft \(editor.percent)%" }
        return editor.baseline.level.map { "Last known \($0)%" } ?? "Unavailable"
    }

    private var detail: String {
        let place = screen.isMain ? "Main" : (screen.target.isBuiltIn ? "Built-in" : "External")
        if editor.awaitingControls { return place }
        return AOMMeta.phrase([place, editor.baseline.path.label])
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AOMColor.accent : AOMColor.textSecondary)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(screen.title).font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                Spacer(minLength: AOMSpace.x1)
                Text(state).font(AOMFont.callout.monospacedDigit())
                    .foregroundStyle(editor.problem == nil ? AOMColor.text : AOMColor.warningText)
                    .fixedSize()
            }
            .padding(AOMSpace.x2)
            .aomObjectCard(selected: selected)
            .aomFocusRing(focused, radius: AOMRadius.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focused)
        .accessibilityLabel(screen.title)
        .accessibilityValue(AOMMeta.phrase([detail, state]))
        .accessibilityAddTraits(.aomSelected(selected))
        .accessibilityHint("Inspect this display without applying changes.")
        .help(AOMMeta.phrase([screen.title, detail, state]))
    }
}

@MainActor
final class DisplayBrightnessEditor: ObservableObject {
    let target: DisplayTarget
    let preview: Bool
    var onEdit: ((Bool) -> Void)?
    @Published var mode: DisplayModeOption?
    @Published private(set) var baseline = DisplayBrightnessReading(path: .backlight, level: nil)
    @Published var draft: Double = 100 { didSet { reportEdit() } }
    @Published private(set) var applying = false { didSet { reportEdit() } }
    @Published private(set) var awaitingControls = false
    @Published var problem: String?
    private var reportedEdit = false

    init(target: DisplayTarget, preview: Bool) {
        self.target = target
        self.preview = preview
    }

    private var id: CGDirectDisplayID { target.displayID }
    var path: DisplayBrightnessPath { baseline.path }
    var percent: Int { Int(draft.rounded()) }
    var changed: Bool { baseline.level.map { $0 != percent } ?? false }
    private var discovering: Bool { !target.isBuiltIn && MonitorControls.shared.discoveryPending(id) }

    private func reportEdit() {
        let edited = changed && !applying
        guard edited != reportedEdit else { return }
        reportedEdit = edited
        onEdit?(edited)
    }

    private func reset(to reading: DisplayBrightnessReading) {
        baseline = reading
        draft = Double(reading.level ?? 100)
    }

    func read(afterDiscovery: Bool = false) {
        guard !preview, !applying, !afterDiscovery || !target.isBuiltIn else { return }
        guard DisplayControlService.displayUUID(id) == target.id, CGDisplayIsActive(id) != 0 else {
            awaitingControls = false
            mode = nil
            reset(to: DisplayBrightnessReading(path: path, level: nil))
            problem = "Display changed. Refresh and try again."
            return
        }
        if !afterDiscovery { mode = DisplayControlService.currentMode(id) }
        // Wake clears every cache first. Do not reinterpret a missing result
        // as software dimming just because a different monitor is ready.
        guard !discovering else { awaitingControls = true; return }
        if afterDiscovery && !awaitingControls && !baseline.needsDiscoveryRead(.current(target)) { return }
        awaitingControls = false
        receive(DisplayBrightnessReading.read(target))
    }

    /// Revalidate in place. Equal readings keep the draft; a changed path or
    /// level clears only this editor, even while another screen is selected.
    func receive(_ latest: DisplayBrightnessReading) {
        if latest == baseline { return }
        if changed {
            guard let message = latest.invalidation(since: baseline) else { return }
            problem = message
        }
        reset(to: latest)
    }

    func apply() {
        guard !preview, changed, !applying, !awaitingControls else { return }
        guard !discovering else { awaitingControls = true; return }
        guard DisplayControlService.displayUUID(id) == target.id, CGDisplayIsActive(id) != 0 else {
            problem = "Display changed. Refresh and try again."
            return
        }
        let latest = DisplayBrightnessReading.read(target)
        if let message = latest.invalidation(since: baseline) {
            reset(to: latest)
            problem = message
            return
        }
        applying = true
        problem = nil
        let asked = percent
        DisplayControlService.setCombinedBrightness(id, Float(asked) / 100) { [weak self] ok in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                applying = false
                guard DisplayControlService.displayUUID(id) == target.id, CGDisplayIsActive(id) != 0 else { return }
                guard !discovering else {
                    awaitingControls = true
                    if !ok { problem = "Brightness wasn’t confirmed. Check the level before retrying." }
                    return
                }
                let result = DisplayBrightnessReading.read(target)
                reset(to: result)
                if result.path != latest.path {
                    problem = "Brightness control changed from \(latest.path.label) to \(result.path.label). Check the level."
                } else if !ok {
                    problem = "Couldn’t apply brightness. Check the connection and read the level again."
                } else {
                    problem = result.shortfall(asked: asked)
                }
            }
        }
    }
}

private struct DisplayWorkspaceRow: View {
    let screen: DisplayWorkspaceScreen
    @ObservedObject var editor: DisplayBrightnessEditor
    @ObservedObject var preview: DisplayPreview
    let previewName: String?
    private var target: DisplayTarget { screen.target }
    private var id: CGDirectDisplayID { screen.id }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            header
            Divider()
            brightness
            if let problem = editor.problem {
                HStack(spacing: AOMSpace.x2) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: AOMSpace.x1)
                    readAgain
                }
            }
            Divider()
            if let mode = editor.mode {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x4) { modeReadings(mode) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: AOMSpace.x2) { modeReadings(mode) }
                }
            } else {
                Text("Display mode unavailable. Refresh to check again.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
            }
            Divider()
            livePreview
        }
        // 7.46: a display is an object of its own (Paste's card), not a card
        // of groups laid over the page.
        .padding(AOMSpace.x3)
        .aomObjectCard()
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x2) {
                displayName
                displayStatus
                Spacer(minLength: AOMSpace.x1)
                displayControls
            }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                displayName
                HStack(spacing: AOMSpace.x2) {
                    displayStatus
                    Spacer(minLength: AOMSpace.x1)
                    displayControls
                }
            }
        }
    }

    private var displayName: some View {
        Label(screen.title, systemImage: target.isBuiltIn ? "laptopcomputer" : "display")
            .font(AOMFont.pageStatus)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var displayStatus: some View {
        if screen.isMain { AOMStatusPill("Main", symbol: "star.fill") }
        if screen.mirrored { AOMStatusPill("Mirroring", symbol: "rectangle.on.rectangle") }
    }

    private var displayControls: some View {
        Button {
            guard !editor.preview, DisplayControlService.displayUUID(id) == target.id, CGDisplayIsActive(id) != 0 else {
                editor.problem = "Display changed. Refresh and try again."
                return
            }
            DisplayMenu.present(target)
            editor.read()
        } label: {
            Label("Display Controls", systemImage: "slider.horizontal.3")
        }
        .fixedSize()
        .disabled(editor.preview || editor.applying)
        .accessibilityLabel("Display controls for \(screen.title)")
        .help("Resolution, refresh rate and monitor controls for \(screen.title)")
    }

    @ViewBuilder
    private func modeReadings(_ mode: DisplayModeOption) -> some View {
        reading("Looks like", "\(mode.pointWidth) × \(mode.pointHeight) pt")
        reading(mode.isHiDPI ? "Rendered at HiDPI" : "Rendered at", "\(mode.pixelWidth) × \(mode.pixelHeight) px")
        reading("Refresh rate", DisplayModeOption.rateText(mode.refreshRate))
    }

    private func reading(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text(title).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            Text(value).font(AOMFont.metric)
        }
        .accessibilityElement(children: .combine)
    }

    private var readAgain: some View {
        let source = "Uses macOS or AOM’s cached DDC level. It doesn’t measure the monitor’s output."
        return Button("Read Again") {
            editor.problem = nil
            editor.read()
        }
        .disabled(editor.applying)
        .help(source)
        .accessibilityLabel("Read brightness again for \(screen.title)")
        .accessibilityHint(source)
    }

    private var brightness: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    brightnessHeading
                    Spacer(minLength: AOMSpace.x1)
                    comparison
                }
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    brightnessHeading
                    comparison
                }
            }
            if editor.awaitingControls {
                HStack(spacing: AOMSpace.x2) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Checking brightness controls").font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                }
            } else if let saved = editor.baseline.level {
                HStack(spacing: AOMSpace.x2) {
                    Slider(value: $editor.draft, in: Double(editor.path.minimum * 100)...100, step: 1) {
                        Text("Brightness for \(screen.title)")
                    }
                    .labelsHidden()
                    .accessibilityLabel("Brightness for \(screen.title), \(editor.path.label)")
                    .accessibilityValue(editor.changed ? "Draft \(editor.percent) percent, last known \(saved) percent" : "\(editor.percent) percent")
                    .accessibilityHint("Range \(editor.path.rangeLabel). Choose Apply to change this display.")
                    .disabled(editor.applying)
                    if editor.applying {
                        ProgressView().controlSize(.small).accessibilityLabel("Applying brightness")
                    } else {
                        Button("Revert") { editor.draft = Double(saved); editor.problem = nil }
                            .disabled(!editor.changed)
                            .accessibilityLabel("Revert brightness draft for \(screen.title)")
                        Button("Apply", action: editor.apply).disabled(!editor.changed || editor.preview)
                            .accessibilityLabel("Apply \(editor.percent) percent brightness to \(screen.title)")
                    }
                }
                HStack(spacing: AOMSpace.x2) {
                    Text(editor.path.rangeLabel).monospacedDigit().fixedSize()
                    Text(editor.path.detail).fixedSize(horizontal: false, vertical: true)
                }
                .aomText(AOMFont.caption, AOMColor.textGuide)
            } else if editor.problem == nil {
                HStack {
                    Text("Couldn’t read the backlight.")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                    readAgain
                }
            }
        }
    }

    private var brightnessHeading: some View {
        HStack(spacing: AOMSpace.x2) {
            Label("Brightness", systemImage: "sun.max").font(AOMFont.headline)
            if !editor.awaitingControls {
                Text(editor.path.label).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .help(editor.path.detail)
            }
        }
    }

    @ViewBuilder private var comparison: some View {
        if !editor.awaitingControls, let value = editor.baseline.comparison(draft: editor.percent) {
            Text(editor.changed ? value : "Last known \(value)").font(AOMFont.metric)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }

    private var livePreview: some View {
        HStack(spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Label("Picture in Picture", systemImage: "pip").font(AOMFont.headline)
                Text(previewDetail).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AOMSpace.x1)
            if editor.preview {
                Button("Start Preview") {}.disabled(true)
            } else if preview.source == id {
                if preview.ready {
                    Toggle("Click Through", isOn: $preview.passThrough).toggleStyle(.checkbox)
                        .help("Send clicks to the window behind the preview")
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Starting preview")
                }
                Button(preview.ready ? "Stop Preview" : "Cancel Preview") { preview.stop() }
                    .fixedSize()
            } else if preview.source == nil {
                Button("Start Preview") { preview.start(target) }
                    .fixedSize()
                    .accessibilityLabel("Start preview of \(screen.title)")
                    .help("Preview \(screen.title). Requires Screen Recording permission.")
            } else {
                Button(preview.ready ? "Stop Preview" : "Cancel Preview") { preview.stop() }
                    .fixedSize()
                    .accessibilityLabel("\(preview.ready ? "Stop" : "Cancel") preview of \(previewName ?? "the other display")")
            }
        }
    }

    private var previewDetail: String {
        if editor.preview { return "Excludes AOM windows and audio." }
        if preview.source == id {
            if !preview.ready { return "Starting a silent preview…" }
            return preview.passThrough ? "Live. Stop here while clicks pass through." : "Live. Close the window to stop."
        }
        if let previewName { return "Stop the preview of \(previewName) first." }
        return "Excludes AOM windows and audio."
    }
}

/// One explicit, silent preview. A new stream owns a fresh ticket even if
/// the same display is chosen again during a permission prompt.
@MainActor
final class DisplayPreview: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = DisplayPreview()
    @Published private(set) var source: CGDirectDisplayID?
    @Published private(set) var ready = false
    @Published private(set) var issue: String?
    @Published var passThrough = false {
        didSet { panel?.ignoresMouseEvents = passThrough }
    }
    private var ticket = UUID()
    private var identity: String?
    private var panel: NSPanel?
    private var capture: PinnedWindowCapture?
    private var startup: Task<Void, Never>?

    func start(_ target: DisplayTarget) {
        guard source == nil else { return }
        issue = nil
        let key = UUID()
        ticket = key
        source = target.displayID
        identity = target.id
        NotificationCenter.default.addObserver(self, selector: #selector(checkSource),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        startup = Task { [weak self] in
            guard let self, key == ticket else { return }
            do {
                let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard key == ticket else { return }
                guard let display = available.displays.first(where: { $0.displayID == target.displayID }),
                      DisplayControlService.displayUUID(display.displayID) == target.id,
                      display.width > 0, display.height > 0,
                      let owner = available.applications.first(where: { $0.processID == ProcessInfo.processInfo.processIdentifier })
                else { stop("Can’t isolate this screen. Check the display and refresh."); return }
                let filter = SCContentFilter(display: display, excludingApplications: [owner], exceptingWindows: [])
                let stream = PinnedWindowCapture(filter: filter)
                capture = stream
                stream.onFailure = { [weak self] _ in
                    guard let self, key == self.ticket else { return }
                    self.stop("Preview stopped. Check Screen Recording permission and reconnect the display.")
                }
                let size = DisplayPreviewSize.fit(width: display.width, height: display.height)
                stream.request(.init(width: size.width, height: size.height, fps: 24))
                try await stream.waitForStart()
                guard key == ticket else { return }
                let frame = NSRect(x: 0, y: 0, width: CGFloat(size.width) / 2, height: CGFloat(size.height) / 2)
                let window = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.title = target.name + " · Live Preview"
                window.level = .floating
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                window.isMovableByWindowBackground = true
                window.hidesOnDeactivate = false
                window.contentAspectRatio = frame.size
                let surface = NSView(frame: frame)
                surface.layer = stream.videoLayer
                surface.wantsLayer = true
                window.contentView = surface
                window.delegate = self
                panel = window
                window.center()
                window.orderFrontRegardless()
                ready = true
            } catch {
                if key == ticket { stop("Can’t start preview. Allow Screen Recording for All of MacOS and try again.") }
            }
        }
    }

    @objc func stopFromMenu(_ sender: NSMenuItem) { stop() }

    @objc func checkSource() {
        guard let source else { return }
        if CGDisplayIsActive(source) == 0 || DisplayControlService.displayUUID(source) != identity {
            stop("Preview stopped because the display disconnected.")
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        panel = nil
        stop()
    }

    func stop(_ message: String? = nil) {
        ticket = UUID()
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        startup?.cancel()
        startup = nil
        capture?.close()
        capture = nil
        panel?.delegate = nil
        panel?.close()
        panel = nil
        passThrough = false
        ready = false
        source = nil
        identity = nil
        issue = message
    }
}

enum DisplayPreviewSize {
    static func fit(width: Int, height: Int) -> (width: Int, height: Int) {
        let scale = min(1.0, 960.0 / Double(max(1, width)), 720.0 / Double(max(1, height)))
        func even(_ value: Int) -> Int { max(2, Int(Double(max(1, value)) * scale) / 2 * 2) }
        return (even(width), even(height))
    }
}
