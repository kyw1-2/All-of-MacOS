import AppKit

/// 9.4 (A6): one desktop, or one app in full screen, as the window server has them.
public struct AOMDesktop: Equatable, Sendable {
    /// macOS's own name for it, which stays when desktops change places. The
    /// first desktop of a Mac has an empty one, called "first" here.
    public var id: String
    public var spaceID: UInt64
    /// 1, 2, 3 … over all displays, as in "Switch to Desktop 2"; nil in full screen.
    public var number: Int?
    public var isCurrent: Bool
    /// The display's identifier, or "Main" where all displays change together.
    public var display: String
    /// In full screen: its app.
    public var app: String?
    public var pid: pid_t?

    public init(id: String, spaceID: UInt64, number: Int?, isCurrent: Bool, display: String, app: String? = nil, pid: pid_t? = nil) {
        (self.id, self.spaceID, self.number, self.isCurrent, self.display, self.app, self.pid) = (id, spaceID, number, isCurrent, display, app, pid)
    }
}

/// Which desktops there are and which one shows. Read from the window server
/// with a function macOS doesn't document; nil where it is gone.
public enum AOMDesktops {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static func function<T>(_ name: String, as type: T.Type) -> T? {
        // RTLD_DEFAULT
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }

    private static let connect = function("CGSMainConnectionID", as: Connection.self)
    private static let displays = function("CGSCopyManagedDisplaySpaces", as: Displays.self)

    public static func now() -> [AOMDesktop]? {
        guard let connect, let displays, let list = displays(connect())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let all = Self.list(list)
        return all.isEmpty ? nil : all
    }

    /// Pure.
    public static func list(_ displays: [[String: Any]]) -> [AOMDesktop] {
        var all: [AOMDesktop] = [], number = 0
        for display in displays {
            let name = display["Display Identifier"] as? String ?? "Main"
            let current = (display["Current Space"] as? [String: Any]).flatMap(spaceID)
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                guard let id = spaceID(space) else { continue }
                let uuid = (space["uuid"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "first"
                switch (space["type"] as? NSNumber)?.intValue ?? 0 {
                case 0:
                    number += 1
                    all.append(AOMDesktop(id: uuid, spaceID: id, number: number, isCurrent: id == current, display: name))
                case 4:
                    let tiles = (space["TileLayoutManager"] as? [String: Any])?["TileSpaces"] as? [[String: Any]] ?? []
                    let app = tiles.compactMap { $0["appName"] as? String }.first { !$0.isEmpty }
                    let pid = ((space["pid"] as? NSNumber) ?? (space["pid"] as? [NSNumber])?.first ?? tiles.compactMap { $0["pid"] as? NSNumber }.first)?.int32Value
                    all.append(AOMDesktop(id: uuid, spaceID: id, number: nil, isCurrent: id == current, display: name, app: app, pid: pid))
                default: continue
                }
            }
        }
        return all
    }

    private static func spaceID(_ space: [String: Any]) -> UInt64? {
        ((space["id64"] as? NSNumber) ?? (space["ManagedSpaceID"] as? NSNumber))?.uint64Value
    }

    /// Pure: the one that shows on `display`, or on the one there is.
    public static func current(_ all: [AOMDesktop], on display: String?) -> AOMDesktop? {
        let shown = all.filter(\.isCurrent)
        return shown.first { $0.display == display } ?? shown.first
    }

    /// The name the window server has for a screen.
    public static func identifier(of screen: NSScreen?) -> String? {
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
