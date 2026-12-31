import AOMCore
import AppKit
import SwiftUI

/// Session controls never intercept the captured app's scrolling. Both windows
/// are explicitly excluded from every frame, even when no free screen edge exists.
@MainActor
final class ScrollingCaptureSession: ObservableObject {
    @Published var automatic = false
    @Published var paused = false
    @Published var direction: ScrollingCaptureService.Direction
    @Published private(set) var preview: NSImage?
    @Published private(set) var frameCount = 0
    @Published private(set) var pixelSize = CGSize.zero
    @Published private(set) var message = "Scroll slowly in one direction, or enable Auto Scroll."
    private let area: CGRect
    private let maxFrames: Int
    private var panel: ScrollSessionPanel?
    private var border: NSPanel?
    private var finished = false
    private var cancelled = false
    /// 7.27: removed with the session (EventMonitorBag), not only in dismiss().
    private let monitors = EventMonitorBag()
    private var axis: ScrollingCaptureService.Direction?

    init(area: CGRect, direction: ScrollingCaptureService.Direction, maxFrames: Int) {
        self.area = area; self.direction = direction; self.maxFrames = maxFrames
    }

    func finish() { finished = true }
    func cancel() { cancelled = true; finished = true }

    /// 9.4.1: Esc threw away what had taken a minute to scroll through. With
    /// more than two pictures there is something to keep, so it saves them;
    /// Cancel is what throws them away.
    func escape() { Self.escapeSaves(frames: frameCount) ? finish() : cancel() }
    nonisolated static func escapeSaves(frames: Int) -> Bool { frames > 2 }

    func run() async throws -> CaptureResult {
        present()
        defer { dismiss() }
        let controlWindows: [NSWindow?] = [panel, border]
        let ids = Set(controlWindows.compactMap { $0 }.map { CGWindowID($0.windowNumber) })
        let first = try await ScreenCaptureService.shared.captureArea(area, showsCursor: false,
                                                                     excludingWindowIDs: ids)
        var previous = first.image
        // 7.27: bands are kept and drawn once at the end (O(N) instead of
        // re-drawing the growing image per frame).
        var stitcher = ScrollingCaptureService.BandStitcher(first: first.image, direction: direction)
        show(stitcher.preview(), of: stitcher)
        frameCount = 1
        var failedFrames = 0, pointer = ScrollingCapturePointer()
        let centre = CGPoint(x: area.midX, y: (NSScreen.screens.first?.frame.height ?? 0) - area.midY)
        while !finished {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 250_000_000)
            guard !finished, !paused else { continue }
            if automatic {
                guard !pointer.isTaken(NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime) else { continue }
                _ = try await ScrollingCaptureService.shared.scrollOnce(at: area, direction: direction)
                pointer.aimed(at: centre)
                try await Task.sleep(nanoseconds: 240_000_000)
            } else {
                pointer = ScrollingCapturePointer()
            }
            guard !finished, !paused else { continue }
            let next: CaptureResult
            do {
                next = try await ScreenCaptureService.shared.captureArea(area, showsCursor: false, excludingWindowIDs: ids)
            } catch {
                // 9.3.1: one picture that couldn't be taken (a display that
                // slept or changed) ended the session and lost all before it.
                try Task.checkCancellation()
                paused = true
                message = "The screen couldn't be read. Resume to go on, or finish to save what you have."
                continue
            }
            guard !finished, !paused else { continue }
            if stitcher.direction != direction, stitcher.bands.isEmpty {
                stitcher = ScrollingCaptureService.BandStitcher(first: first.image, direction: direction)
            }
            // 9.2: two frames are compared, and the preview drawn, off the
            // main thread. AOM stood still for it up to four times a second.
            let before = previous, current = stitcher
            let step = await Task.detached(priority: .userInitiated) { () -> (stitcher: ScrollingCaptureService.BandStitcher, preview: CGImage?, grew: Bool) in
                var longer = current
                let grew = longer.add(next.image, after: before) != nil
                return (longer, grew ? longer.preview() : nil, grew)
            }.value
            guard !cancelled else { break }
            stitcher = step.stitcher
            if step.grew {
                previous = next.image
                axis = direction
                frameCount += 1
                failedFrames = 0
                message = automatic ? "Auto Scroll is capturing. Pause or finish at any time." :
                    "Captured. Keep scrolling slowly in the same direction."
                show(step.preview, of: stitcher)
                if frameCount >= maxFrames {
                    paused = true
                    message = "Frame limit reached. Finish to save this capture."
                }
            } else if stitcher.isFull {
                paused = true
                message = "This is as long as one picture can be. Finish to save it."
            } else {
                failedFrames += 1
                if automatic && failedFrames >= 3 {
                    paused = true
                    message = "No matching movement. Finish, or resume after adjusting the content."
                } else if !automatic && failedFrames >= 8 {
                    message = "Waiting for matching movement. Scroll slowly down or right; if you went too far, scroll back a little."
                }
            }
        }
        if cancelled { throw CaptureError.cancelled }
        let whole = stitcher
        guard let accumulated = try await whole.composedForExport() else {
            throw CaptureError.captureFailed("There was not enough memory to put the pictures together.")
        }
        if cancelled { throw CaptureError.cancelled }
        return CaptureResult(image: accumulated, globalRect: area, scale: first.scale, kind: .scrolling)
    }

    var canChangeDirection: Bool { axis == nil }

    private func show(_ picture: CGImage?, of stitcher: ScrollingCaptureService.BandStitcher) {
        pixelSize = stitcher.pixelSize
        if let picture { preview = NSImage(cgImage: picture, size: CGSize(width: picture.width, height: picture.height)) }
    }

    private func present() {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let appKitArea = CGRect(x: area.minX, y: primaryHeight - area.maxY,
                               width: area.width, height: area.height)
        let screen = NSScreen.screens.max { lhs, rhs in
            let a = lhs.frame.intersection(appKitArea), b = rhs.frame.intersection(appKitArea)
            return (a.isNull ? 0 : a.width * a.height) < (b.isNull ? 0 : b.width * b.height)
        } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? appKitArea
        let width: CGFloat = min(350, visible.width - 24)
        let height: CGFloat = min(490, visible.height - 24)
        var x = appKitArea.maxX + 12
        if x + width > visible.maxX { x = max(visible.minX + 12, appKitArea.minX - width - 12) }
        let y = min(max(appKitArea.maxY - height, visible.minY + 12), visible.maxY - height - 12)
        let panel = ScrollSessionPanel(contentRect: CGRect(x: x, y: y, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        AOMHUDWindow.configure(panel)
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: ScrollSessionView(session: self))
        panel.orderFrontRegardless()
        self.panel = panel

        let border = NSPanel(contentRect: appKitArea.insetBy(dx: -2, dy: -2), styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        border.level = .floating; border.isOpaque = false; border.backgroundColor = .clear
        border.hasShadow = false; border.ignoresMouseEvents = true; border.hidesOnDeactivate = false
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        border.contentView = NSHostingView(rootView: Rectangle().stroke(Color.accentColor, lineWidth: 2).padding(1))
        border.orderFrontRegardless()
        self.border = border
        monitors.addGlobal(.keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.escape() }
        }
        monitors.addLocal(.keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            switch event.keyCode {
            case 53: self.escape(); return nil
            case 36: self.finish(); return nil
            case 49: self.paused.toggle(); return nil
            default: return event
            }
        }
    }

    private func dismiss() {
        monitors.removeAll()
        panel?.orderOut(nil); border?.orderOut(nil)
        panel = nil; border = nil
    }
}

private final class ScrollSessionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct ScrollSessionView: View {
    @ObservedObject var session: ScrollingCaptureSession
    @State private var showsLimits = false

    /// CleanShot X tells people up front what breaks a scrolling capture
    /// ("the following conditions may break the scrolling capture").
    static let limits = [
        "Headers, toolbars or chat bars that stay put while the page moves",
        "Video, animation or a blinking cursor inside the area",
        "Content that loads while you scroll (infinite feeds, lazy images)",
        "Scrolling fast, or back up the way you came",
        "Smooth-scrolling apps that jump by large steps"
    ]

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Scrolling Capture", systemImage: "scroll").font(AOMFont.section)
                Spacer()
                Button(action: session.cancel) { Image(systemName: "xmark") }.buttonStyle(.plain)
                    .help("Cancel scrolling capture")
                    .accessibilityLabel("Cancel scrolling capture")
            }
            HStack {
                AOMSegmented("Direction", selection: $session.direction) {
                    Text("Vertical").tag(ScrollingCaptureService.Direction.vertical)
                    Text("Horizontal").tag(ScrollingCaptureService.Direction.horizontal)
                }.disabled(!session.canChangeDirection)
            }
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).fill(.black.opacity(0.12))
                if let preview = session.preview {
                    Image(nsImage: preview).resizable().scaledToFit().padding(8)
                } else { ProgressView() }
            }.frame(maxHeight: .infinity)
            Text("\(Int(session.pixelSize.width)) × \(Int(session.pixelSize.height)) px · \(session.frameCount) frames")
                .font(.system(.callout, design: .monospaced)).foregroundStyle(.aomGuide)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(session.message).font(.system(.callout)).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Button { showsLimits.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("What can break a scrolling capture")
                    .accessibilityLabel("What can break a scrolling capture")
                    .aomPopover(isPresented: $showsLimits, arrowEdge: .trailing) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("These can break a scrolling capture").font(AOMFont.section)
                            ForEach(Self.limits, id: \.self) { line in
                                Label(line, systemImage: "exclamationmark.triangle")
                                    .font(AOMFont.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text("Select only the part that scrolls, and scroll slowly in one direction.")
                                .font(AOMFont.callout).foregroundStyle(.aomGuide)
                        }
                        .padding(14)
                        .frame(width: 320)
                    }
            }
            Toggle("Auto Scroll", isOn: $session.automatic).toggleStyle(.switch)
            HStack {
                Button("Cancel", action: session.cancel)
                    .help(ScrollingCaptureSession.escapeSaves(frames: session.frameCount) ? "Cancel and keep nothing" : "Cancel and keep nothing (Esc)")
                Spacer()
                Button(session.paused ? "Resume" : "Pause") { session.paused.toggle() }
                    .help(session.paused ? "Resume (Space)" : "Pause (Space)")
                Button("Finish", action: session.finish).aomPrimaryButton()
                    .help(ScrollingCaptureSession.escapeSaves(frames: session.frameCount) ? "Save what is captured (Return or Esc)" : "Save what is captured (Return)")
            }.controlSize(.regular).aomButtonDefaults()
        }.padding(16).aomFloatingSurface(.bar, radius: AOMRadius.card)
    }
}
