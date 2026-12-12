import AOMCore
import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// Exposes the same per-display controls as the status menu, with an explicit
/// target, a reviewable brightness draft and the live display preview.
struct DisplayWorkspace: View {
    @ObservedObject private var preview = DisplayPreview.shared
    @State private var screens = DisplayControlService.displays()
    @State private var generation = UUID()

    private func reload() {
        screens = DisplayControlService.displays()
        generation = UUID()
        preview.checkSource()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSectionTitle("Connected Displays", detail: "\(screens.count) active") {
                Button { reload() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .controlSize(.small)
            }
            if screens.isEmpty {
                Text("No active display found. Reconnect a display and refresh.")
            }
            ForEach(screens, id: \.displayID) { screen in
                DisplayWorkspaceRow(target: screen, preview: preview)
                    .id(generation.uuidString + screen.id + String(screen.displayID))
            }
            if let issue = preview.issue {
                Text(issue).font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
            }
            Text("Preview excludes AOM windows and audio.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .help("Close the preview to stop capture. With Click Through on, use Displays › Stop Display Preview.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in reload() }
    }
}

private struct DisplayWorkspaceRow: View {
    let target: DisplayTarget
    @ObservedObject var preview: DisplayPreview
    @State private var level: Float = 1
    @State private var saved: Float = 1
    @State private var applying = false
    @State private var problem: String?
    private var id: CGDirectDisplayID { target.displayID }
    private var channel: String {
        if DisplayControlService.hasNativeBrightness(id) { return "Backlight" }
        if MonitorControls.shared.level(id, .brightness) != nil { return "DDC + dimming" }
        return "Software dimming"
    }

    private func read() {
        saved = DisplayControlService.combinedBrightness(id) ?? 1
        level = saved
    }

    private func apply() {
        guard !applying, DisplayControlService.displayUUID(id) == target.id, CGDisplayIsActive(id) != 0 else {
            problem = "Display changed. Refresh and try again."
            return
        }
        applying = true
        problem = nil
        DisplayControlService.setCombinedBrightness(id, level) { ok in
            DispatchQueue.main.async {
                applying = false
                guard DisplayControlService.displayUUID(id) == target.id else { return }
                read()
                if !ok { problem = "Couldn’t apply brightness. Check the connection and refresh." }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: target.isBuiltIn ? "laptopcomputer" : "display")
                    .font(AOMFont.title).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(target.name + (id == CGMainDisplayID() ? " · Main" : "")).font(AOMFont.headline)
                    if let mode = DisplayControlService.currentMode(id) {
                        Text("\(mode.pointWidth) × \(mode.pointHeight) pt  ·  \(mode.pixelWidth) × \(mode.pixelHeight) px  ·  \(DisplayModeOption.rateText(mode.refreshRate))" + (mode.isHiDPI ? "  ·  HiDPI" : ""))
                            .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    }
                }
                Spacer(minLength: AOMSpace.x2)
                Button("Controls…") { DisplayMenu.present(target) }
                    .help("Resolution, refresh rate and supported controls for \(target.name)")
            }
            HStack(spacing: AOMSpace.x2) {
                Label("Brightness", systemImage: "sun.max")
                Slider(value: $level, in: 0...1, step: 0.01) { Text("Brightness for \(target.name)") }
                    .labelsHidden().disabled(applying)
                Text("\(Int((level * 100).rounded()))%").monospacedDigit().frame(minWidth: 44)
                Button(applying ? "Applying…" : "Apply", action: apply)
                    .disabled(applying || abs(level - saved) < 0.001)
            }
            HStack {
                Text(channel).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                Spacer()
                if preview.source == id {
                    if preview.ready {
                        Toggle("Click Through", isOn: $preview.passThrough).toggleStyle(.checkbox)
                    }
                    Button(preview.ready ? "Stop Preview" : "Cancel Preview") { preview.stop() }
                } else {
                    Button { preview.start(target) } label: { Label("Picture in Picture", systemImage: "pip") }
                        .disabled(preview.source != nil)
                        .help("Preview \(target.name). Requires Screen Recording permission.")
                }
            }
            if let problem { Text(problem).foregroundStyle(AOMColor.warningText) }
        }
        .aomCard(padding: AOMSpace.x3)
        .onAppear { read() }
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
