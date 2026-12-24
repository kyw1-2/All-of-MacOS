import AOMCore
import AppKit
import ApplicationServices

/// 9.4: the windows of one app, wherever they are: here, in the Dock, on another
/// desktop. The list is the window switcher's own.
enum AOMAppWindows {
    /// Best first. Asks the app, for at most `budget` seconds: off the main thread.
    static func entries(pid: pid_t, name: String, bundleID: String?, isHidden: Bool, budget: TimeInterval = 0.6) -> [SwitcherEntry] {
        let server = SwitcherWindowReader.serverWindows().filter { $0.pid == pid }
        let app = SwitcherWindowReader.app(pid: pid, name: name, bundleID: bundleID, isHidden: isHidden,
                                           readWindowMenu: server.contains { !$0.isOnScreen && !$0.title.isEmpty },
                                           limit: AXDeadline(perRequest: 0.25, budget: budget))
        return SwitcherWindowList.build(server: server, apps: [pid: app], recentApps: [pid])
    }

    /// What the app says of its windows.
    enum Told: Equatable { case count(Int), noAnswer }

    /// Pure: whether the app still has a window anywhere. Only a clear no is
    /// one. `spaces`: how many desktops a window that isn't on screen is on; nil
    /// where macOS doesn't tell. A closed window that its app keeps is on none.
    static func hasWindow(server: [SwitcherServerWindow], told: Told, spaces: (CGWindowID) -> Int?) -> Bool {
        guard case .count(0) = told else { return true }
        // Up to the level of a panel; above it are menus, marks and tooltips.
        let real = server.filter { (0...8).contains($0.layer) && $0.alpha > 0 && $0.frame.width >= 40 && $0.frame.height >= 40 }
        return real.contains { window in
            if window.isOnScreen { return true }
            // Unknown, with a name: it may be on another desktop.
            return spaces(window.windowID).map { $0 > 0 } ?? !window.title.isEmpty
        }
    }

    /// Off the main thread.
    static func hasWindow(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var value: CFTypeRef?
        let told: Told
        switch AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) {
        case .success: told = (value as? [AnyObject]).map { .count($0.count) } ?? .noAnswer
        case .noValue: told = .count(0)
        default: told = .noAnswer
        }
        return hasWindow(server: SwitcherWindowReader.serverWindows().filter { $0.pid == pid }, told: told, spaces: AOMSpaces.count)
    }

    /// The window under an AppKit point, from the window server alone.
    @MainActor
    static func under(_ point: CGPoint) -> (pid: pid_t, layer: Int, frame: CGRect)? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard number > 0,
              let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(number)) as? [[String: Any]])?.first,
              let layer = info[kCGWindowLayer as String] as? Int,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        return (pid, layer, frame)
    }
}

/// Desktops, as the window server knows them. Its functions have no headers:
/// they are looked up by name, only read from, and do without when they are gone.
enum AOMSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SpacesOfWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    static func function<T>(_ name: String, as type: T.Type) -> T? {
        // RTLD_DEFAULT
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }

    private static let connect = function("CGSMainConnectionID", as: Connection.self)
    private static let spacesOfWindows = function("CGSCopySpacesForWindows", as: SpacesOfWindows.self)

    static var connection: Int32? { connect?() }

    /// How many desktops a window is on.
    static func count(_ window: CGWindowID) -> Int? {
        guard let connection, let spacesOfWindows else { return nil }
        // 7: the current ones, the others and those of full screen apps.
        return (spacesOfWindows(connection, 7, [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [Any])?.count
    }
}
