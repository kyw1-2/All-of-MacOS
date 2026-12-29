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
            let element = AOMAX.app(pid)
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
}
