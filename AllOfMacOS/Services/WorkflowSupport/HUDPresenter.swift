import AOMCore
import AppKit
import Carbon
import SwiftUI

enum HUDTarget: Equatable {
    case display(CGDirectDisplayID)
    case pointer
    case statusItem
}

enum HUDCaptureSource: Hashable {
    case stillCapture, recording
}

/// No timer while hidden and at most one scheduled check during a visible
/// burst. Repeats update a monotonic deadline without queueing a task per tick:
/// a later, shorter request never cuts a longer notice short.
@MainActor
final class HUDExpiry {
    struct Timing {
        var now: () -> TimeInterval
        var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void

        static let system = Self(now: { ProcessInfo.processInfo.systemUptime }, schedule: { delay, action in
            let work = DispatchWorkItem { MainActor.assumeIsolated { action() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return { work.cancel() }
        })
    }

    private let timing: Timing
    private var deadline: TimeInterval?
    private var cancelScheduled: (() -> Void)?
    private var expiration: (@MainActor () -> Void)?
    private var generation: UInt64 = 0

    init(timing: Timing) { self.timing = timing }

    func refresh(duration: TimeInterval = HUDFeedbackKind.acknowledgementDuration,
                 onExpiration: @escaping @MainActor () -> Void) {
        let requested = timing.now() + max(0, duration)
        deadline = max(deadline ?? requested, requested)
        expiration = onExpiration
        if cancelScheduled == nil { schedule(after: max(0, duration)) }
    }

    func cancel() {
        generation &+= 1
        cancelScheduled?()
        cancelScheduled = nil
        deadline = nil
        expiration = nil
    }

    private func schedule(after delay: TimeInterval) {
        generation &+= 1
        let ticket = generation
        cancelScheduled = timing.schedule(delay) { [weak self] in
            guard let self, generation == ticket, let deadline else { return }
            cancelScheduled = nil
            let remaining = deadline - timing.now()
            if remaining > 0 { schedule(after: remaining); return }
            let finish = expiration
            cancel()
            finish?()
        }
    }
}

/// Coordinates are AppKit screen points, including displays left or below
/// the main one. The notch and the Dock are both outside the usable area.
enum HUDAnchorLayout {
    static func usableFrame(screen: CGRect, visible: CGRect, insets: NSEdgeInsets) -> CGRect {
        let safe = CGRect(x: screen.minX + insets.left, y: screen.minY + insets.bottom,
                          width: max(0, screen.width - insets.left - insets.right),
                          height: max(0, screen.height - insets.top - insets.bottom))
        return safe.intersection(visible)
    }

    static func frame(size: CGSize, usable: CGRect, placement: HUDPlacement, statusItem: CGRect? = nil) -> CGRect? {
        guard !usable.isNull, usable.width > 24, usable.height > 24, size.width > 0, size.height > 0 else { return nil }
        let inset = usable.insetBy(dx: 12, dy: 12)
        let width = min(size.width, inset.width)
        let height = min(size.height, inset.height)
        let anchor = placement == .menuItem ? statusItem : nil
        let x = (anchor?.midX ?? inset.midX) - width / 2
        let y = placement == .bottomCenter ? inset.minY : min(inset.maxY, (anchor?.minY ?? .infinity) - 8) - height
        return CGRect(x: min(max(x, inset.minX), inset.maxX - width),
                      y: min(max(y, inset.minY), inset.maxY - height), width: width, height: height)
    }
}

private final class HUDPassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One passive window, no event tap and no focus or capture ownership. All
/// geometry/window work is main-actor-only and the window is created lazily.
@MainActor
final class HUDPresenter {
    static let shared = HUDPresenter()
    static let windowIdentifier = NSUserInterfaceItemIdentifier("aom.transient.hud")
    /// Set by the app's status-item owner. The rect must be in screen points.
    static var statusItemAnchor: (() -> (bounds: CGRect?, menuOpen: Bool))?
    /// 9.0-b: set at launch on `shared` only, and asked only for what the
    /// island takes (`HUDPolicy.islandTakes`). Returns true when it showed the
    /// change (it is on and "Separate HUD windows" is off), so this presenter
    /// draws no window of its own.
    var islandRoute: ((HUDContent, String?, TimeInterval) -> Bool)?
    var islandDismiss: (() -> Void)?

    private var panel: HUDPassivePanel?
    private var host: NSHostingView<HUDFeedbackView>?
    private let expiry: HUDExpiry
    private var displayed: HUDContent?
    private var displayedKey: String?
    private var displayedScreenID: CGDirectDisplayID?
    private var lastRequestedDisplayID: CGDirectDisplayID?
    private var announced = Set<String>()
    private var trailingAnnouncement: String?
    private var sources = Set<HUDCaptureSource>()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(timing: HUDExpiry.Timing? = nil) {
        expiry = HUDExpiry(timing: timing ?? .system)
    }

    deinit {
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    var captureWindowIDs: Set<CGWindowID> {
        guard let number = panel?.windowNumber, number > 0, let id = CGWindowID(exactly: number) else { return [] }
        return [id]
    }

    func setCaptureSuppressed(_ suppressed: Bool, source: HUDCaptureSource) {
        if suppressed {
            sources.insert(source)
            dismiss()
        } else {
            sources.remove(source)
        }
    }

    func show(title: String, detail: String?, icon: String?, key: String?, kind: HUDFeedbackKind, subject: HUDSubject? = nil,
              value: Double?, target: HUDTarget?) {
        present(title: title, detail: detail, icon: icon, key: key, kind: kind, subject: subject, value: value, target: target)
    }

    @discardableResult
    private func present(title: String, detail: String?, icon: String? = nil, key: String? = nil,
                         kind: HUDFeedbackKind, subject: HUDSubject? = nil, value: Double? = nil, target: HUDTarget? = nil,
                         preferences: HUDPreferences = .read(), contextOverride: HUDPresentationContext? = nil) -> Bool {
        guard let app = NSApp, !HUDPolicy.isAudioOverload(title: title, detail: detail) else { return false }
        guard HUDPolicy.allows(kind, preferences: preferences) else { return false }
        let status = Self.statusItemAnchor?()
        let context = contextOverride ?? liveContext(menuOpen: status?.menuOpen ?? false, app: app,
                                                     repeats: kind == .volume || kind == .brightness)
        guard HUDPolicy.allows(kind, preferences: preferences, context: context) else {
            // Hide what is up only if this context would hide it too, so a
            // later tick over full screen doesn't take down a refusal.
            if displayed.map({ context.suppresses($0.kind) }) ?? true { dismiss() }
            return false
        }

        if let islandRoute, HUDPolicy.islandTakes(kind, subject: subject, detail: detail,
                                                  value: preferences.valuesEnabled ? value : nil) {
            let routed = HUDContent(title: String(title.prefix(88)), detail: detail.map { String($0.prefix(240)) },
                                    icon: icon, kind: kind,
                                    value: preferences.valuesEnabled && (kind == .volume || kind == .brightness)
                                        ? value.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } : nil)
            if islandRoute(routed, key, kind.displayDuration(title: routed.title, detail: routed.detail)) {
                if panel?.isVisible == true { dismiss() }
                return true
            }
        }

        let isVisible = panel?.isVisible == true
        var requestedDisplay: CGDirectDisplayID?
        if preferences.screen == .affected, case .display(let id)? = target, id != 0 { requestedDisplay = id }
        if !isVisible {
            guard let placement = resolveFrame(preferences: preferences, target: target, statusItem: status?.bounds)
            else { return false }
            let panel = panel ?? makePanel()
            panel.setFrame(placement.frame, display: false)
            displayedScreenID = placement.screenID
            lastRequestedDisplayID = requestedDisplay
        } else if let requestedDisplay, requestedDisplay != lastRequestedDisplayID {
            lastRequestedDisplayID = requestedDisplay
            // A different exact device begins its own burst on that display.
            // Pointer movement, stale display IDs and repeated ticks do not.
            if requestedDisplay != displayedScreenID,
               let placement = resolveFrame(preferences: preferences, target: target, statusItem: status?.bounds),
               placement.screenID == requestedDisplay {
                panel?.setFrame(placement.frame, display: true)
                displayedScreenID = placement.screenID
                announced.removeAll(keepingCapacity: true)
                trailingAnnouncement = nil
            }
        }

        let content = HUDContent(title: String(title.prefix(88)), detail: detail.map { String($0.prefix(240)) },
                                 icon: icon, kind: kind,
                                 value: preferences.valuesEnabled && (kind == .volume || kind == .brightness)
                                    ? value.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } : nil)
        if displayed != content {
            displayed = content
            host?.rootView = HUDFeedbackView(content: content)
        }
        displayedKey = key.map { String($0.prefix(120)) }
        if !isVisible, let panel { AOMHUDWindow.present(panel) }
        announce(content, key: displayedKey)
        expiry.refresh(duration: kind.displayDuration(title: content.title, detail: content.detail)) { [weak self] in
            self?.expire()
        }
        return true
    }

    /// Capture and other protections order out immediately, not by fading
    /// content through a screen grab. Hidden views keep no previous payload.
    func dismiss(key: String? = nil) {
        if key == nil { islandDismiss?() }
        if let key, String(key.prefix(120)) != displayedKey { return }
        expiry.cancel()
        if let panel, panel.isVisible { panel.orderOut(nil) }
        if displayed != nil {
            displayed = nil
            host?.rootView = HUDFeedbackView(content: nil)
        }
        displayedKey = nil
        displayedScreenID = nil
        lastRequestedDisplayID = nil
        announced.removeAll(keepingCapacity: true)
        trailingAnnouncement = nil
    }

    private func expire() {
        if let trailingAnnouncement, let app = NSApp,
           !liveContext(menuOpen: Self.statusItemAnchor?().menuOpen ?? false, app: app).suppressesFeedback {
            postAnnouncement(trailingAnnouncement, priority: .low)
        }
        dismiss()
    }

    /// `repeats`: one of a run of values. The island shows those, so this
    /// window is never up during them, and each step of a volume wheel asked
    /// the window server whether the screen is locked; the cache that hears of
    /// locking and unlocking does for a figure (9.3.1).
    private func liveContext(menuOpen: Bool, app: NSApplication, repeats: Bool = false) -> HUDPresentationContext {
        let presentation = app.currentSystemPresentationOptions
        return HUDPresentationContext(
            // Read Secure Event Input on every offer, but don't repeat a
            // synchronous WindowServer session query for an already visible
            // key-repeat burst. A locked session hides every kind; secure
            // input alone still lets a refusal or countdown through.
            secureInput: IsSecureEventInputEnabled(),
            locked: panel?.isVisible != true && (repeats ? ScreenLock.isLockedForPolling : ScreenLock.isLocked),
            fullScreen: presentation.contains(.fullScreen) || app.keyWindow?.styleMask.contains(.fullScreen) == true,
            recording: sources.contains(.stillCapture) || sources.contains(.recording),
            presenting: presentation.contains(.hideMenuBar)
                || presentation.contains(.disableProcessSwitching),
            menuOpen: menuOpen
        )
    }

    private func resolveFrame(preferences: HUDPreferences, target: HUDTarget?,
                              statusItem: CGRect?) -> (frame: CGRect, screenID: CGDirectDisplayID)? {
        let screens = NSScreen.screens
        var placement = target == .statusItem ? HUDPlacement.menuItem : preferences.placement
        // 9.3.1: the open menu bar panel hangs from the same icon, over this
        // window: why a tile's press did nothing was said behind it.
        if placement == .menuItem, AOMStatusPanelController.shared.isShown { placement = .topCenter }
        let statusScreen = statusItem.flatMap { item in
            screens.first { NSMouseInRect(CGPoint(x: item.midX, y: item.midY), $0.frame, false) }
        }
        let screen: NSScreen?
        if preferences.screen == .cursor || target == .pointer {
            screen = NSScreen.underPointer
        } else if case .display(let id)? = target {
            screen = screens.first { id != 0 && $0.displayID == id } ?? NSScreen.underPointer
        } else if placement == .menuItem, let statusScreen {
            screen = statusScreen
        } else {
            screen = NSApp.keyWindow?.screen ?? NSScreen.underPointer
        }
        guard let screen else { return nil }
        let usable = HUDAnchorLayout.usableFrame(screen: screen.frame, visible: screen.visibleFrame, insets: screen.safeAreaInsets)
        let size = preferences.size == .compact ? CGSize(width: 248, height: 64) : CGSize(width: 312, height: 70)
        let matchedAnchor = statusItem.flatMap { item in
            NSMouseInRect(CGPoint(x: item.midX, y: item.midY), screen.frame, false) ? item : nil
        }
        return HUDAnchorLayout.frame(size: size, usable: usable, placement: placement, statusItem: matchedAnchor)
            .map { ($0, screen.displayID) }
    }

    private func makePanel() -> HUDPassivePanel {
        let panel = HUDPassivePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.identifier = Self.windowIdentifier
        panel.title = "AOM Feedback"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        // A legacy hint, not a promise that ScreenCaptureKit or another
        // application's screen share will omit this window.
        panel.sharingType = .none
        AOMHUDWindow.configure(panel)

        let host = NSHostingView(rootView: HUDFeedbackView(content: nil))
        host.sizingOptions = []
        panel.contentView = host
        self.host = host
        self.panel = panel

        let workspace = NSWorkspace.shared.notificationCenter
        for (center, notification) in [
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
            (workspace, NSWorkspace.activeSpaceDidChangeNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
        ] {
            let observer = center.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
            observers.append((center, observer))
        }
        return panel
    }

    private func announce(_ content: HUDContent, key: String?) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let text = content.announcement
        if content.value != nil {
            // Only speak the final value of a key repeat or a slider burst.
            trailingAnnouncement = text
        } else {
            trailingAnnouncement = nil
            let identity = key ?? (content.kind.rawValue + " " + text)
            guard announced.count < 8, announced.insert(identity).inserted else { return }
            postAnnouncement(text, priority: content.kind.isFailure ? .medium : .low)
        }
    }

    private func postAnnouncement(_ text: String, priority: NSAccessibilityPriorityLevel) {
        guard let app = NSApp, NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: app, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: priority.rawValue])
    }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    /// Deterministic local-only burst: never invokes the media keys, adjusts a
    /// device, moves a window, or updates the user's feedback preferences.
    func showPreview() {
        dismiss()
        let preferences = HUDPreferences(mode: .all, placement: .bottomCenter, gesturesEnabled: false, completionsEnabled: false)
        var windowIDs: [Int] = []
        var originalFrame: CGRect?
        var frameStable = true
        for tick in 1...10 {
            if present(title: "AOM Volume", detail: "Preview", key: "preview.volume", kind: .volume,
                       value: Double(tick) * 0.065, preferences: preferences, contextOverride: .init()),
               let panel {
                windowIDs.append(panel.windowNumber)
                if let originalFrame { frameStable = frameStable && panel.frame == originalFrame }
                else { originalFrame = panel.frame }
            }
        }
        let snapPresentations = (1...20).reduce(0) { count, _ in
            count + (present(title: "Window Snapped", detail: nil, kind: .gesture,
                             preferences: preferences, contextOverride: .init()) ? 1 : 0)
        }
        AOMPreviewLayoutReport.note("HUD Feedback", [
            "volumeTicks": windowIDs.count, "snapAttempts": 20, "snapPresentations": snapPresentations,
            "windowIDs": windowIDs, "frameStable": frameStable && !windowIDs.isEmpty, "simulated": true,
        ])
    }
    #endif
}
