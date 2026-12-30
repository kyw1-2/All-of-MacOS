import AppKit

/// An AX item has one reported position, not one copy per display. These are
/// observations at the last read, never destinations or per-display settings.
struct MenuBarPositionReview {
    struct Screen: Equatable, Identifiable {
        let id: CGDirectDisplayID
        let name: String
        let geometry: MenuBarStripPolicy.Display
        var mirrored = false

        /// Translate global AX coordinates before projecting a reading,
        /// including for displays to the left of the primary.
        func span(of rect: CGRect?, width: CGFloat) -> ClosedRange<CGFloat>? {
            let screen = geometry.frame
            guard !mirrored, width.isFinite, width > 0, screen.width.isFinite, screen.width > 0,
                  let rect, !rect.isInfinite, rect.width > 0, rect.height > 0,
                  screen.intersects(rect) else { return nil }
            let start = max(0, (rect.minX - screen.minX) / screen.width)
            let end = min(1, (rect.maxX - screen.minX) / screen.width)
            guard start.isFinite, end.isFinite, start < end else { return nil }
            return (start * width)...(end * width)
        }
    }

    enum State: String {
        case onDisplay = "On display"
        case notch = "Behind the notch"
        case edge = "Cut off at the edge"
        case outside = "Off screen"
        case missing = "Not found"
        case mirrored = "On mirrored displays"

        var searchTerms: String {
            switch self {
            case .onDisplay: return "화면"
            case .notch: return "overflow 노치 가림"
            case .edge: return "overflow 화면 경계"
            case .outside: return "overflow offscreen 화면 밖"
            case .missing: return "위치 미상"
            case .mirrored: return "mirroring 미러링"
            }
        }
    }

    struct Position: Equatable {
        let state: State
        var screen: Screen? = nil
        var isObstructed: Bool { state == .notch || state == .edge || state == .outside }
        var label: String {
            guard let screen else { return state.rawValue }
            return state == .onDisplay ? screen.name : "\(screen.name), \(state.rawValue)"
        }
    }

    let screens: [Screen]
    let positions: [String: Position]
    let gaps: [AOMMenuShelfProbe.Gap]
    let stale: Bool

    init(items: [MenuBarLayoutItem], screens: [Screen], gaps: [AOMMenuShelfProbe.Gap] = [], stale: Bool = false) {
        self.screens = stale ? [] : screens
        self.gaps = gaps
        self.stale = stale
        var readings: [String: Position] = [:]
        // A collapsed divider intentionally sends hidden icons off screen.
        // A scan may temporarily reveal them, so neither position is evidence of overflow.
        if !stale {
            for entry in items where entry.section == .shown {
                readings[entry.id] = Self.position(of: entry.item.frame, on: screens)
            }
        }
        positions = readings
    }

    func invalidated() -> Self { Self(items: [], screens: [], gaps: gaps, stale: true) }

    static func position(of frame: CGRect?, on screens: [Screen]) -> Position {
        guard let frame, !screens.isEmpty, !frame.isInfinite, frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.size.width.isFinite, frame.size.height.isFinite,
              frame.size.width > 0, frame.size.height > 0 else { return Position(state: .missing) }
        let owners = screens.filter { $0.geometry.frame.contains(frame) }
        guard let owner = owners.first else {
            let clipped = screens.contains { $0.geometry.frame.intersects(frame) }
            return Position(state: clipped ? .edge : .outside)
        }
        guard owners.count == 1, !owner.mirrored else { return Position(state: .mirrored) }
        let clear = MenuBarLayoutPolicy.isVisible(frame, displays: [owner.geometry])
        return Position(state: clear ? .onDisplay : .notch, screen: owner)
    }

    /// Keep the gap distinct from the screen edge, and both distinct from
    /// an app with no position or an ambiguous mirrored coordinate.
    var summary: String {
        if stale { return "Layout changed. Read Icons Again to check positions." }
        let counts = Dictionary(grouping: positions.values, by: \.state).mapValues(\.count)
        var parts: [String] = []
        if let n = counts[.notch] { parts.append("\(n) behind the notch") }
        if let n = counts[.edge] { parts.append("\(n) cut off at the edge") }
        if let n = counts[.outside] { parts.append("\(n) off screen") }
        if let n = counts[.missing] { parts.append("\(n) not found") }
        if let n = counts[.mirrored] { parts.append("\(n) on mirrored displays") }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        if screens.count == 1 { return screens[0].name }
        return "\(screens.count) displays, one shared layout"
    }

    /// Only verified collisions belong in the visible shortcuts, not a
    /// hidden lane, an unknown position or a mirrored coordinate.
    func obstructions(in shown: [MenuBarLayoutItem]) -> [MenuBarLayoutItem] {
        shown.filter { entry in
            entry.section == .shown && positions[entry.id]?.isObstructed == true
        }
    }

    var mirrored: Bool {
        screens.contains { $0.mirrored } || positions.values.contains { $0.state == .mirrored }
    }

    /// What the reading means in one line. A position that wasn't found is not
    /// called hidden, and a mirrored one is not called seen.
    var headline: String {
        let states = Set(positions.values.map(\.state))
        if positions.values.contains(where: \.isObstructed) { return "Some icons can’t be seen" }
        if states.contains(.missing) { return "Some icons weren’t found" }
        if !gaps.isEmpty { return "Some icons weren’t checked" }
        return states == [.onDisplay] ? "Every shown icon can be seen" : "Shown at last read"
    }

    var hasWarning: Bool {
        stale || positions.values.contains { $0.state != .onDisplay && $0.state != .mirrored }
    }

    @MainActor static func currentScreens() -> [Screen] {
        let screens = NSScreen.screens
        guard let primary = screens.first?.frame.height else { return [] }
        let names = screens.map { $0.localizedName }
        let result: [Screen] = screens.enumerated().compactMap { index, screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
            let raw = names[index]
            let name = names.filter { $0 == raw }.count > 1 ? "\(raw) (\(index + 1))" : raw
            let frame = MenuBarStripPolicy.axRect(screen.frame, primaryHeight: primary)
            let notch = GestureHUD.notchRect(screen).map { MenuBarStripPolicy.axRect($0, primaryHeight: primary) }
            return Screen(id: id, name: name, geometry: .init(frame: frame, notch: notch),
                          mirrored: CGDisplayIsInMirrorSet(id) != 0)
        }
        // Do not infer an off-screen icon from an incomplete list of screens.
        return result.count == screens.count ? result : []
    }
}
