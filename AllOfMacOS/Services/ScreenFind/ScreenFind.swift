import AOMCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// What the bar shows.
@MainActor
final class ScreenFindModel: ObservableObject {
    enum Phase: Equatable {
        case reading, ready
        /// The marks were of a window that has moved, scrolled or gone.
        case changed
        case failed(String)
    }

    @Published var query = ""
    @Published var phase: Phase = .reading
    @Published var count = 0
    @Published var index = 0

    var step: (Int) -> Void = { _ in }
    var refresh: () -> Void = {}
    var close: () -> Void = {}

    var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// "2 of 7", "No matches"; nil while nothing is asked.
    var summary: String? {
        guard phase == .ready, hasQuery else { return nil }
        return count == 0 ? "No matches" : "\(index + 1) of \(count)\(count >= ScreenFindMatches.limit ? "+" : "")"
    }
}

/// 9.6: Find on Screen. Reads the part of the window in front that shows, once,
/// and marks a word in it. The picture is let go as soon as it is read, the
/// words with the bar. Nothing is clicked, scrolled, copied or kept.
@MainActor
final class ScreenFind {
    static let shared = ScreenFind()

    let model = ScreenFindModel()
    private var bar: ScreenFindPanel?
    private var marks: NSPanel?
    private var target: (id: CGWindowID, rect: CGRect)?
    private var lines: [TextLayoutLine] = []
    private var imageSize = CGSize.zero
    private var boxes: [CGRect] = []
    private var reading: Task<Void, Never>?
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var watch: Timer?
    private var changes: Any?

    var isOpen: Bool { bar != nil }

    private init() {
        model.step = { [weak self] in self?.step($0) }
        model.refresh = { [weak self] in self?.read() }
        model.close = { [weak self] in self?.close() }
    }

    func toggle() { isOpen ? close() : open() }

    private func open() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests, !ScreenLock.isLocked else { return }
        guard ScreenCaptureService.hasPermission else {
            ScreenCaptureService.requestPermission()
            GestureHUD.shared.show(title: "Screen Recording Needed",
                                   detail: "Allow All of MacOS in System Settings › Privacy & Security › \(AOMPermission.screenRecording.title).", kind: .permission)
            return
        }
        model.query = ""
        read()
    }

    // MARK: Reading

    /// Once for each press: the window in front, as it shows now.
    private func read() {
        reading?.cancel()
        forget()
        model.phase = .reading
        reading = Task { [weak self] in
            do {
                let window = try await ScreenCaptureService.shared.frontmostCapturableWindow()
                guard let self, !Task.isCancelled else { return }
                let screens = WindowManager.shared.screens().map(\.frame)
                guard let display = WindowGeometry.screenIndex(for: window.frame, screens: screens).map({ screens[$0] }) else { throw CaptureError.noDisplays }
                let rect = window.frame.intersection(display)
                guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { throw CaptureError.noWindowFound }
                self.target = (window.windowID, window.frame)
                self.show(beside: rect)
                // 9.6.2: the window alone. The screen under its frame has other
                // apps' windows and notes on it, whose words were found too.
                let whole = try await ScreenCaptureService.shared.captureWindow(window, shadow: false).image
                guard let picture = Self.part(rect, of: whole, showing: window.frame) else { throw CaptureError.noWindowFound }
                let hidden = Self.areas(above: window.windowID)
                let found = try await TextRecognitionService.recognize(picture, options: .fromSettings())
                guard !Task.isCancelled, self.isOpen, self.target?.id == window.windowID, self.model.phase == .reading else { return }
                let size = CGSize(width: picture.width, height: picture.height)
                self.lines = found.lines.filter { Self.shows($0.box, of: size, over: rect, under: hidden) }
                self.imageSize = size
                self.model.phase = .ready
                self.drawMarks(over: rect)
                self.search()
            } catch is CancellationError {
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.forget()
                guard self.isOpen else {
                    GestureHUD.shared.show(title: "Nothing to search", detail: error.localizedDescription, icon: "text.magnifyingglass")
                    return
                }
                self.model.phase = .failed(error.localizedDescription)
            }
        }
    }

    /// The pixels of `rect` in a picture of a window that is at `frame`.
    static func part(_ rect: CGRect, of picture: CGImage, showing frame: CGRect) -> CGImage? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        if rect == frame { return picture }
        let x = CGFloat(picture.width) / frame.width, y = CGFloat(picture.height) / frame.height
        return picture.cropping(to: CGRect(x: (rect.minX - frame.minX) * x, y: (rect.minY - frame.minY) * y,
                                           width: rect.width * x, height: rect.height * y).integral)
    }

    /// Whether the middle of a line can be seen: a mark on words that another
    /// window covers would stand on that window.
    static func shows(_ box: CGRect, of size: CGSize, over rect: CGRect, under covers: [CGRect]) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        let middle = CGPoint(x: rect.minX + box.midX / size.width * rect.width, y: rect.minY + box.midY / size.height * rect.height)
        return !covers.contains { $0.contains(middle) }
    }

    /// The windows of other apps in front of one. Above layer 20 are the Dock's
    /// and the menu bar's, as large as the display and mostly clear.
    private static func areas(above id: CGWindowID) -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], id) as? [[String: Any]] else { return [] }
        return list.compactMap { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t != getpid(), let layer = window[kCGWindowLayer as String] as? Int,
                  (0..<20).contains(layer), window[kCGWindowAlpha as String] as? Double ?? 1 > 0.1,
                  let raw = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: raw as CFDictionary)
        }
    }

    private func search() {
        guard model.phase == .ready else { return }
        boxes = ScreenFindMatches.boxes(of: model.query, in: lines)
        model.count = boxes.count
        model.index = 0
        redraw()
        tell()
    }

    private func step(_ by: Int) {
        guard model.phase == .ready, !boxes.isEmpty else { return }
        model.index = ScreenFindMatches.index(model.index, moved: by, of: boxes.count)
        redraw()
        tell()
    }

    /// The marks no longer lie on their words; Refresh reads again.
    private func windowChanged() {
        guard model.phase == .ready || model.phase == .reading else { return }
        reading?.cancel()
        forget()
        model.phase = .changed
    }

    /// The words that were read, and everything drawn from them.
    private func forget() {
        lines = []
        boxes = []
        imageSize = .zero
        target = nil
        model.count = 0
        model.index = 0
        marks?.orderOut(nil)
        marks = nil
    }

    private func tell() {
        guard let summary = model.summary else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: summary, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    // MARK: The bar and the marks

    private func show(beside rect: CGRect) {
        guard bar == nil else { return }
        let panel = ScreenFindPanel(model: model)
        let area = FilesScreenGeometry.cocoaRect(fromAX: rect)
        let visible = (NSScreen.screens.first { $0.frame.intersects(area) } ?? NSScreen.main)?.visibleFrame ?? area
        panel.setFrame(Self.barFrame(over: area, visible: visible, size: panel.frame.size), display: false)
        bar = panel
        changes = model.$query.removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.search() } }
        }
        AOMHUDWindow.present(panel, makeKey: true)
        startWatching()
    }

    /// Over the window's top right corner, above it where there is room.
    static func barFrame(over window: CGRect, visible: CGRect, size: CGSize) -> CGRect {
        let above = window.maxY + 6
        let y = above + size.height <= visible.maxY ? above : min(window.maxY, visible.maxY) - size.height - 8
        let x = min(window.maxX, visible.maxX) - size.width - 8
        return CGRect(x: max(visible.minX + 8, x).rounded(), y: max(visible.minY + 8, y).rounded(), width: size.width, height: size.height)
    }

    private func drawMarks(over rect: CGRect) {
        let panel = AOMHUDWindow.passivePanel(size: rect.size, level: .floating)
        panel.contentView = ScreenFindMarksView(frame: CGRect(origin: .zero, size: rect.size))
        panel.setFrame(FilesScreenGeometry.cocoaRect(fromAX: rect), display: false)
        marks = panel
        panel.orderFrontRegardless()
    }

    private func redraw() {
        guard let view = marks?.contentView as? ScreenFindMarksView else { return }
        let area = CGRect(origin: .zero, size: view.bounds.size)
        view.show(boxes.map { ScreenFindMatches.onScreen($0, imageSize: imageSize, rect: area) }, current: model.index)
    }

    func close() {
        reading?.cancel()
        reading = nil
        forget()
        changes = nil
        watch?.invalidate()
        watch = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        model.query = ""
        if let bar { AOMHUDWindow.dismiss(bar) }
        bar = nil
    }

    // MARK: Only while the bar is open

    private func startWatching() {
        let touches: NSEvent.EventTypeMask = [.scrollWheel, .leftMouseDown, .rightMouseDown, .keyDown, .magnify]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: touches, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.windowChanged() }
        }) { monitors.append(monitor) }
        // The same in a window of AOM's own.
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .magnify], handler: { [weak self] event in
            MainActor.assumeIsolated { if let self, event.window !== self.bar { self.windowChanged() } }
            return event
        }) { monitors.append(monitor) }

        func on(_ center: NotificationCenter, _ name: Notification.Name, _ then: @escaping @MainActor (ScreenFind) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { then(self) } }
            }))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        on(workspace, NSWorkspace.didActivateApplicationNotification) { $0.windowChanged() }
        on(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.close() }
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.close() }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.close() }
        on(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { $0.close() }
        on(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.windowChanged() }

        // One window's frame, and the permission: a window tells nobody that it moves.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    private func look() {
        guard ScreenCaptureService.hasPermission else { close(); return }
        guard let target else { return }
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], target.id) as? [[String: Any]]
        let bounds = (info?.first?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
        guard info?.first?[kCGWindowIsOnscreen as String] as? Bool == true, let bounds, SwitcherWindowList.close(bounds, target.rect, tolerance: 1) else {
            windowChanged()
            return
        }
    }
}

/// Takes the keys without AOM coming to the front.
final class ScreenFindPanel: NSPanel {
    static let width: CGFloat = 400
    private let model: ScreenFindModel

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    @MainActor init(model: ScreenFindModel) {
        self.model = model
        let host = NSHostingView(rootView: ScreenFindBar(model: model).padding(AOMSpace.x2))
        host.sizingOptions = []
        super.init(contentRect: CGRect(x: 0, y: 0, width: Self.width + AOMSpace.x2 * 2, height: ScreenFindBar.height + AOMSpace.x2 * 2),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        AOMHUDWindow.configure(self)
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        setAccessibilityLabel("Find on Screen")
        contentView = host
    }

    override func cancelOperation(_ sender: Any?) { model.close() }

    /// ⌘G and ⇧⌘G, as in every find bar.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == UInt16(kVK_ANSI_G), flags == .command || flags == [.command, .shift] {
            model.step(flags.contains(.shift) ? -1 : 1)
            return true
        }
        if event.keyCode == UInt16(kVK_ANSI_R), flags == .command { model.refresh(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The marks: a wash on every match, a firm frame on the one that is current.
final class ScreenFindMarksView: NSView {
    private var layers: [CALayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `boxes` are in the view's points, from the top left.
    func show(_ boxes: [CGRect], current: Int) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layers.forEach { $0.removeFromSuperlayer() }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        layers = boxes.enumerated().map { index, box in
            let isCurrent = index == current, mark = CALayer()
            let frame = box.insetBy(dx: isCurrent ? -4 : -2, dy: isCurrent ? -3 : -1)
            mark.frame = CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height)
            mark.cornerRadius = min(4, frame.height / 4)
            mark.backgroundColor = NSColor.systemYellow.withAlphaComponent(isCurrent ? 0.3 : 0.38).cgColor
            mark.borderColor = isCurrent ? NSColor.black.cgColor : NSColor.black.withAlphaComponent(0.7).cgColor
            mark.borderWidth = isCurrent ? 2 : (contrast ? 1 : 0)
            if isCurrent {
                // Seen on dark pages as on light ones.
                let ring = CALayer()
                ring.frame = mark.bounds.insetBy(dx: -2, dy: -2)
                ring.cornerRadius = mark.cornerRadius + 2
                ring.borderColor = NSColor.systemYellow.cgColor
                ring.borderWidth = 2
                mark.addSublayer(ring)
            }
            layer?.addSublayer(mark)
            return mark
        }
    }
}
