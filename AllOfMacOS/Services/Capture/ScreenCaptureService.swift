import AOMCore
import Foundation
import AppKit
import CoreGraphics
import ScreenCaptureKit

/// A completed capture, before any encoding or overlay work.
///
/// `image` is the raw pixels; everything else is context the overlay, the
/// history list and the annotate editor need so they never have to re-derive it
/// from the image alone.
/// The desktop as Freeze Screen photographed it, display by display.
struct FrozenDesktop {
    let displays: [(image: CGImage, frame: CGRect)]
    let at: Date

    /// The part of it a selection covers: the capture. Nil when no display's
    /// picture is there for it.
    func cut(to rect: CGRect) -> CaptureResult? {
        let touched = displays.filter { !$0.frame.intersection(rect).isEmpty }
        let scale = touched.map { CGFloat($0.image.width) / max(1, $0.frame.width) }.max() ?? 1
        let parts = touched.compactMap { display -> (image: CGImage, area: CGRect)? in
            let area = display.frame.intersection(rect), own = CGFloat(display.image.width) / max(1, display.frame.width)
            let pixels = CGRect(x: (area.minX - display.frame.minX) * own, y: (area.minY - display.frame.minY) * own,
                                width: area.width * own, height: area.height * own)
            // Whole pixels, as wide as a live capture of the same area.
            let whole = CGRect(x: pixels.minX.rounded(), y: pixels.minY.rounded(), width: pixels.width.rounded(), height: pixels.height.rounded())
            return display.image.cropping(to: whole).map { ($0, area) }
        }
        guard !parts.isEmpty, let image = ScreenCaptureService.composed(parts, over: rect, scale: scale) else { return nil }
        return CaptureResult(image: image, globalRect: rect, scale: scale, kind: .area, capturedAt: at)
    }
}

struct CaptureResult {
    let image: CGImage
    /// Global top-left-origin rect the image covers, in points.
    let globalRect: CGRect
    let scale: CGFloat
    let kind: CaptureKind
    /// Set only for window captures, so the overlay can name what was captured.
    let windowTitle: String?
    let capturedAt: Date

    init(image: CGImage, globalRect: CGRect, scale: CGFloat, kind: CaptureKind,
         windowTitle: String? = nil, capturedAt: Date = Date()) {
        self.image = image
        self.globalRect = globalRect
        self.scale = scale
        self.kind = kind
        self.windowTitle = windowTitle
        self.capturedAt = capturedAt
    }

    var pointSize: CGSize { CGSize(width: globalRect.width, height: globalRect.height) }
}

enum CaptureKind: String, Codable {
    case fullscreen, area, window, windowUnderCursor, previousArea, scrolling, selection, videoRecording

    var displayName: String {
        switch self {
        case .fullscreen: return "Full Screen"  // 7.36: as the Capture page's button
        case .area: return "Area"
        case .window: return "Window"
        case .windowUnderCursor: return "Window Under Cursor"
        case .previousArea: return "Previous Area"
        case .scrolling: return "Scrolling"
        case .selection: return "Selection"
        case .videoRecording: return "Screen Recording"
        }
    }

    /// What the library's search finds it by in Korean.
    var korean: String {
        switch self {
        case .fullscreen: return "전체 화면 스크린샷 캡처 캡쳐"
        case .area, .previousArea, .selection: return "영역 선택 스크린샷 캡처 캡쳐"
        case .window, .windowUnderCursor: return "창 윈도우 스크린샷 캡처 캡쳐"
        case .scrolling: return "스크롤 긴 스크린샷 캡처 캡쳐"
        case .videoRecording: return "화면 녹화 영상 동영상 비디오"
        }
    }
}

enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplays
    case noWindowFound
    case areaTooSmall
    case captureFailed(String)
    /// History has the capture's record and not its picture.
    case unreadable
    case encodeFailed
    case cancelled

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required. Grant it in System Settings › Privacy & Security › Screen Recording."
        case .noDisplays: return "No display is available to capture."
        case .noWindowFound: return "No capturable window was found under the pointer."
        case .areaTooSmall: return "The selected area is too small to capture."
        case .captureFailed(let reason): return "Capture failed: \(reason)"
        case .unreadable: return "This capture's picture can't be read."
        case .encodeFailed: return "The capture could not be encoded in the chosen format."
        case .cancelled: return "Capture cancelled."
        }
    }
}

/// Several capture callers (including clipboard and automation) can overlap.
/// The first hides the HUD, only the last restores eligibility, and a stale
/// end cannot close another caller's scope.
struct ScreenshotHUDHolds {
    private var active = Set<UUID>()
    private(set) var windowIDs = Set<CGWindowID>()

    mutating func begin(_ token: UUID, windows: Set<CGWindowID>) -> Bool {
        let first = active.isEmpty
        guard active.insert(token).inserted else { return false }
        windowIDs.formUnion(windows)
        return first
    }

    mutating func end(_ token: UUID) -> Bool {
        guard active.remove(token) != nil, active.isEmpty else { return false }
        windowIDs.removeAll()
        return true
    }

    static func excludes(_ id: CGWindowID, owner: pid_t?, ownPID: pid_t,
                         passive: Set<CGWindowID>, explicitlyExcluded: Set<CGWindowID> = []) -> Bool {
        explicitlyExcluded.contains(id) || (owner == ownPID && passive.contains(id))
    }
}

/// A display topology change retires every earlier shareable-content fetch.
/// Within a topology an older completion cannot evict a newer snapshot.
struct CaptureContentFence {
    struct Ticket: Equatable {
        fileprivate let topology: UInt64
        fileprivate let number: UInt64
    }
    private var topology: UInt64 = 0
    private var issued: UInt64 = 0
    private var published: UInt64 = 0

    mutating func begin() -> Ticket {
        issued &+= 1
        return Ticket(topology: topology, number: issued)
    }

    mutating func invalidate() { topology &+= 1; published = 0 }

    func isCurrentTopology(_ ticket: Ticket) -> Bool { ticket.topology == topology }

    mutating func publish(_ ticket: Ticket) -> Bool {
        guard isCurrentTopology(ticket), ticket.number > published else { return false }
        published = ticket.number
        return true
    }
}

/// Screen capture built on ScreenCaptureKit.
///
/// `SCScreenshotManager` is used rather than the deprecated
/// `CGWindowListCreateImage` because the latter is unavailable to apps linked
/// against recent SDKs and returns nothing on modern macOS. The one-shot
/// screenshot API also avoids running a continuous `SCStream`, which would keep
/// the screen-recording indicator lit for the whole session.
///
/// Every method here is safe to call from any thread; the ScreenCaptureKit
/// calls are async and the completion lands back on the main actor.
final class ScreenCaptureService {
    static let shared = ScreenCaptureService()
    private init() {}

    @MainActor private static var screenshotHUDHolds = ScreenshotHUDHolds()

    /// Start only when a capture is about to begin, after any countdown or
    /// custom selection UI. Hiding passive HUDs neither activates AOM nor
    /// changes the window order/focus of other apps. On deadline or failure,
    /// release at the caller's boundary even if a cancelled OS read lingers.
    @MainActor
    static func withoutPassiveHUD<T>(_ capture: (Set<CGWindowID>) async throws -> T) async rethrows -> T {
        let token = UUID()
        let presenter = HUDPresenter.shared
        // A visible HUD needs a fresh window filter. Do not disable the
        // display-cache fast path just because a hidden panel was reused.
        let owned = presenter.captureWindowIDs
        let visible = Set((NSApp?.windows ?? []).compactMap { window -> CGWindowID? in
            guard window.isVisible, let id = CGWindowID(exactly: window.windowNumber),
                  owned.contains(id) else { return nil }
            return id
        })
        if screenshotHUDHolds.begin(token, windows: visible) {
            presenter.setCaptureSuppressed(true, source: .stillCapture)
        }
        defer {
            if screenshotHUDHolds.end(token) { presenter.setCaptureSuppressed(false, source: .stillCapture) }
        }
        return try await capture(screenshotHUDHolds.windowIDs)
    }

    private static func withPrivacyDeadline<T>(seconds: Double,
                                                _ work: @escaping (Set<CGWindowID>) async throws -> T) async throws -> T {
        try await withoutPassiveHUD { windows in
            try await withDeadline(seconds: seconds) {
                try Task.checkCancellation()
                return try await work(windows)
            }
        }
    }

    // MARK: - Permission

    /// Whether this process may read screen contents.
    ///
    /// `CGPreflightScreenCaptureAccess` reports the current grant without
    /// prompting, which is what a status display needs; the requesting variant
    /// is only used from an explicit user action.
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Triggers the system prompt. Returns the state *before* the prompt, so a
    /// caller should re-check `hasPermission` after the user responds.
    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    // MARK: - Shareable content

    private let contentLock = NSLock()
    private struct ContentSnapshot {
        let content: SCShareableContent
        let fetchedAt: TimeInterval
        /// Windows this particular list was fetched to account for.
        let sought: Set<CGWindowID>
        let ticket: CaptureContentFence.Ticket
    }
    private var cachedContent: ContentSnapshot?
    private var contentFence = CaptureContentFence()
    private var contentRelease: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?

    private func fetchContent(for windows: Set<CGWindowID> = [], again: Bool = true) async throws -> ContentSnapshot {
        watchScreens()
        let ticket = contentLock.withLock { contentFence.begin() }
        do {
            // On-screen windows only: an off-screen window has no meaningful
            // pixels to capture, and including them makes the picker noisy.
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            try Task.checkCancellation()
            let snapshot = ContentSnapshot(content: content, fetchedAt: ProcessInfo.processInfo.systemUptime,
                                           sought: windows, ticket: ticket)
            let current = contentLock.withLock {
                guard contentFence.isCurrentTopology(ticket) else { return false }
                if contentFence.publish(ticket) { cachedContent = snapshot }
                return true
            }
            // The displays changed while it was read: once more, and never kept.
            if !current, again { return try await fetchContent(for: windows, again: false) }
            releaseContentWhenStale(ticket)
            return snapshot
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CaptureError {
            throw error
        } catch {
            throw CaptureError.captureFailed(error.localizedDescription)
        }
    }

    private func shareableContent(for windows: Set<CGWindowID> = []) async throws -> SCShareableContent {
        try await fetchContent(for: windows).content
    }

    /// Display-only captures (area, text) don't need a fresh window list:
    /// enumerating every window on the system costs tens to hundreds of ms.
    /// A recent snapshot is reused until the display layout changes.
    private func displaySnapshot() async throws -> ContentSnapshot {
        let cached = contentLock.withLock { cachedContent }
        if let cached, ProcessInfo.processInfo.systemUptime - cached.fetchedAt < 300 { return cached }
        return try await fetchContent()
    }

    private func displayContent() async throws -> SCShareableContent {
        try await displaySnapshot().content
    }

    /// Do not let an older in-flight list repopulate the invalidated cache.
    private func watchScreens() {
        contentLock.withLock {
            guard screenObserver == nil else { return }
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    self.contentLock.withLock {
                        self.contentFence.invalidate()
                        self.cachedContent = nil
                        self.contentRelease?.cancel()
                        self.contentRelease = nil
                    }
                }
        }
    }

    static func recordingContent(seconds: Double = 20,
                                 read: @escaping () async throws -> SCShareableContent = { try await SCShareableContent.current }) async throws -> SCShareableContent {
        try await withDeadline(seconds: seconds, read)
    }

    static func visibleWindowContent() async throws -> SCShareableContent {
        try await withDeadline(seconds: 20) {
            try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        }
    }

    /// The displays, for a caller that has to choose one first.
    func displays() async throws -> [SCDisplay] {
        try await Self.withDeadline(seconds: 20) { [self] in try await displayContent().displays }
    }

    /// 9.2: the same for a capture that leaves some of AOM's windows out. The
    /// list is asked for again only when one of them isn't on it: a scrolling
    /// capture leaves out its two for hours, and had every window of the system
    /// listed for each frame.
    private func displayContent(leavingOut windows: Set<CGWindowID>) async throws -> SCShareableContent {
        let snapshot = try await displaySnapshot()
        let listed = Set(snapshot.content.windows.map(\.windowID))
        // The list, timestamp and sought set must describe the same query.
        // A second concurrent fetch may have already populated the cache.
        let knows = windows.isSubset(of: listed.union(snapshot.sought))
        let age = knows ? ProcessInfo.processInfo.systemUptime - snapshot.fetchedAt : .infinity
        guard Self.asksAgain(for: windows, listed: listed, age: age) else { return snapshot.content }
        return try await shareableContent(for: windows)
    }

    /// Pure: whether a list of `age` seconds is too old for these windows. One
    /// that is missing from a fresh list isn't on screen.
    static func asksAgain(for windows: Set<CGWindowID>, listed: Set<CGWindowID>, age: TimeInterval) -> Bool {
        !windows.isSubset(of: listed) && age > 2
    }

    /// 9.0 (survey 06-4): a list of every window that is too old to use is
    /// let go instead of staying until the next capture.
    private func releaseContentWhenStale(_ ticket: CaptureContentFence.Ticket) {
        let release = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.contentLock.withLock {
                if let cached = self.cachedContent, cached.ticket == ticket,
                   ProcessInfo.processInfo.systemUptime - cached.fetchedAt >= 300 { self.cachedContent = nil }
            }
        }
        let scheduled = contentLock.withLock {
            guard cachedContent?.ticket == ticket else { return false }
            contentRelease?.cancel()
            contentRelease = release
            return true
        }
        if scheduled { DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 301, execute: release) }
    }

    /// Starts the ScreenCaptureKit query while the user is still selecting,
    /// so the capture itself can begin the moment the selection ends.
    func prewarm() {
        guard Self.hasPermission else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            _ = try? await self?.displays()
        }
    }

    /// Runs `work`, failing after `seconds` instead of waiting forever.
    ///
    /// ScreenCaptureKit's content query never returns when the process lacks the
    /// screen-recording grant — it is not an error, it simply hangs. Without a
    /// deadline the whole capture path would sit there with no UI and no message,
    /// which is the worst possible failure for something bound to a gesture.
    static func withDeadline<T>(seconds: Double, _ work: @escaping () async throws -> T) async throws -> T {
        // 7.27: a task group cannot leave before all its children finish, so a
        // ScreenCaptureKit call that never answered kept the "timeout" waiting
        // forever. The work and the timer are separate tasks now; whichever
        // ends first answers, the other is cancelled and left behind.
        // 7.27.1: one state for the continuation and a cancel that arrives
        // first. A task already cancelled runs `onCancel` before the body, when
        // there was nothing to resume yet; the cancel was lost and the work ran.
        let state = AOMLocked<(continuation: CheckedContinuation<T, Error>?, cancelled: Bool)>((nil, false))
        func finish(_ result: Result<T, Error>) {
            guard let continuation = state.withValue({ value -> CheckedContinuation<T, Error>? in
                defer { value.continuation = nil }
                return value.continuation
            }) else { return }
            continuation.resume(with: result)
        }
        let workTask = AOMLocked<Task<Void, Never>?>(nil)
        let timerTask = AOMLocked<Task<Void, Never>?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                let cancelled = state.withValue { value -> Bool in
                    if !value.cancelled { value.continuation = continuation }
                    return value.cancelled
                }
                if cancelled { continuation.resume(throwing: CancellationError()); return }
                workTask.value = Task {
                    do { finish(.success(try await work())) } catch { finish(.failure(error)) }
                    timerTask.value?.cancel()
                }
                timerTask.value = Task {
                    try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    finish(.failure(CaptureError.captureFailed(
                        "Screen capture did not respond within \(Int(seconds)) seconds. Check Screen Recording permission.")))
                    workTask.value?.cancel()
                }
            }
        } onCancel: {
            state.withValue { $0.cancelled = true }
            finish(.failure(CancellationError()))
            workTask.value?.cancel(); timerTask.value?.cancel()
        }
    }

    /// The display whose visible area contains the most of `rect`, falling back
    /// to the display nearest the rect's centre.
    ///
    /// This mirrors `WindowGeometry.screenIndex` but works on `SCDisplay` values,
    /// which carry their own frame rather than being matched against a screen list.
    static func bestDisplay(for rect: CGRect, in displays: [SCDisplay]) -> SCDisplay? {
        guard !displays.isEmpty else { return nil }
        let areas = displays.map { display -> CGFloat in
            let overlap = display.frame.intersection(rect)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        if let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 {
            return displays[best]
        }
        return displays.min {
            hypot($0.frame.midX - rect.midX, $0.frame.midY - rect.midY) <
            hypot($1.frame.midX - rect.midX, $1.frame.midY - rect.midY)
        }
    }

    /// The display currently holding the pointer.
    static func displayUnderPointer(in displays: [SCDisplay]) -> SCDisplay? {
        let mouse = NSEvent.mouseLocation
        // NSEvent.mouseLocation is bottom-left origin from the primary display;
        // SCDisplay.frame is top-left origin. Flip through the primary's height.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let flipped = CGPoint(x: mouse.x, y: primaryHeight - mouse.y)
        return displays.first { $0.frame.contains(flipped) } ?? bestDisplay(for: CGRect(origin: flipped, size: .zero), in: displays)
    }

    // MARK: - Configuration

    /// Builds a configuration for capturing `sourceRect` (points, top-left
    /// origin, relative to the display being captured).
    ///
    /// `width` and `height` are pixels while `sourceRect` is points, so the
    /// pixel dimensions are the point dimensions multiplied by the display's
    /// backing scale — this is what keeps a Retina capture at native resolution
    /// instead of a half-size image stretched back up.
    private func configuration(sourceRect: CGRect, scale: CGFloat, showsCursor: Bool,
                               pixelSnap: Bool, hidesShadow: Bool) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        var rect = sourceRect
        if pixelSnap {
            // Snap the origin to whole pixels so the captured image does not
            // resample every edge, which is what makes a 1px selection blurry.
            rect = CGRect(x: (rect.origin.x * scale).rounded() / scale,
                          y: (rect.origin.y * scale).rounded() / scale,
                          width: (rect.width * scale).rounded() / scale,
                          height: (rect.height * scale).rounded() / scale)
        }
        config.sourceRect = rect
        config.width = max(1, Int((rect.width * scale).rounded()))
        config.height = max(1, Int((rect.height * scale).rounded()))
        config.showsCursor = showsCursor
        // Smaller than one pixel a point: macOS scales it down on its way
        // (`widest` in `captureArea`).
        config.captureResolution = scale < 1 ? .nominal : .best
        config.scalesToFit = scale < 1
        // Only meaningful for a single-window filter; a display capture ignores it.
        config.ignoreShadowsSingleWindow = hidesShadow
        return config
    }

    // MARK: - Fullscreen

    func captureFullscreen(display: SCDisplay? = nil, showsCursor: Bool = CaptureSettings.showsCursor) async throws -> CaptureResult {
        try await Self.withPrivacyDeadline(seconds: 20) { [self] passiveHUDs in
            let content = try await displayContent(leavingOut: passiveHUDs)
            guard let target = display ?? content.displays.first else { throw CaptureError.noDisplays }
            return try await captureDisplay(target, in: content, sourceRect: target.frame, scale: 1,
                                            showsCursor: showsCursor, kind: .fullscreen, passiveHUDs: passiveHUDs)
        }
    }

    /// Captures every attached display as one image, laid out in the same
    /// relative arrangement the user sees.
    func captureAllDisplays(showsCursor: Bool = CaptureSettings.showsCursor) async throws -> [CaptureResult] {
        try await Self.withPrivacyDeadline(seconds: 30) { [self] passiveHUDs in
            let content = try await displayContent(leavingOut: passiveHUDs)
            guard !content.displays.isEmpty else { throw CaptureError.noDisplays }
            var results: [CaptureResult] = []
            for display in content.displays {
                results.append(try await captureDisplay(display, in: content, sourceRect: display.frame, scale: 1,
                                                        showsCursor: showsCursor, kind: .fullscreen, passiveHUDs: passiveHUDs))
            }
            return results
        }
    }

    private func captureDisplay(_ display: SCDisplay, in content: SCShareableContent, sourceRect: CGRect, scale: CGFloat,
                                showsCursor: Bool, kind: CaptureKind,
                                passiveHUDs: Set<CGWindowID>,
                                hidesShadow: Bool = true, pixelSnap: Bool = CaptureSettings.pixelSnap) async throws -> CaptureResult {
        // The requested display may have disconnected since selection. Never
        // substitute another display for a capture using the old screen's crop.
        guard let fresh = content.displays.first(where: { $0.displayID == display.displayID }) else {
            throw CaptureError.captureFailed("The selected display is no longer available.")
        }
        let filter = SCContentFilter(display: fresh, excludingWindows: Self.excludedWindows(in: content, passiveHUDs: passiveHUDs))
        let backingScale = backingScale(for: fresh)
        let localRect = sourceRect.offsetBy(dx: -fresh.frame.minX, dy: -fresh.frame.minY)
        let config = configuration(sourceRect: localRect, scale: backingScale,
                                   showsCursor: showsCursor, pixelSnap: pixelSnap, hidesShadow: hidesShadow)
        let image = try await capture(filter: filter, config: config)
        return CaptureResult(image: image, globalRect: sourceRect, scale: backingScale, kind: kind)
    }

    /// One display as it looks without some of AOM's windows, for the
    /// magnifier of the overlay that covers it.
    func displayPicture(_ id: CGDirectDisplayID, excludingWindowIDs ids: Set<CGWindowID>) async throws -> CGImage {
        try await Self.withDeadline(seconds: 5) { [self] in
            let content = try await displayContent(leavingOut: ids)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw CaptureError.noDisplays }
            let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { ids.contains($0.windowID) })
            let config = configuration(sourceRect: CGRect(origin: .zero, size: display.frame.size), scale: backingScale(for: display),
                                       showsCursor: false, pixelSnap: false, hidesShadow: true)
            return try await capture(filter: filter, config: config)
        }
    }

    // MARK: - Area

    /// Composes every display intersecting the selection at the highest backing
    /// scale. Gaps between physical displays remain transparent. `widest` asks
    /// for a small picture, at most that many pixels wide, to compare rather
    /// than to read or to keep.
    func captureArea(_ globalRect: CGRect, showsCursor: Bool = CaptureSettings.showsCursor,
                     pixelSnap: Bool = CaptureSettings.pixelSnap,
                     excludingWindowIDs: Set<CGWindowID> = [], widest: CGFloat = .infinity) async throws -> CaptureResult {
        guard globalRect.width >= 1, globalRect.height >= 1 else { throw CaptureError.areaTooSmall }
        let most = widest / globalRect.width
        return try await Self.withPrivacyDeadline(seconds: 20) { [self] passiveHUDs in
            let content = try await displayContent(leavingOut: excludingWindowIDs.union(passiveHUDs))
            let displays = content.displays.filter { !$0.frame.intersection(globalRect).isEmpty }
            guard !displays.isEmpty else { throw CaptureError.noDisplays }
            let scale = min(most, displays.map { backingScale(for: $0) }.max() ?? 1)
            let width = Int((globalRect.width * scale).rounded())
            let height = Int((globalRect.height * scale).rounded())
            guard width > 0, height > 0, Int64(width) * Int64(height) <= 150_000_000 else {
                throw CaptureError.captureFailed("The selected canvas is too large.")
            }
            let excluded = Self.excludedWindows(in: content, passiveHUDs: passiveHUDs, explicit: excludingWindowIDs)
            var parts: [(image: CGImage, area: CGRect)] = []
            for display in displays {
                let intersection = globalRect.intersection(display.frame)
                let local = intersection.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                let filter = SCContentFilter(display: display, excludingWindows: excluded)
                let config = configuration(sourceRect: local, scale: min(most, backingScale(for: display)),
                    showsCursor: showsCursor, pixelSnap: pixelSnap, hidesShadow: true)
                parts.append((try await capture(filter: filter, config: config), intersection))
            }
            guard let image = Self.composed(parts, over: globalRect, scale: scale) else { throw CaptureError.encodeFailed }
            return CaptureResult(image: image, globalRect: globalRect, scale: scale, kind: .area)
        }
    }

    /// The parts of an area, one for each display it touches, as one picture.
    /// 9.2: an area within one display is that display's picture as it came:
    /// drawn into a canvas it took the memory twice and lost its wide gamut to
    /// the canvas's colours. Several displays share the first one's.
    static func composed(_ parts: [(image: CGImage, area: CGRect)], over globalRect: CGRect, scale: CGFloat) -> CGImage? {
        let width = Int((globalRect.width * scale).rounded()), height = Int((globalRect.height * scale).rounded())
        if parts.count == 1, parts[0].area == globalRect, parts[0].image.width == width, parts[0].image.height == height { return parts[0].image }
        let space = parts.first?.image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let canvas = AOMBitmap.context(width: width, height: height, space: space) else { return nil }
        canvas.interpolationQuality = .high
        for (image, intersection) in parts {
            let left = ((intersection.minX - globalRect.minX) * scale).rounded()
            let right = ((intersection.maxX - globalRect.minX) * scale).rounded()
            let top = ((intersection.minY - globalRect.minY) * scale).rounded()
            let bottom = ((intersection.maxY - globalRect.minY) * scale).rounded()
            canvas.draw(image, in: CGRect(x: left, y: CGFloat(height) - bottom, width: right - left, height: bottom - top))
        }
        return canvas.makeImage()
    }

    // MARK: - Window

    /// Captures one window, including its shadow unless the user turned that off.
    func captureWindow(_ window: SCWindow, shadow: Bool = CaptureSettings.windowShadow) async throws -> CaptureResult {
        try await Self.withPrivacyDeadline(seconds: 20) { [self] passiveHUDs in
        guard !ScreenshotHUDHolds.excludes(window.windowID, owner: window.owningApplication?.processID,
                                            ownPID: ProcessInfo.processInfo.processIdentifier, passive: passiveHUDs) else {
            throw CaptureError.noWindowFound
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let scale = backingScale(for: window)
        config.width = max(1, Int((window.frame.width * scale).rounded()))
        config.height = max(1, Int((window.frame.height * scale).rounded()))
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = !shadow
        let image = try await capture(filter: filter, config: config)
        return CaptureResult(image: image, globalRect: window.frame, scale: scale,
                             kind: .window, windowTitle: window.title)
        }
    }

    /// The frontmost active window where the user is currently working / typing.
    /// Prefers the key window of `NSWorkspace.shared.frontmostApplication`,
    /// falling back to the topmost standard application window on screen.
    func frontmostCapturableWindow(excludingPID ownPID: pid_t = ProcessInfo.processInfo.processIdentifier) async throws -> SCWindow {
        try await Self.withDeadline(seconds: 20) { [self] in
            let content = try await shareableContent()
            let frontApp = NSWorkspace.shared.frontmostApplication

            // 6.8: with AOM itself in front, its own main or Settings window
            // is the target (normal layer only, never one of its overlays).
            if let frontApp {
                let isOwn = frontApp.processIdentifier == ownPID
                let appWindows = content.windows.filter { w in
                    guard w.isOnScreen, let app = w.owningApplication else { return false }
                    guard app.processID == frontApp.processIdentifier else { return false }
                    guard w.windowLayer == 0 || (!isOwn && w.windowLayer > 0 && w.windowLayer < 10) else { return false }
                    guard w.frame.width >= 100, w.frame.height >= 100 else { return false }
                    return true
                }
                if let best = appWindows.first { return best }
            }

            let anyWindows = content.windows.filter { w in
                guard w.isOnScreen, let app = w.owningApplication, app.processID != ownPID else { return false }
                guard w.windowLayer == 0 else { return false }
                guard w.frame.width >= 100, w.frame.height >= 100 else { return false }
                return true
            }
            guard let best = anyWindows.first else { throw CaptureError.noWindowFound }
            return best
        }
    }

    /// 7.4 (@window): the front normal window of `pid`, the app the launcher
    /// opened over.
    func frontWindow(of pid: pid_t) async throws -> SCWindow {
        try await Self.withDeadline(seconds: 20) { [self] in
            let content = try await shareableContent()
            let windows = content.windows.filter { w in
                w.isOnScreen && w.owningApplication?.processID == pid && w.windowLayer == 0
                    && w.frame.width >= 100 && w.frame.height >= 100
            }
            guard let best = windows.first else { throw CaptureError.noWindowFound }
            return best
        }
    }

    /// Existing local Vault recognition path. Preserve its capture routing.
    func captureDisplayUnderPointerWithoutAOM() async throws -> CaptureResult {
        let content = try await Self.withDeadline(seconds: 20) { [self] in try await shareableContent() }
        guard let display = Self.displayUnderPointer(in: content.displays) else { throw CaptureError.noDisplays }
        let own = ProcessInfo.processInfo.processIdentifier
        let ids = Set(content.windows.filter { $0.owningApplication?.processID == own }.map(\.windowID))
        return try await captureArea(display.frame, showsCursor: false, pixelSnap: false, excludingWindowIDs: ids)
    }

    /// Resolve precisely one running application belonging to this process.
    /// Without one the windows it has are left out one by one, as before.
    static func screenAttachmentOwner<App>(in applications: [App], ownPID: pid_t,
                                           processID: (App) -> pid_t) -> App? {
        guard ownPID > 0 else { return nil }
        let matching = applications.filter { processID($0) == ownPID }
        guard matching.count == 1 else { return nil }
        return matching.first
    }

    /// 7.4 (@screen): the display under the pointer, excluding AOM as an app.
    /// The review window (or another private window) may open after content
    /// discovery. Per-window IDs cannot exclude windows not yet enumerated.
    func captureScreenAttachmentWithoutAOM() async throws -> CaptureResult {
        let own: CaptureResult? = try await Self.withPrivacyDeadline(seconds: 20) { [self] _ in
            guard Self.hasPermission else { throw CaptureError.permissionDenied }
            let content = try await shareableContent()
            guard let display = Self.displayUnderPointer(in: content.displays) else { throw CaptureError.noDisplays }
            guard let owner = Self.screenAttachmentOwner(in: content.applications,
                ownPID: ProcessInfo.processInfo.processIdentifier, processID: { $0.processID }) else {
                return nil
            }
            let rect = display.frame
            let scale = backingScale(for: display)
            let width = (rect.width * scale).rounded(), height = (rect.height * scale).rounded()
            guard rect.width >= 1, rect.height >= 1, width.isFinite, height.isFinite,
                  width >= 1, height >= 1, width <= 150_000_000 / height else {
                throw CaptureError.captureFailed("The selected canvas is too large.")
            }
            // Application exclusion holds even for new AOM windows. Every
            // suppressed passive HUD also belongs to AOM. No window exceptions.
            let filter = SCContentFilter(display: display, excludingApplications: [owner], exceptingWindows: [])
            let config = configuration(sourceRect: CGRect(origin: .zero, size: rect.size),
                scale: scale, showsCursor: false, pixelSnap: false, hidesShadow: true)
            guard Self.hasPermission else { throw CaptureError.permissionDenied }
            let image = try await capture(filter: filter, config: config)
            try Task.checkCancellation()
            guard Self.hasPermission else { throw CaptureError.permissionDenied }
            return CaptureResult(image: image, globalRect: rect, scale: scale, kind: .area)
        }
        if let own { return own }
        // macOS didn't list AOM among the apps: its windows are left out one by one, as before.
        return try await captureDisplayUnderPointerWithoutAOM()
    }

    /// The frontmost capturable window under the pointer.
    ///
    /// `CGWindowListCopyWindowInfo` is used only to learn *which* window is under
    /// the cursor — the pixels still come from ScreenCaptureKit. The list is
    /// ordered front-to-back, so the first hit that is on screen, large enough to
    /// be a real window, and owned by another process is the answer.
    func windowUnderCursor(excludingPID ownPID: pid_t = ProcessInfo.processInfo.processIdentifier) async throws -> SCWindow {
        try await Self.withDeadline(seconds: 20) { [self] in
        let content = try await shareableContent()
        let mouse = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let flipped = CGPoint(x: mouse.x, y: primaryHeight - mouse.y)

        let candidates = content.windows.filter { window in
            guard window.isOnScreen, let app = window.owningApplication else { return false }
            // 6.8: AOM's own normal windows count; its overlays do not.
            guard app.processID != ownPID || window.windowLayer == 0 else { return false }
            // Ignore the desktop, the menu bar and tiny helper windows: they are
            // technically windows but nobody means to capture them.
            guard window.frame.width >= 40, window.frame.height >= 40 else { return false }
            return window.frame.contains(flipped)
        }
        guard let best = candidates.first else { throw CaptureError.noWindowFound }
        return best
        }
    }

    /// Every capturable window, for a picker UI.
    func capturableWindows() async throws -> [SCWindow] {
        try await Self.withDeadline(seconds: 20) { [self] in
        let content = try await shareableContent()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return content.windows.filter { window in
            guard window.isOnScreen, let app = window.owningApplication else { return false }
            guard app.processID != ownPID || window.windowLayer == 0 else { return false }
            return window.frame.width >= 40 && window.frame.height >= 40
        }
        }
    }

    /// Resolve a confirmed overlay choice against fresh ScreenCaptureKit
    /// metadata. Reuse of a window number by another app is not a match.
    func capturableWindow(matching selection: WindowHitSnapshot.Identity) async throws -> SCWindow {
        let windows = try await capturableWindows()
        guard let window = windows.first(where: {
            selection.matches(windowID: $0.windowID, ownerPID: $0.owningApplication?.processID)
        }) else { throw CaptureError.noWindowFound }
        return window
    }

    // MARK: - Capture primitive

    private static func excludedWindows(in content: SCShareableContent, passiveHUDs: Set<CGWindowID>,
                                        explicit: Set<CGWindowID> = []) -> [SCWindow] {
        guard !passiveHUDs.isEmpty || !explicit.isEmpty else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return content.windows.filter {
            ScreenshotHUDHolds.excludes($0.windowID, owner: $0.owningApplication?.processID,
                                        ownPID: ownPID, passive: passiveHUDs, explicitlyExcluded: explicit)
        }
    }

    private func capture(filter: SCContentFilter, config: SCStreamConfiguration) async throws -> CGImage {
        try Task.checkCancellation()
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            throw CaptureError.captureFailed(error.localizedDescription)
        }
    }

    // MARK: - Scale helpers

    /// The backing scale factor for the display an `SCDisplay` covers.
    ///
    /// ScreenCaptureKit does not report this, so it is matched against
    /// `NSScreen` by display ID. A display with no `NSScreen` (a headless or
    /// just-disconnected one) falls back to 1 rather than guessing 2, because
    /// over-reporting the scale produces a stretched image while under-reporting
    /// only loses sharpness.
    func backingScale(for display: SCDisplay) -> CGFloat {
        for screen in NSScreen.screens {
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            if let number = screen.deviceDescription[key] as? NSNumber,
               number.uint32Value == display.displayID {
                return screen.backingScaleFactor
            }
        }
        return 1
    }

    /// The scale of the display a window sits on, by largest overlap.
    func backingScale(for window: SCWindow) -> CGFloat {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return 1 }
        let primaryHeight = screens[0].frame.height
        var best = screens[0]
        var bestArea: CGFloat = 0
        for screen in screens {
            // NSScreen frames are bottom-left origin; the window frame is
            // top-left origin. Convert before comparing.
            let flipped = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY,
                                 width: screen.frame.width, height: screen.frame.height)
            let overlap = flipped.intersection(window.frame)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > bestArea { bestArea = area; best = screen }
        }
        return best.backingScaleFactor
    }

    // MARK: - Encoding

    /// Encodes a capture to the user's chosen format.
    func encode(_ result: CaptureResult, format: CaptureFormat = CaptureSettings.format,
                quality: Double = CaptureSettings.quality,
                colorProfile: CaptureColorProfile = CaptureSettings.colorProfile) throws -> Data {
        guard let image = colorProfile.effective(for: format).applying(to: result.image) else { throw CaptureError.encodeFailed }
        let data: Data?
        switch format {
        case .webp:
            data = WebPEncoder.encode(image: image, quality: quality)
        case .png:
            data = Self.representation(image, as: .png, quality: 1)
        case .jpeg:
            data = Self.representation(image, as: .jpeg, quality: quality)
        case .tiff:
            data = Self.representation(image, as: .tiff, quality: 1)
        case .heic:
            data = Self.encodeHEIC(image, quality: quality)
        }
        guard let data else { throw CaptureError.encodeFailed }
        return data
    }

    private static func representation(_ image: CGImage, as type: NSBitmapImageRep.FileType, quality: Double) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        // Tag the file with the display's own colour space so a capture on a
        // wide-gamut display keeps its colour instead of shifting to sRGB.
        rep.size = NSSize(width: image.width, height: image.height)
        return rep.representation(using: type, properties: [.compressionFactor: quality])
    }

    /// HEIC has no `NSBitmapImageRep` type, so it goes through ImageIO directly.
    private static func encodeHEIC(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Writes a capture to disk with a timestamped name and returns the URL.
    @discardableResult
    func writeToDisk(_ result: CaptureResult, directory: URL = CaptureSettings.saveDirectory,
                     format: CaptureFormat = CaptureSettings.format,
                     fileName: String? = nil) throws -> URL {
        let data = try encode(result, format: format)
        return try Self.writeEncoded(data, directory: directory, name: fileName ?? CaptureNaming.defaultName(for: result), format: format)
    }

    private static let encodingQueue = DispatchQueue(label: "com.kyw.allofmacos.capture-encoding", qos: .userInitiated)

    /// Snapshot preferences and naming on the caller, then encode/write off the UI loop.
    func writeToDiskAsync(_ result: CaptureResult, directory: URL = CaptureSettings.saveDirectory,
                          format: CaptureFormat = CaptureSettings.format) async throws -> URL {
        let name = CaptureNaming.defaultName(for: result)
        let quality = CaptureSettings.quality
        let colorProfile = CaptureSettings.colorProfile
        return try await withCheckedThrowingContinuation { continuation in
            Self.encodingQueue.async {
                continuation.resume(with: Result {
                    let data = try self.encode(result, format: format, quality: quality, colorProfile: colorProfile)
                    return try Self.writeEncoded(data, directory: directory, name: name, format: format)
                })
            }
        }
    }

    /// Encodes a capture at full quality on the shared encoding queue and writes
    /// it atomically to a caller-chosen URL, replacing any existing file.
    ///
    /// This is the Save As counterpart to `writeToDiskAsync`: a save panel owns
    /// the destination and its own overwrite confirmation, so the write is
    /// atomic and may replace, matching the synchronous
    /// `encode(...).write(to:options:.atomic)` it replaces. `format` is taken
    /// from the caller and the current quality is snapshotted before the encode
    /// runs, so the queue never reads mutable preferences off the UI thread.
    func writeToURLAsync(_ result: CaptureResult, to url: URL,
                         format: CaptureFormat = CaptureSettings.format) async throws {
        let slot = AOMFileSlot(url)
        let quality = CaptureSettings.quality
        let colorProfile = CaptureSettings.colorProfile
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            Self.encodingQueue.async {
                continuation.resume(with: Result {
                    let data = try self.encode(result, format: format, quality: quality, colorProfile: colorProfile)
                    let staged = slot.staged()
                    defer { try? FileManager.default.removeItem(at: staged) }
                    try data.write(to: staged, options: .withoutOverwriting)
                    try slot.publish(staged)
                })
            }
        }
    }

    private static func writeEncoded(_ data: Data, directory: URL, name: String, format: CaptureFormat) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var counter = 1
        while true {
            let basename = counter == 1 ? name : "\(name)-\(counter)"
            let url = directory.appendingPathComponent(basename).appendingPathExtension(format.fileExtension)
            do {
                // Exclusive creation also handles two concurrent saves of the same name.
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                counter += 1
            }
        }
    }

    /// Prepare all representations before replacing the pasteboard, as one item.
    /// PNG is a compact interoperable fallback for HEIC/WebP (uncompressed TIFF
    /// previously pushed ordinary Retina captures over the history's 20 MB cap).
    private func clipboardRepresentations(_ result: CaptureResult, format: CaptureFormat, quality: Double,
                                          colorProfile: CaptureColorProfile = CaptureSettings.colorProfile) throws -> [String: Data] {
        let colorProfile = colorProfile.effective(for: format)
        var representations = [format.contentType.identifier: try encode(result, format: format, quality: quality, colorProfile: colorProfile)]
        if format != .png, let image = colorProfile.applying(to: result.image),
           let png = Self.representation(image, as: .png, quality: 1) {
            representations[NSPasteboard.PasteboardType.png.rawValue] = png
        }
        return representations
    }

    /// Build the entire item (including PNG fallback) without touching the
    /// pasteboard. The gallery can then validate its destination *after* encoding.
    @MainActor
    func clipboardImageItem(_ result: CaptureResult, format: CaptureFormat = CaptureSettings.format) async throws -> NSPasteboardItem {
        let quality = CaptureSettings.quality
        let colorProfile = CaptureSettings.colorProfile
        let data: [String: Data] = try await withCheckedThrowingContinuation { continuation in
            Self.encodingQueue.async {
                continuation.resume(with: Result { try self.clipboardRepresentations(result, format: format, quality: quality, colorProfile: colorProfile) })
            }
        }
        let item = NSPasteboardItem()
        for (type, bytes) in data {
            guard item.setData(bytes, forType: .init(type)) else { throw CaptureError.encodeFailed }
        }
        return item
    }

    @MainActor
    func replaceClipboardImage(with item: NSPasteboardItem) throws {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else {
            throw CaptureError.captureFailed("The image could not be copied to the clipboard.")
        }
        CaptureClipboardRevision.wrote()
    }

    @MainActor
    func copyToClipboardAsync(_ result: CaptureResult, format: CaptureFormat = CaptureSettings.format) async throws {
        let revision = CaptureClipboardRevision()
        let item = try await clipboardImageItem(result, format: format)
        try Task.checkCancellation()
        try revision.check()
        try replaceClipboardImage(with: item)
    }

    /// Copies the file itself (not its pixels) so pasting into Finder or Mail
    /// attaches the image rather than inlining it.
    @discardableResult
    func copyFileToClipboard(_ url: URL) -> Bool {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }
}

@MainActor
struct CaptureClipboardRevision {
    private let board: NSPasteboard
    private let count: Int
    /// What the capture before put there. The next one replaces it: with two
    /// captures in a row the first was still being written when the second began.
    private static var own: (board: NSPasteboard.Name, count: Int)?

    static func wrote(_ board: NSPasteboard = .general) { own = (board.name, board.changeCount) }

    init(_ board: NSPasteboard = .general) {
        self.board = board
        count = board.changeCount
    }

    func check() throws {
        guard board.changeCount == count || Self.own.map({ $0 == (board.name, board.changeCount) }) == true else {
            throw CaptureError.captureFailed("The clipboard changed. Copy again to replace it.")
        }
    }
}

/// Timestamped file naming, matching the `Screenshot 2026-10-11 at 17.42.03`
/// shape macOS itself uses so captures sort next to system ones.
enum CaptureNaming {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }()

    /// Independent, optional filename template modeled on the controls visible
    /// in the official UI. Tokens are plain text, not executable expressions.
    /// An empty template deliberately preserves AOM's legacy naming format.
    static func templateName(_ pattern: String, date: Date, kind: String,
                             windowTitle: String?, width: Int, height: Int,
                             prefix: String = "Screenshot", utc: Bool = false) -> String {
        guard !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        // 7.40: cached formatters, one per pattern and zone, instead of a new
        // one re-pointed at a dozen patterns for every capture.
        let zone = utc ? TimeZone(secondsFromGMT: 0)! : TimeZone.current
        func datePart(_ format: String) -> String {
            AOMFormatters.date(format, timeZone: zone).string(from: date)
        }
        let dateString = datePart("yyyy-MM-dd")
        let timeString = datePart("HH.mm.ss")
        let substitutions: [String: String] = [
            "{prefix}": prefix, "{date}": dateString, "{time}": timeString,
            "{datetime}": dateString + " at " + timeString,
            "{kind}": kind, "{window}": windowTitle ?? "",
            "{width}": String(width), "{height}": String(height),
            "{year}": datePart("yyyy"), "{month}": datePart("MM"), "{day}": datePart("dd"),
            "{hour}": datePart("HH"), "{minute}": datePart("mm"), "{second}": datePart("ss"),
            "{millisecond}": datePart("SSS"), "{weekday}": datePart("EEE"),
            "{timezone}": datePart("Z"), "{unix}": String(Int64(date.timeIntervalSince1970))
        ]
        var name = pattern
        // Replace tokens longest first so similarly-prefixed names remain stable.
        for key in substitutions.keys.sorted(by: { $0.count > $1.count }) {
            name = name.replacingOccurrences(of: key, with: substitutions[key]!)
        }
        // Strip file separators, invisible control characters and platform-
        // sensitive punctuation; never allow a user template to escape the
        // configured capture directory or create hidden "." paths.
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_()."))
        let sanitized = name.unicodeScalars.map { safe.contains($0) ? String($0) : "-" }.joined()
        let normalized = sanitized.replacingOccurrences(of: "--", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .-_"))
        return String(normalized.prefix(120))
    }

    static func defaultName(for result: CaptureResult, prefix: String = "Screenshot") -> String {
        let pattern = UserDefaults.standard.string(forKey: CaptureSettings.PreferenceKey.filenameTemplate) ?? ""
        if !pattern.isEmpty {
            let named = templateName(pattern, date: result.capturedAt,
                                     kind: result.kind.displayName,
                                     windowTitle: result.windowTitle,
                                     width: result.image.width, height: result.image.height,
                                     prefix: prefix,
                                     utc: UserDefaults.standard.bool(forKey: CaptureSettings.PreferenceKey.filenameUTC))
            if !named.isEmpty { return named }
        }
        let stamp = formatter.string(from: result.capturedAt)
        // A window capture is easier to find again if it says which window it was.
        if let title = result.windowTitle, !title.isEmpty {
            let safe = title.components(separatedBy: CharacterSet.alphanumerics.union(.init(charactersIn: " -_")).inverted)
                .joined()
                .trimmingCharacters(in: .whitespaces)
            if !safe.isEmpty { return "\(prefix) \(stamp) \(String(safe.prefix(60)))" }
        }
        return "\(prefix) \(stamp)"
    }
}
