import AOMCore
import AppKit
import ImageIO
import ScreenCaptureKit

/// The person's displays as Window Tiling draws them (9.4): the wallpaper, the
/// apps that run, and every window that can be placed, the front one last.
/// Read when the page comes to the front, when an app does, and after a window
/// was placed; nothing is read on a clock, and nothing while the page is away.
@MainActor
final class AOMDesk: ObservableObject {
    struct Display: Identifiable, Equatable {
        let info: AOMMonitorInfo
        /// In Accessibility's coordinates, y down.
        let visible: CGRect
        let frame: CGRect
        var id: Int { info.id }
    }

    struct Window: Identifiable, Equatable {
        /// Kept over a reading: the same Accessibility window has the same one.
        let id: Int
        let target: WindowManager.Target
        let bundleID: String
        let app: String
        let title: String
        var frame: CGRect
        var windowID: CGWindowID?

        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.title == b.title && a.frame == b.frame && a.windowID == b.windowID }
    }

    @Published private(set) var displays: [Display] = []
    @Published private(set) var windows: [Window] = []
    @Published private(set) var wallpapers: [Int: CGImage] = [:]
    @Published private(set) var pictures: [CGWindowID: CGImage] = [:]
    /// The apps that run, for the Dock's strip.
    @Published private(set) var dock: [String] = []
    /// False without Accessibility: AOM can't see or move a window.
    @Published private(set) var isAllowed = true
    /// A first reading came back.
    @Published private(set) var isRead = false
    @Published var chosen: Int?

    private var observers: [NSObjectProtocol] = []
    private var pending: DispatchWorkItem?
    private var known: [(window: AXUIElement, id: Int)] = []
    private var nextID = 0
    private var wallpaperURLs: [Int: URL] = [:]
    private var picturing: Task<Void, Never>?
    private static let dockLimit = 9

    private var isFollowing = false

    /// A window-server reply only belongs to the newest page request. Keep
    /// one in flight across close/reopen and coalesce repeated refreshes.
    struct ReadGate {
        private var current = UUID()
        private var active: UUID?
        private var queued = false

        mutating func invalidate() {
            current = UUID()
            queued = false
        }

        mutating func request() -> UUID? {
            current = UUID()
            guard active == nil else { queued = true; return nil }
            active = current
            return current
        }

        func isCurrent(_ ticket: UUID) -> Bool { current == ticket }

        mutating func finish(_ ticket: UUID) -> Bool {
            guard active == ticket else { return false }
            active = nil
            let rerun = queued
            queued = false
            return rerun
        }
    }

    private var reads = ReadGate()

    func follow(_ follows: Bool) {
        isFollowing = follows
        let center = NSWorkspace.shared.notificationCenter
        guard follows else {
            reads.invalidate()
            observers.forEach(center.removeObserver)
            observers = []
            pending?.cancel()
            picturing?.cancel()
            picturing = nil
            // The pictures of the person's windows go when the page does.
            pictures = [:]
            known = []
            windows = []
            isRead = false
            _ = requestWallpapers([:])
            SwitcherThumbnailCache.shared.closed()
            return
        }
        SwitcherThumbnailCache.shared.opened()
        look()
        guard observers.isEmpty else { return }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookSoon() }
            })
        }
    }

    /// Several apps can come and go in one moment.
    private func lookSoon(after seconds: Double = 0.4) {
        guard isFollowing else { return }
        // An activation or placement makes the previous snapshot stale even
        // before the coalescing delay has expired.
        reads.invalidate()
        picturing?.cancel()
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.look() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func look() {
        guard isFollowing else { return }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { return showSample() }
#endif
        guard AXIsProcessTrusted() else {
            reads.invalidate()
            readDisplays()
            loseAccessibility()
            return
        }
        guard let ticket = reads.request() else { picturing?.cancel(); return }
        picturing?.cancel()
        readDisplays()
        isAllowed = true
        WindowManager.shared.readWindows { [weak self] found in
            guard let self else { return }
            guard self.accepts(ticket) else { self.finishRead(ticket); return }
            // Something is being placed right now: once it is done.
            guard let found else {
                self.finishRead(ticket)
                self.lookSoon()
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let server = Self.onScreen()
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if self.accepts(ticket) { self.take(found, server: server, ticket: ticket) }
                    self.finishRead(ticket)
                } }
            }
        }
    }

    private func accepts(_ ticket: UUID) -> Bool {
        guard isFollowing, reads.isCurrent(ticket) else { return false }
        guard AXIsProcessTrusted() else { loseAccessibility(); return false }
        return true
    }

    private func loseAccessibility() {
        reads.invalidate()
        picturing?.cancel()
        picturing = nil
        isAllowed = false
        isRead = true
        windows = []
        known = []
        pictures = [:]
    }

    private func finishRead(_ ticket: UUID) {
        let rerun = reads.finish(ticket)
        if rerun && isFollowing { look() }
    }

    private func readDisplays() {
        let screens = NSScreen.screens, areas = WindowManager.shared.screens(from: screens)
        let next = AOMMonitorCanvas.readScreens().enumerated().compactMap { index, info in
            areas.indices.contains(index) ? Display(info: info, visible: areas[index].visible, frame: areas[index].frame) : nil
        }
        if next != displays { displays = next }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier)
        if dock != Array(running.prefix(Self.dockLimit)) { dock = Array(running.prefix(Self.dockLimit)) }
        var urls: [Int: URL] = [:]
        for (screen, display) in zip(screens, next) {
            urls[display.id] = NSWorkspace.shared.desktopImageURL(for: screen)
        }
        for (id, url) in requestWallpapers(urls) {
            Task { [weak self] in
                let image = await Task.detached(priority: .utility) { Self.picture(url, pixels: 1_400) }.value
                self?.receiveWallpaper(image, for: id, from: url)
            }
        }
    }

    func requestWallpapers(_ urls: [Int: URL]) -> [Int: URL] {
        guard urls != wallpaperURLs else { return [:] }
        let changed = urls.filter { wallpaperURLs[$0.key] != $0.value }
        wallpapers = wallpapers.filter { urls[$0.key] != nil && changed[$0.key] == nil }
        wallpaperURLs = urls
        return changed
    }

    func receiveWallpaper(_ image: CGImage?, for id: Int, from url: URL) {
        guard wallpaperURLs[id] == url else { return }
        wallpapers[id] = image
    }

    /// No larger than it is drawn. A folder that changes its picture or a
    /// moving one has none, and the plain desktop stays.
    nonisolated private static func picture(_ url: URL, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }

    /// The windows of this Space, the front one first.
    nonisolated private static func onScreen() -> [(pid: Int32, frame: CGRect, id: CGWindowID)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0, let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let id = window[kCGWindowNumber as String] as? CGWindowID, let raw = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return nil }
            return (pid, frame, id)
        }
    }

    private func take(_ found: [WindowManager.OpenWindow], server: [(pid: Int32, frame: CGRect, id: CGWindowID)], ticket: UUID) {
        guard isFollowing else { return }
        let order = AOMDeskGeometry.order(found.map { ($0.target.pid, $0.frame) }, server: server.map { ($0.pid, $0.frame) })
        var kept: [(window: AXUIElement, id: Int)] = []
        let next = order.map { index -> Window in
            let window = found[index]
            let id = known.first { CFEqual($0.window, window.target.window) }?.id ?? { nextID += 1; return nextID }()
            kept.append((window.target.window, id))
            return Window(id: id, target: window.target, bundleID: window.bundleID,
                          app: NSRunningApplication(processIdentifier: window.target.pid)?.localizedName ?? window.bundleID,
                          title: window.title, frame: window.frame,
                          windowID: server.first { $0.pid == window.target.pid && WindowGeometry.close($0.frame, window.frame) }?.id)
        }
        known = kept
        isRead = true
        if next != windows { windows = next }
        if chosen.map({ id in !next.contains { $0.id == id } }) ?? true { chosen = next.last?.id }
        takePictures(ticket)
    }

    /// Small pictures of the windows, only where AOM may record the screen
    /// already: it never asks for that here. They are the switcher's.
    private func takePictures(_ ticket: UUID) {
        guard accepts(ticket), CGPreflightScreenCaptureAccess() else { pictures = [:]; return }
        let wanted = windows.compactMap(\.windowID)
        pictures = Dictionary(uniqueKeysWithValues: Set(wanted).compactMap { id in SwitcherThumbnailCache.shared.image(for: id).map { (id, $0) } })
        picturing?.cancel()
        picturing = Task { [weak self] in
            guard !Task.isCancelled, self?.accepts(ticket) == true, CGPreflightScreenCaptureAccess() else { return }
            guard let content = try? await ScreenCaptureService.visibleWindowContent() else { return }
            let byID = Dictionary(content.windows.map { ($0.windowID, $0) }) { first, _ in first }
            // The front ones first: they are what is seen.
            for id in wanted.reversed().prefix(16) {
                guard !Task.isCancelled, let self, self.accepts(ticket) else { return }
                guard CGPreflightScreenCaptureAccess() else { self.pictures = [:]; return }
                guard let window = byID[id], !SwitcherThumbnailCache.shared.isFresh(id),
                      let image = try? await SwitcherThumbnailCache.capture(window) else { continue }
                guard !Task.isCancelled, self.accepts(ticket) else { return }
                guard CGPreflightScreenCaptureAccess() else { self.pictures = [:]; return }
                SwitcherThumbnailCache.shared.store(image, for: id)
                self.pictures[id] = image
            }
        }
    }

    // MARK: Placing

    /// Which display a window is on: the one most of it is on.
    func display(of window: Window) -> Display? {
        displays.max { a, b in area(a.frame.intersection(window.frame)) < area(b.frame.intersection(window.frame)) }
    }

    private func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }

    /// Moves the real window, as one step Undo Last Window Placement takes back.
    func place(_ window: Window, at frame: CGRect, then told: @escaping (Bool) -> Void) {
        guard let index = windows.firstIndex(where: { $0.id == window.id }) else { return }
        windows[index].frame = frame
        chosen = window.id
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { return told(true) }
#endif
        WindowManager.shared.applyPlacements([(window.target, frame)]) { [weak self] moved, _ in
            MainActor.assumeIsolated {
                told(moved > 0)
                // Where the app really put it: some round their size.
                self?.lookSoon(after: 0.2)
            }
        }
    }

    func place(_ window: Window, _ area: CGRect, on display: Display, then told: @escaping (Bool) -> Void) {
        place(window, at: WindowGeometry.snapFrame(normalized: area, visible: display.visible), then: told)
    }

    /// The same place on the display after this one.
    func moveToNextDisplay(_ window: Window, then told: @escaping (Bool) -> Void) {
        guard displays.count > 1, let from = display(of: window), let at = displays.firstIndex(of: from) else { return }
        let next = displays[(at + 1) % displays.count]
        let place = AOMDeskGeometry.normalized(window.frame, in: from.visible)
        self.place(window, at: AOMDeskGeometry.placed(CGSize(width: place.width * next.visible.width, height: place.height * next.visible.height),
                                                     middle: CGPoint(x: next.visible.minX + place.midX * next.visible.width,
                                                                     y: next.visible.minY + place.midY * next.visible.height),
                                                     in: next.visible), then: told)
    }

    func undo(then told: @escaping (Bool) -> Void) {
        WindowManager.shared.undoLastPlacement { [weak self] done in
            MainActor.assumeIsolated {
                told(done)
                self?.lookSoon(after: 0.2)
            }
        }
    }

    /// Why a window didn't go where it was sent, as far as the window itself
    /// says; where it doesn't, that is what is said (9.16.0).
    func reason(for window: Window) -> String {
        let element = window.target.window
        func value(_ attribute: String) -> (AXError, CFTypeRef?) {
            var found: CFTypeRef?
            return (AXUIElementCopyAttributeValue(element, attribute as CFString, &found), found)
        }
        guard AXIsProcessTrusted() else { return Self.reason(app: window.app, isAllowed: false) }
        let (error, full) = value("AXFullScreen")
        var moves = DarwinBoolean(true)
        let asked = AXUIElementIsAttributeSettable(element, kAXPositionAttribute as CFString, &moves)
        return Self.reason(app: window.app, isGone: error == .invalidUIElement, isFullScreen: (full as? Bool) == true,
                           isFixed: asked == .success && !moves.boolValue, isSilent: error == .cannotComplete || asked == .cannotComplete)
    }

    nonisolated static func reason(app: String, isAllowed: Bool = true, isGone: Bool = false, isFullScreen: Bool = false,
                                   isFixed: Bool = false, isSilent: Bool = false) -> String {
        if !isAllowed { return "AOM needs Accessibility to move windows." }
        if isGone { return "The window was closed." }
        if isFullScreen { return "It is in full screen. Leave full screen, then try again." }
        if isFixed { return "\(app) doesn’t let this window be moved." }
        if isSilent { return "\(app) isn’t answering right now." }
        return "\(app) gave no reason."
    }

    func bringForward(_ window: Window) {
        NSRunningApplication(processIdentifier: window.target.pid)?.activate(options: [])
        AXUIElementPerformAction(window.target.window, kAXRaiseAction as CFString)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// Two displays and five windows of apps every Mac has, never a real one.
    private func showSample() {
        let frames = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: -98, width: 1920, height: 1080)]
        displays = [("Built-in Display", frames[0], CGRect(x: 0, y: 37, width: 1512, height: 875)),
                    ("Desk Display", frames[1], CGRect(x: 1512, y: -68, width: 1920, height: 1050))].enumerated().map { index, display in
            let top = frames[0].maxY
            func flip(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height) }
            return Display(info: AOMMonitorInfo(id: -index - 1, name: display.0, frame: flip(display.1), visibleFrame: flip(display.2), isMain: index == 0),
                           visible: display.2, frame: display.1)
        }
        dock = ["com.apple.finder", "com.apple.Safari", "com.apple.mail", "com.apple.Notes", "com.apple.Terminal", "com.apple.TextEdit", "com.apple.Preview"]
        guard windows.isEmpty else { return }
        let sample: [(String, String, String, CGRect)] = [
            ("com.apple.finder", "Finder", "Downloads", CGRect(x: 120, y: 420, width: 760, height: 430)),
            ("com.apple.Preview", "Preview", "발표 자료.pdf", CGRect(x: 1512, y: -68, width: 960, height: 1050)),
            ("com.apple.Terminal", "Terminal", "~/work", CGRect(x: 2620, y: 420, width: 700, height: 460)),
            ("com.apple.Notes", "Notes", "회의 메모", CGRect(x: 756, y: 37, width: 756, height: 875)),
            ("com.apple.Safari", "Safari", "Human Interface Guidelines", CGRect(x: 60, y: 90, width: 640, height: 560)),
        ]
        let own = WindowManager.Target(window: AXUIElementCreateSystemWide(), pid: 0)
        windows = sample.enumerated().map { Window(id: $0, target: own, bundleID: $1.0, app: $1.1, title: $1.2, frame: $1.3, windowID: nil) }
        chosen = windows.last?.id
        isRead = true
    }
#endif
}
