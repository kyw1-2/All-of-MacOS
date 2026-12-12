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

    var label: String {
        switch self {
        case .backlight: return "Backlight"
        case .combined: return "DDC + dimming"
        case .software: return "Software dimming"
        }
    }

    var detail: String {
        switch self {
        case .backlight: return "Adjusts the display’s backlight."
        case .combined: return "Below 10%, software dimming extends the monitor’s range."
        case .software: return "Dims the image down to 10%, not the backlight."
        }
    }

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

    func invalidation(since old: Self) -> String? {
        if path != old.path {
            return "Brightness control changed from \(old.path.label) to \(path.label). Draft cleared."
        }
        if level != old.level {
            if level == nil { return "Brightness unavailable. Draft cleared. Check the connection." }
            return "Brightness changed elsewhere. Draft cleared. Review the level and try again."
        }
        return nil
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

    mutating func reload(parametersChanged: Bool) {
        // A reconnect can send several notifications in quick succession.
        cleared = parametersChanged && (cleared || hasEdits)
        edited.removeAll()
        generation = UUID()
    }
}

struct DisplayWorkspace: View {
    @ObservedObject private var preview = DisplayPreview.shared
    @State private var screens: [DisplayWorkspaceScreen]?
    @State private var first: CGDirectDisplayID?
    @State private var drafts = DisplayDraftState()
    @State private var confirmRefresh = false

    private func reload(parametersChanged: Bool = false) {
        confirmRefresh = false
        drafts.reload(parametersChanged: parametersChanged)
        screens = DisplayWorkspaceScreen.read()
        first = nil
        preview.checkSource()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if let screens {
                AOMSectionTitle("Connected Displays", detail: DisplayWorkspaceScreen.summary(screens)) {
                    Button {
                        if drafts.hasEdits { confirmRefresh = true } else { reload() }
                    } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .controlSize(.small)
                        .help("Read connected displays again and discard brightness drafts")
                }
                .confirmationDialog("Discard brightness drafts?", isPresented: $confirmRefresh) {
                    Button("Discard and Refresh", role: .destructive) { reload() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Refreshing clears unsaved brightness changes on all displays.")
                }
                if screens.isEmpty {
                    AOMInlineEmpty(symbol: "display", message: "Reconnect your display, then refresh.")
                }
                if drafts.cleared {
                    HStack {
                        Label("Display setup changed. Unapplied brightness drafts were cleared.", systemImage: "info.circle")
                            .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: AOMSpace.x1)
                        Button("Dismiss") { drafts.cleared = false }
                    }
                }
                if let issue = preview.issue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let ordered = DisplayWorkspaceScreen.showingFirst(first, in: screens)
                if screens.count > 1, let top = ordered.first {
                    DisplayArrangementNavigator(screens: screens, first: top.id) { first = $0 }
                }
                let revision = drafts.generation
                ForEach(ordered) { screen in
                    DisplayWorkspaceRow(screen: screen, preview: preview,
                                        previewName: screens.first { $0.id == preview.source }?.title) { edited in
                        drafts.mark(screen.id, edited: edited, generation: revision)
                    }
                    .id(revision.uuidString + screen.target.id + String(screen.id))
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Reading displays")
            }
        }
        .onAppear { if screens == nil { reload() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            reload(parametersChanged: true)
        }
    }
}

private struct DisplayWorkspaceRow: View {
    let screen: DisplayWorkspaceScreen
    @ObservedObject var preview: DisplayPreview
    let previewName: String?
    let onEdit: (Bool) -> Void
    @State private var mode: DisplayModeOption?
    @State private var baseline = DisplayBrightnessReading(path: .backlight, level: nil)
    @State private var draft: Double = 100
    @State private var applying = false
    @State private var awaitingControls = false
    @State private var problem: String?
    private var target: DisplayTarget { screen.target }
    private var id: CGDirectDisplayID { target.displayID }
    private var path: DisplayBrightnessPath { baseline.path }
    private var percent: Int { Int(draft.rounded()) }
    private var changed: Bool { baseline.level.map { $0 != percent } ?? false }
    private var discovering: Bool { !target.isBuiltIn && MonitorControls.shared.discoveryPending(id) }

    private func reset(to reading: DisplayBrightnessReading) {
        baseline = reading
        draft = Double(reading.level ?? 100)
    }

    private func read(afterDiscovery: Bool = false) {
        guard !applying, !afterDiscovery || !target.isBuiltIn else { return }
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
        let latest = DisplayBrightnessReading.read(target)
        if afterDiscovery && latest == baseline { return }
        if changed {
            guard let message = latest.invalidation(since: baseline) else { return }
            problem = message
        }
        reset(to: latest)
    }

    private func apply() {
        guard changed, !applying else { return }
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
        DisplayControlService.setCombinedBrightness(id, Float(percent) / 100) { ok in
            DispatchQueue.main.async {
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
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            header
            if let mode {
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
            brightness
            if let problem {
                HStack(spacing: AOMSpace.x2) {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: AOMSpace.x1)
                    readAgain
                }
            }
            Divider()
            livePreview
        }
        // 7.46: a display is an object of its own (Paste's card), not a card
        // of groups laid over the page.
        .padding(AOMSpace.x3)
        .aomObjectCard()
        .onAppear { read() }
        .onChange(of: changed && !applying) { _, edited in onEdit(edited) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            read()
        }
        .onReceive(NotificationCenter.default.publisher(for: DisplayMediaKeys.controlsDiscovered)) { _ in
            read(afterDiscovery: true)
        }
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
            DisplayMenu.present(target)
            read()
        } label: {
            Label("Display Controls", systemImage: "slider.horizontal.3")
        }
        .fixedSize()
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
            problem = nil
            read()
        }
        .disabled(applying)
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
            if awaitingControls {
                HStack(spacing: AOMSpace.x2) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Checking brightness controls").font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                }
            } else if let saved = baseline.level {
                HStack(spacing: AOMSpace.x2) {
                    Slider(value: $draft, in: Double(path.minimum * 100)...100, step: 1) {
                        Text("Brightness for \(screen.title)")
                    }
                    .labelsHidden()
                    .accessibilityLabel("Brightness for \(screen.title), \(path.label)")
                    .accessibilityValue(changed ? "Draft \(percent) percent, last known \(saved) percent" : "\(percent) percent")
                    .accessibilityHint("Choose Apply to change the display.")
                    .disabled(applying)
                    if applying {
                        ProgressView().controlSize(.small).accessibilityLabel("Applying brightness")
                    } else {
                        Button("Revert") { draft = Double(saved); problem = nil }
                            .disabled(!changed)
                            .accessibilityLabel("Revert brightness draft for \(screen.title)")
                        Button("Apply", action: apply).disabled(!changed)
                            .accessibilityLabel("Apply \(percent) percent brightness to \(screen.title)")
                    }
                }
                if path != .backlight {
                    Text(path.detail).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
            } else if problem == nil {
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
            if !awaitingControls {
                Text(path.label).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .help(path.detail)
            }
        }
    }

    @ViewBuilder private var comparison: some View {
        if let value = baseline.comparison(draft: percent) {
            Text(value).font(AOMFont.metric)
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
            if preview.source == id {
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
            }
        }
    }

    private var previewDetail: String {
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
