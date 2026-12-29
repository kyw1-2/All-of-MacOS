import AOMCore
import AppKit
import ApplicationServices

enum MenuPath {
    static let separators: Set<Character> = [">", "›", "→", "▸"]

    /// "File > Export > PDF…" → ["File", "Export", "PDF…"].
    static func components(_ path: String) -> [String] {
        path.split(whereSeparator: { separators.contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Case- and accent-insensitive, ignoring a trailing ellipsis ("…" or "...").
    static func normalized(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("…") || text.hasSuffix(".") { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Exact title, or a whole-title `*` / `?` wildcard pattern.
    static func matches(_ title: String, _ wanted: String) -> Bool {
        let pattern = normalized(wanted)
        guard !pattern.isEmpty else { return false }
        if pattern.contains("*") || pattern.contains("?") {
            return WorkflowBranchCondition.wildcardMatches(pattern, normalized(title))
        }
        return normalized(title) == pattern
    }

    /// Chooses the item within `budget` seconds; nil means success, otherwise
    /// the reason it failed. Off the main thread, unless the app is AOM.
    static func choose(_ path: String, pid: pid_t, budget: TimeInterval = 2) -> String? {
        let parts = components(path)
        guard !parts.isEmpty else { return "The menu path is empty." }
        let limit = AXDeadline(perRequest: 0.5, budget: budget), app = AOMAX.app(pid)
        func children(_ element: AXUIElement) -> [AXUIElement] { limit.allow(element) ? AX.children(element) : [] }
        guard limit.allow(app), let bar = AOMAX.element(app, kAXMenuBarAttribute) else {
            return "The app has no accessible menu bar."
        }
        var level = children(bar)
        for (index, part) in parts.enumerated() {
            guard let item = level.first(where: { limit.allow($0) && matches(AX.string($0, kAXTitleAttribute) ?? "", part) }) else {
                return limit.isSpent ? "The app took too long to answer." : "No menu item named “\(part)”."
            }
            if index == parts.count - 1 {
                if limit.allow(item), AX.bool(item, kAXEnabledAttribute) == false { return "“\(part)” is disabled right now." }
                return AXMenuSearch.press(item) ? nil : "“\(part)” could not be chosen."
            }
            // A menu bar item or submenu item holds one AXMenu with the items.
            level = children(item).flatMap(children)
        }
        return nil
    }
}

/// Small Accessibility readers shared by the parity actions.
enum AX {
    static func children(_ element: AXUIElement) -> [AXUIElement] {
        AOMAX.attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        AOMAX.string(element, attribute)
    }
    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        AOMAX.attribute(element, attribute) as? Bool
    }
    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        AOMAX.element(element, attribute)
    }
    static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return names as? [String] ?? []
    }
    static func windows(pid: pid_t, within limit: AXDeadline) -> [AXUIElement] {
        let app = AOMAX.app(pid)
        return limit.allow(app) ? AOMAX.attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] : []
    }
    static func isStandardWindow(_ window: AXUIElement) -> Bool {
        string(window, kAXSubroleAttribute) == (kAXStandardWindowSubrole as String)
    }
}

// MARK: - Apps and windows

/// Most-recent-first list without duplicates, used for Activate Previous App.
struct RecentRing<ID: Equatable> {
    private(set) var items: [ID] = []
    let capacity: Int
    init(capacity: Int = 16) { self.capacity = max(1, capacity) }
    mutating func note(_ id: ID) {
        items.removeAll { $0 == id }
        items.insert(id, at: 0)
        if items.count > capacity { items.removeLast(items.count - capacity) }
    }
    mutating func remove(_ id: ID) { items.removeAll { $0 == id } }
    /// The most recent item that is not `current` and still passes `isAlive`.
    func previous(excluding current: ID?, isAlive: (ID) -> Bool = { _ in true }) -> ID? {
        items.first { $0 != current && isAlive($0) }
    }
}

@MainActor
final class AppActivationHistory {
    static let shared = AppActivationHistory()
    private var ring = RecentRing<pid_t>()
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        if let front = NSWorkspace.shared.frontmostApplication { note(front) }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { AppActivationHistory.shared.note(app) }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { AppActivationHistory.shared.ring.remove(pid) }
        })
    }

    private func note(_ app: NSRunningApplication) {
        guard app.activationPolicy == .regular, app.processIdentifier != getpid() else { return }
        ring.note(app.processIdentifier)
    }

    /// The apps activated most recently first, still running. Read-only, for
    /// the menu bar's tap-and-hold app switch (`AppCycle`).
    func recentPIDs() -> [pid_t] {
        ring.items.filter { NSRunningApplication(processIdentifier: $0).map { !$0.isTerminated } ?? false }
    }

    func previousApp() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return ring.previous(excluding: front) { pid in
            NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
        }.flatMap { NSRunningApplication(processIdentifier: $0) }
    }
}

/// One entry of the on-screen window list, front to back.
struct OnScreenWindow: Equatable {
    var pid: pid_t
    var layer: Int
    var bounds: CGRect
    var alpha: Double

    static func current() -> [OnScreenWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let raw = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return nil }
            return OnScreenWindow(pid: pid, layer: layer, bounds: bounds, alpha: window[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// The app whose normal window is topmost at `point` (global, top-left
    /// origin). Over the Dock, the menu bar or a panel the answer is nil, so a
    /// quit never reaches through to a window underneath.
    static func owner(at point: CGPoint, in windows: [OnScreenWindow], excluding own: pid_t) -> pid_t? {
        for window in windows where window.alpha > 0 && window.bounds.contains(point) {
            // 9.6.2: a window of AOM's own covers what is under it, as any does.
            // What AOM only draws over everything is higher up, and is no window.
            if window.pid == own {
                if (0...8).contains(window.layer) { return nil }
                continue
            }
            return window.layer == 0 ? window.pid : nil
        }
        return nil
    }
}

extension WindowGeometry {
    /// Keeps a window's place when it moves to another display: the same share
    /// of free space on each side, shrunk only when it does not fit.
    static func carried(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        let size = CGSize(width: min(window.width, target.width), height: min(window.height, target.height))
        func share(_ offset: CGFloat, _ free: CGFloat) -> CGFloat { free > 0 ? min(1, max(0, offset / free)) : 0.5 }
        let x = share(window.minX - source.minX, source.width - window.width)
        let y = share(window.minY - source.minY, source.height - window.height)
        return CGRect(x: (target.minX + x * (target.width - size.width)).rounded(),
                      y: (target.minY + y * (target.height - size.height)).rounded(),
                      width: size.width, height: size.height)
    }

    /// Left and right halves of a visible area; the right half takes any odd point.
    static func sideBySide(in visible: CGRect) -> (left: CGRect, right: CGRect) {
        let leftWidth = (visible.width / 2).rounded(.down)
        let left = CGRect(x: visible.minX, y: visible.minY, width: leftWidth, height: visible.height)
        return (left, CGRect(x: left.maxX, y: visible.minY, width: visible.width - leftWidth, height: visible.height))
    }

    static func titleMatches(_ title: String, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty, !title.isEmpty else { return false }
        if needle.contains("*") || needle.contains("?") {
            return WorkflowBranchCondition.wildcardMatches(needle.lowercased(), title.lowercased())
        }
        return title.localizedCaseInsensitiveContains(needle)
    }
}
