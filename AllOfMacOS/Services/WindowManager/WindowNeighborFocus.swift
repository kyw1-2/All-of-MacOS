import AOMCore
import AppKit
import ApplicationServices

/// 9.6: Focus Window Left, Right, Above and Below. The keyboard goes to the
/// window that lies that way on this display and Space; no window moves, and
/// nothing is read before the action runs.
@MainActor
enum WindowNeighborFocus {
    static let directions: [ActionType: NeighborWindow.Direction] = [
        .focusWindowLeft: .left, .focusWindowRight: .right, .focusWindowUp: .up, .focusWindowDown: .down,
    ]

    /// A window that shows less than this is behind the others.
    private static let leastShown = 0.04
    /// Windows asked before giving up: one that closes meanwhile, or a palette.
    private static let tries = 4

    /// Counted, so that an earlier press doesn't take the keyboard back.
    private static var turn = 0

    static func focus(_ direction: NeighborWindow.Direction, from target: WindowManager.Target, frame: CGRect,
                      completion: @escaping (Bool) -> Void) {
        turn += 1
        let screens = WindowManager.shared.screens().map(\.frame), own = ProcessInfo.processInfo.processIdentifier
        guard let display = WindowGeometry.screenIndex(for: frame, screens: screens) else { completion(false); return }
        // The window server lists front to back, this Space only when on screen.
        let shown = SwitcherWindowReader.serverWindows().filter { $0.isOnScreen && $0.layer == 0 && $0.alpha > 0 }
        let origin = shown.firstIndex { $0.pid == target.pid && SwitcherWindowList.close($0.frame, frame) }
        let running = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let windows = shown.indices.compactMap { index -> NeighborWindow.Candidate? in
            let window = shown[index]
            guard index != origin, window.pid != own, let app = running[window.pid], app.activationPolicy == .regular, !app.isHidden,
                  window.frame.width >= SwitcherWindowList.minimumSize.width, window.frame.height >= SwitcherWindowList.minimumSize.height,
                  WindowGeometry.screenIndex(for: window.frame, screens: screens) == display,
                  NeighborWindow.visibleShare(of: window.frame, behind: shown[..<index].map(\.frame)) >= leastShown else { return nil }
            return .init(id: window.windowID, frame: window.frame)
        }
        let owners = Dictionary(shown.map { ($0.windowID, $0.pid) }, uniquingKeysWith: { first, _ in first })
        for window in NeighborWindow.ordered(from: frame, direction, among: windows).prefix(tries) {
            guard let pid = owners[window.id],
                  let found = WindowManager.shared.window(matching: window.frame, pid: pid, tolerance: 3)?.target,
                  let facts = AOMAX.windowFacts(found.window), facts.isStandard, !facts.isMinimized,
                  !Workspaces.shared.holds(found), !WindowStash.shared.holds(found) else { continue }
            bringForward(found)
            confirm(found, from: target.pid, turn: turn, since: Date(), completion: completion)
            return
        }
        GestureHUD.shared.show(title: "No window \(direction.place)", icon: "macwindow")
        completion(true)
    }

    private static func bringForward(_ target: WindowManager.Target) {
        AXUIElementSetMessagingTimeout(target.window, 0.25)
        AXUIElementPerformAction(target.window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(target.window, kAXMainAttribute as CFString, kCFBooleanTrue)
        NSRunningApplication(processIdentifier: target.pid)?.activate(options: [])
    }

    /// Done only when the keyboard is really there; asked for a second at most.
    private static func confirm(_ target: WindowManager.Target, from origin: pid_t, turn: Int, since start: Date, askedAgain: Bool = false,
                                completion: @escaping (Bool) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            MainActor.assumeIsolated {
                let now = WindowManager.shared.captureTarget()
                if let now, now.pid == target.pid, CFEqual(now.window, target.window) {
                    completion(true)
                    return
                }
                // 9.6.2: pressed again, or gone to another app by hand meanwhile.
                guard turn == Self.turn, now.map({ $0.pid == origin || $0.pid == target.pid }) ?? true else {
                    completion(false)
                    return
                }
                let waited = Date().timeIntervalSince(start)
                guard waited < 1 else {
                    GestureHUD.shared.show(title: "The window didn’t come forward", detail: "Its app didn’t take the keyboard", icon: "macwindow", kind: .failure)
                    completion(false)
                    return
                }
                // One more push, for an app that was slow to answer.
                let push = !askedAgain && waited > 0.35
                if push { bringForward(target) }
                confirm(target, from: origin, turn: turn, since: start, askedAgain: askedAgain || push, completion: completion)
            }
        }
    }
}
