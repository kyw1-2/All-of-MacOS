import AppKit
import SwiftUI

/// Top-level navigation hubs for All of MacOS.
public enum AOMMainTab: String, CaseIterable, Identifiable, Sendable {
    case home = "Home"
    case gestures = "Gestures & Automation"
    case snapping = "Window Snapping"
    case capture = "Capture & Studio"
    case clipboard = "Clipboard Memory"
    case audio = "Audio"
    case tools = "System Tools"
    case insights = "Statistics"
    // 3.4 productivity pages (after Insights so ⌘1…⌘8 and the preview tab
    // numbers of the earlier pages stay as they were).
    case folderRules = "Folder Rules"
    case textActions = "Text Actions"
    case files = "Files"
    case focus = "Focus"
    case menuBar = "Menu Bar"

    public var title: String {
        switch self {
        // 9.0 (redesign spec): the home is Today, a board of what comes next.
        case .home: return "Today"
        case .gestures: return "Automation"
        case .snapping: return "Window Tiling"
        case .capture: return "Capture"
        case .clipboard: return "Clipboard"
        case .audio: return "Audio"
        case .tools: return "System Tools"
        // 6.11: what it shows — the activity log and its statistics.
        // 9.0: a weekly poster first, so it is the week's Recap.
        case .insights: return "Recap"
        case .folderRules: return "Folder Rules"
        case .textActions: return "Text Actions"
        case .files: return "Files"
        case .focus: return "Focus"
        case .menuBar: return "Menu Bar"
        }
    }

    public var subtitle: String { aomSubtitleMetadata.subtitle }

    private var aomSubtitleMetadata: (subtitle: String, sidebarSymbol: String) {
        switch self {
        case .home: return ("What comes next today", "sun.horizon")
        case .gestures: return ("Trackpad, keyboard, mouse and workflow automation", "bolt")
        case .snapping: return ("Tiling, trackpad snap, zones and display layouts", "rectangle.split.2x2")
        case .capture: return ("Screenshots, recording, annotation and OCR", "camera.viewfinder")
        case .clipboard: return ("Encrypted clipboard history, pinboards and search", "doc.on.clipboard")
        case .audio: return ("Per-app volume, the equalizer and output devices", "waveform")
        case .tools: return ("Finder, network, PDF, media and cleanup utilities", "wrench.and.screwdriver")
        case .insights: return ("This week's poster, the heatmap and what ran", "chart.bar.xaxis")
        case .folderRules: return ("Rules that tidy Downloads, Desktop and other folders", "folder.badge.gearshape")
        case .textActions: return ("A bar of actions over the text you select", "character.cursor.ibeam")
        case .files: return ("Open and Save dialog shortcuts, a drop shelf and recent files", "folder")
        case .focus: return ("Quitting idle apps, a memory saver and break reminders", "timer")
        case .menuBar: return ("Weather, hidden icons, search, layout and menu bar extras", "menubar.rectangle")
        }
    }

    /// Outline symbol for the sidebar (the system tints it with the accent).
    public var sidebarSymbol: String { aomSubtitleMetadata.sidebarSymbol }

    // 7.42 (U-01): `shortcutKey` (⌘1…⌘9 by declaration order) is gone.
    // Page shortcuts follow the sidebar since 7.40.2; use `pageShortcut` /
    // `pageShortcutLabel` (AOMPageCommands.swift).
}

/// 7.56 (audit, 2026-12-14): the user's scroll-bar choice. AOM keeps thin
/// overlay scrollers that hide when idle in its windows and panels — unless
/// System Settings › Appearance › Show scroll bars is "Always": then lists and
/// canvases keep the system's scrollers, as Apple's apps do. 7.54 forced the
/// overlay style even then, so that choice did nothing. A horizontal strip
/// (toolbar, chips, thumbnails) shows none either way: a bar would cover half
/// a 28 pt row, and the strip fades at its ends instead.
public enum AOMScrollBars {
    /// `AppleShowScrollBars` in the global domain: "Always", "WhenScrolling",
    /// or "Automatic" (also when unset).
    public static func alwaysShown(_ setting: String?) -> Bool { setting == "Always" }
    public static var alwaysShown: Bool { alwaysShown(UserDefaults.standard.string(forKey: "AppleShowScrollBars")) }

    /// Overlay scrollers, hidden when idle; with "Always", the system's own
    /// style, left alone. A strip (`hide`) has none at all either way.
    @MainActor public static func apply(to scroll: NSScrollView, hide: Bool = false, alwaysShown: Bool = alwaysShown) {
        if hide {
            if scroll.hasHorizontalScroller { scroll.hasHorizontalScroller = false }
            if scroll.hasVerticalScroller { scroll.hasVerticalScroller = false }
        }
        guard !alwaysShown else {
            if scroll.scrollerStyle != NSScroller.preferredScrollerStyle { scroll.scrollerStyle = NSScroller.preferredScrollerStyle }
            return
        }
        if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
        if !scroll.autohidesScrollers { scroll.autohidesScrollers = true }
    }
}

extension ScrollIndicatorVisibility {
    /// A list that shows no indicator — unless the user chose to always see
    /// scroll bars (`AOMScrollBars`). In place of `.never`, which overrides
    /// even that choice; a horizontal strip keeps `.never`.
    public static var aomQuiet: ScrollIndicatorVisibility { AOMScrollBars.alwaysShown ? .automatic : .never }
}

/// App-owned scroll views keep their native scrolling behavior without tracks.
/// Observe AppKit's resets as SwiftUI updates Lists, Forms and text editors.
/// No global preferences, method swizzling or wheel event interception.
///
/// Performance: `NSWindow.didUpdateNotification` fires after *every* event
/// (mouse move, hover, scroll, key), and the views of a window are many. They
/// are looked through after a click or a key, which is what new lists come
/// with, and not in non-activating panels — those own their scroll chrome via
/// `NativeScrollChrome` already. 9.2 (re-review 13-12): moving the pointer had
/// them looked through every second.
@MainActor
public final class AOMScrollChromePolicy {
    public static let shared = AOMScrollChromePolicy()
    private var notificationTokens: [NSObjectProtocol] = []
    /// Windows being looked through, and those asked for again meanwhile.
    private var looking = Set<ObjectIdentifier>(), asked = Set<ObjectIdentifier>()
    private var edits = TextEdits()
    private var editTask: Task<Void, Never>?

    /// Only for typing into an existing editor, never for commands or clicks.
    /// One scan after a pause, a bounded backup during sustained typing and
    /// one final look for asynchronous search results. A SwiftUI descendant
    /// may be replaced without its root changing, so keep no "scanned" mark.
    struct TextEdits {
        private var first: TimeInterval?
        private var last: TimeInterval?
        private var scanned = -TimeInterval.infinity
        private var followup: TimeInterval?

        mutating func note(at now: TimeInterval) {
            if first == nil { first = now }
            last = now
            followup = nil
        }

        var due: TimeInterval? {
            guard let first, let last else { return followup }
            return max(scanned + 1, min(last + 0.2, first + 2))
        }

        mutating func didScan(at now: TimeInterval) {
            followup = last.flatMap { $0 + 1.1 > now ? $0 + 1.1 : nil }
            first = nil
            last = nil
            scanned = now
        }
    }

    public func start() {
        guard notificationTokens.isEmpty else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResizeNotification] {
            notificationTokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    if name == NSWindow.didBecomeKeyNotification { self.followUpdates(of: window) }
                    self.look(through: window)
                }
            })
        }
        // A new list used before the deferred discovery pass gets its chrome
        // at the start of native scrolling, not on every scroll-wheel event.
        notificationTokens.append(NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification,
                                                                          object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let scroll = note.object as? NSScrollView, let window = scroll.window, Self.isManaged(window) else { return }
                self?.attachSurface(to: scroll)
            }
        })
        if let key = NSApp.keyWindow { followUpdates(of: key) }
        for window in NSApp.windows where Self.isManaged(window) { refresh(window) }
    }

    /// Per-event updates only matter for the window being used; background
    /// windows refresh when they become key again. 3.4.44: `didUpdate` is
    /// observed for the managed key window alone instead of every window, so
    /// events in panels and HUDs no longer run this block at all.
    private var updateToken: NSObjectProtocol?
    private weak var updateWindow: NSWindow?

    private func followUpdates(of window: NSWindow) {
        let target: NSWindow? = Self.isManaged(window) ? window : nil
        guard target !== updateWindow || (target != nil && updateToken == nil) else { return }
        if let updateToken { NotificationCenter.default.removeObserver(updateToken) }
        updateToken = nil
        endEdits()
        updateWindow = target
        guard let target else { return }
        updateToken = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: target,
                                                             queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let window, window.isKeyWindow, let event = NSApp.currentEvent,
                      event.type == .leftMouseUp || event.type == .keyDown else { return }
                if event.type == .keyDown, (window.firstResponder as? NSTextView)?.isEditable == true,
                   event.modifierFlags.intersection([.command, .control]).isEmpty,
                   !Self.navigationKeys.contains(event.keyCode) {
                    self?.noteEdit(in: window)
                } else {
                    self?.look(through: window)
                }
            }
        }
    }

    /// Titled app windows only. Floating, non-activating panels (clipboard
    /// shelf, Quick Access, HUDs) and system file dialogs keep their own setup.
    public static func isManaged(_ window: NSWindow) -> Bool {
        guard window.isVisible, !(window is NSSavePanel) else { return false }
        if window.styleMask.contains(.nonactivatingPanel) { return false }
        return window.styleMask.contains(.titled)
    }

    // Return, tab, esc, keypad enter, home/end/page and arrow keys. Do not
    // inspect, retain or trace what was typed.
    private static let navigationKeys: Set<UInt16> = [36, 48, 53, 76, 115, 116, 119, 121, 123, 124, 125, 126]

    private func endEdits() {
        editTask?.cancel()
        editTask = nil
        edits = TextEdits()
    }

    private func noteEdit(in window: NSWindow) {
        edits.note(at: ProcessInfo.processInfo.systemUptime)
        guard editTask == nil else { return }
        editTask = Task { [weak self, weak window] in
            while !Task.isCancelled, let self, let deadline = edits.due {
                let now = ProcessInfo.processInfo.systemUptime
                if deadline > now {
                    do { try await Task.sleep(for: .seconds(deadline - now)) } catch { return }
                    continue
                }
                guard let window, window === updateWindow, window.isKeyWindow, Self.isManaged(window) else {
                    endEdits(); return
                }
                edits.didScan(at: now)
                refresh(window)
            }
            if !Task.isCancelled { self?.editTask = nil }
        }
    }

    /// A moment from now, when what was clicked has been drawn, and a second
    /// after that for what took longer; once a second while it goes on.
    private func look(through window: NSWindow) {
        guard Self.isManaged(window) else { return }
        if updateWindow === window { endEdits() }
        let key = ObjectIdentifier(window)
        asked.insert(key)
        guard looking.insert(key).inserted else { return }
        Task { [weak self, weak window] in
            try? await Task.sleep(for: .milliseconds(100))
            if let window { self?.refresh(window) }
            while let self, self.asked.remove(key) != nil {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
                if let window { self.refresh(window) }
            }
            self?.looking.remove(key)
        }
    }

    private func refresh(_ window: NSWindow) {
        guard Self.isManaged(window), let content = window.contentView else { return }
        let trace = AOMPerformance.begin("ScrollChrome.discover")
        defer { AOMPerformance.end("ScrollChrome.discover", trace) }
        attach(in: content)
    }

    /// A scroll view keeps its own `Surface`, and takes it along when it goes.
    public func attach(in view: NSView) {
        if let scroll = view as? NSScrollView { attachSurface(to: scroll) }
        for child in view.subviews { attach(in: child) }
    }

    private func attachSurface(to scroll: NSScrollView) {
        guard objc_getAssociatedObject(scroll, &Self.surfaceKey) == nil else { return }
        objc_setAssociatedObject(scroll, &Self.surfaceKey, Surface(scroll), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static var surfaceKey: UInt8 = 0

    @MainActor
    private final class Surface {
        private weak var scroll: NSScrollView?
        private var observations: [NSKeyValueObservation] = []
        private var applying = false

        init(_ scroll: NSScrollView) {
            self.scroll = scroll
            observations = [
                scroll.observe(\.hasVerticalScroller, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.apply() }
                },
                scroll.observe(\.hasHorizontalScroller, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.apply() }
                },
                scroll.observe(\.scrollerStyle, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.apply() }
                }
            ]
            apply()
        }

        private func apply() {
            guard !applying, let scroll else { return }
            applying = true
            defer { applying = false }
            // Each view's own indicator choice stays; "Always" keeps the system's.
            AOMScrollBars.apply(to: scroll)
        }
    }
}
