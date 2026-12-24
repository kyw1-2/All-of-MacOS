import AOMCore
import AppKit
import ApplicationServices

/// 9.4 (A4): a click on the Dock icon of the app in front puts it away: hidden,
/// minimized, or on to its next window. The click is only listened to. The Dock
/// itself does nothing with it when the app is in front and has a window.
@MainActor
final class DockHide: AOMExtraService {
    enum Way: String, CaseIterable {
        case hide, minimize, next
        var title: String {
            switch self {
            case .hide: "Hide"
            case .minimize: "Minimize"
            case .next: "Next Window"
            }
        }
    }

    static let wayKey = "AOMDockHide.way"
    static let spared = AOMAppList(key: "AOMDockHide.spared")
    /// Longer is the Dock's own menu; further is a drag.
    static let longest: TimeInterval = 0.3
    static let slack: CGFloat = 4

    struct Press: Equatable {
        var pid: pid_t
        var at: CGPoint
        var time: TimeInterval
    }

    /// Pure: the release makes the press a click on the app that was in front.
    nonisolated static func isClick(_ press: Press?, releasedAt point: CGPoint, time: TimeInterval, front: pid_t?) -> Bool {
        guard let press, press.pid == front, time - press.time <= longest else { return false }
        return hypot(point.x - press.at.x, point.y - press.at.y) <= slack
    }

    private let monitors = EventMonitorBag()
    private var press: Press?
    private var last: (pid: pid_t, time: TimeInterval)?

    func start() {
        monitors.addGlobal([.leftMouseDown, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseDown { self?.pressed(event) } else { self?.released(event) }
            }
        }
    }

    func stop() {
        monitors.removeAll()
        press = nil
    }

    private func pressed(_ event: NSEvent) {
        press = nil
        let point = NSEvent.mouseLocation
        guard AutomationGate.isOn, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              AOMDockPlace.isNearEdge(point, screens: NSScreen.screens.map(\.frame)),
              let front = NSWorkspace.shared.frontmostApplication, !Self.spared.contains(front.bundleIdentifier),
              // Its second click brings it back; the first one has only just hidden it.
              last.map({ $0.pid != front.processIdentifier || event.timestamp - $0.time > 0.5 }) ?? true,
              DockLookup.app(at: point)?.processIdentifier == front.processIdentifier,
              // Without a window the Dock has the app open one.
              Self.hasWindowOnScreen(front.processIdentifier) else { return }
        press = Press(pid: front.processIdentifier, at: point, time: event.timestamp)
    }

    private func released(_ event: NSEvent) {
        defer { press = nil }
        guard let front = NSWorkspace.shared.frontmostApplication,
              Self.isClick(press, releasedAt: NSEvent.mouseLocation, time: event.timestamp, front: front.processIdentifier) else { return }
        last = (front.processIdentifier, event.timestamp)
        let way = UserDefaults.standard.string(forKey: Self.wayKey).flatMap(Way.init(rawValue:)) ?? .hide
        // After the Dock has told the app of the click.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { Self.put(front, away: way) } }
    }

    private static func hasWindowOnScreen(_ pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
    }

    static func put(_ app: NSRunningApplication, away way: Way) {
        if way == .hide { app.hide(); return }
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            let element = AXUIElementCreateApplication(pid)
            let limit = AXDeadline(perRequest: 0.25, budget: 1)
            guard limit.allow(element), let windows = AOMAX.attribute(element, kAXWindowsAttribute) as? [AXUIElement] else { return }
            let open = windows.filter { limit.allow($0) && AOMAX.windowFacts($0).map { !$0.isMinimized && $0.isStandard } == true }
            switch way {
            case .hide: break
            case .minimize:
                for window in open where limit.allow(window) {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                }
            case .next:
                // They are front to back: the last one comes round.
                guard open.count > 1, let last = open.last, limit.allow(last) else { return }
                AXUIElementPerformAction(last, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(last, kAXMainAttribute as CFString, kCFBooleanTrue)
            }
        }
    }
}

/// Where the Dock is, and what belongs beside one of its icons. Pure.
enum AOMDockPlace {
    enum Side: Equatable { case bottom, left, right }

    /// As deep as the largest Dock with its magnification.
    static let deepest: CGFloat = 180

    /// Near enough to a screen's edge to be on the Dock at all, so that a click
    /// anywhere else asks nothing.
    static func isNearEdge(_ point: CGPoint, screens: [CGRect]) -> Bool {
        screens.contains { screen in
            screen.insetBy(dx: -1, dy: -1).contains(point)
                && (point.y - screen.minY <= deepest || point.x - screen.minX <= deepest || screen.maxX - point.x <= deepest)
        }
    }

    static func side(_ stored: String?) -> Side {
        switch stored {
        case "left": .left
        case "right": .right
        default: .bottom
        }
    }

    static var side: Side { side(UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation")) }

    static let gap: CGFloat = 10

    /// A panel beside its icon, inside the screen. AppKit coordinates.
    static func frame(of size: CGSize, beside item: CGRect, side: Side, in screen: CGRect) -> CGRect {
        var origin: CGPoint
        switch side {
        case .bottom: origin = CGPoint(x: item.midX - size.width / 2, y: item.maxY + gap)
        case .left: origin = CGPoint(x: item.maxX + gap, y: item.midY - size.height / 2)
        case .right: origin = CGPoint(x: item.minX - gap - size.width, y: item.midY - size.height / 2)
        }
        let room = screen.insetBy(dx: 8, dy: 8)
        origin.x = min(max(origin.x, room.minX), max(room.minX, room.maxX - size.width))
        origin.y = min(max(origin.y, room.minY), max(room.minY, room.maxY - size.height))
        return CGRect(origin: origin, size: size)
    }

    /// The pointer is on the panel, on the icon, or on its way between them.
    static func keeps(_ point: CGPoint, item: CGRect, panel: CGRect, side: Side) -> Bool {
        if panel.insetBy(dx: -10, dy: -10).contains(point) || item.insetBy(dx: -4, dy: -4).contains(point) { return true }
        switch side {
        case .bottom:
            return point.y >= item.minY && point.y <= panel.minY && abs(point.x - item.midX) <= item.width / 2 + 40
        case .left:
            return point.x >= item.minX && point.x <= panel.minX && abs(point.y - item.midY) <= item.height / 2 + 40
        case .right:
            return point.x <= item.maxX && point.x >= panel.maxX && abs(point.y - item.midY) <= item.height / 2 + 40
        }
    }
}
