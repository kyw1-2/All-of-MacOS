import CoreGraphics
import Foundation

// 9.0-b (AOM 9.0 redesign spec, "하나의 섬"; Dynamic Island, Flighty): the
// Live Strip and the separate volume, snap, copy and capture HUDs become one
// black island that grows out of the notch. It is minimal (a wing beside
// the notch), compact (a wing either side), expanded (9.4: an instrument — the
// most urgent thing as one large figure, three more as small rows beside it)
// or transient (a value change for 1.6 s), and gone when nothing
// runs. Pure: the app draws it (AOMIsland.swift) and places its window.

/// One thing running now, as the island shows it.
public struct AOMLiveActivity: Identifiable, Equatable {
    /// In priority order: lower wins the compact island and the top row.
    public enum Kind: String, CaseIterable {
        /// 9.0: a timer rang and waits for OK.
        case timerDone
        /// A coding agent waits for an approval.
        case agentWaiting
        case recording
        /// A class or meeting within ten minutes, or now.
        case classSoon
        case focus
        case timer
        case runbook
        /// A file copy, an upload, a download.
        case transfer
        case agentWorking
        case agentDone
        /// 9.4: a coding agent stands still until its limit begins anew.
        case agentLimit

        public var priority: Int { Self.allCases.firstIndex(of: self) ?? Self.allCases.count }
    }

    /// Status in words first; the colour only repeats it.
    public enum Tone: String, Equatable {
        case neutral, attention, live, done
    }

    public struct Action: Identifiable, Equatable {
        public var id: String
        public var title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public var id: String
    public var kind: Kind
    public var symbol: String
    /// The compact left wing and the row's title: "Focus", "Claude Code".
    public var leading: String
    /// The compact right wing: "42:10", "12m", "3 of 7". Empty draws the
    /// minimal island (a dot in one wing).
    public var trailing: String
    /// The expanded row's second part: "Approval · Terminal 2".
    public var detail: String
    public var tone: Tone
    /// 0…1 for a ring; nil draws none.
    public var progress: Double?
    /// At most two; the first is what clicking the row does.
    public var actions: [Action]
    public var since: Date

    public static let actionLimit = 2

    public init(id: String, kind: Kind, symbol: String, leading: String, trailing: String = "", detail: String = "",
                tone: Tone = .neutral, progress: Double? = nil, actions: [Action] = [], since: Date = .distantPast) {
        self.id = id
        self.kind = kind
        self.symbol = symbol
        self.leading = leading
        self.trailing = trailing
        self.detail = detail
        self.tone = tone
        self.progress = progress.map { min(1, max(0, $0)) }
        self.actions = Array(actions.prefix(Self.actionLimit))
        self.since = since
    }

    /// The detail beside the header row's large figure, without what the
    /// figure says already: "Terminal 2" next to "Waiting", nothing next to
    /// "12m" for "Starts in 12 min".
    public var headerDetail: String {
        detail.components(separatedBy: AOMMetaSeparator.value)
            .filter { $0 != trailing && !(kind == .classSoon && $0.hasPrefix("Starts in ")) }
            .joined(separator: AOMMetaSeparator.value)
    }

    /// A detail whole, then without its last part and so on: a row takes the
    /// longest that fits, so no word is cut.
    public static func shorter(_ detail: String) -> [String] {
        let parts = detail.components(separatedBy: AOMMetaSeparator.value)
        return parts.indices.map { parts.dropLast($0).joined(separator: AOMMetaSeparator.value) }
    }

    /// Whether what the right wing says is a figure ("42:10", "12m") and not a
    /// word ("Waiting"): the open island writes the one as large as it goes.
    public var hasFigure: Bool { trailing.contains(where: \.isNumber) }

    /// "Claude Code, Needs approval, Terminal 2" for VoiceOver, without
    /// repeating what the figure already says.
    public var spoken: String {
        [leading, trailing, headerDetail].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// A value AOM just changed — volume, brightness — or a snap, a copy or a
/// capture in a word or two. Repeats of the same `key` update the one island
/// in place. What failed, or has more to say, has a window of its own.
public struct AOMIslandTransient: Equatable {
    public var key: String
    public var symbol: String
    public var title: String
    /// 0…1 draws a bar and its percent.
    public var value: Double?
    public var detail: String?
    public var duration: TimeInterval

    public init(key: String, symbol: String, title: String, value: Double? = nil, detail: String? = nil,
                duration: TimeInterval = 1.6) {
        self.key = key
        self.symbol = symbol
        self.title = title
        self.value = value.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.detail = detail.flatMap { $0.isEmpty ? nil : $0 }
        self.duration = max(1.6, duration)
    }

    /// "37" for a value; the detail otherwise.
    public var trailing: String {
        if let value { return String(Int((value * 100).rounded())) }
        return detail ?? ""
    }

    public var spoken: String { [title, value.map { "\(Int(($0 * 100).rounded())) percent" } ?? detail].compactMap { $0 }.joined(separator: ", ") }
}

public enum AOMIslandMode: String, Equatable {
    case hidden, minimal, compact, expanded, transient
}

/// 9.2: what the island listens for. It used to read the pointer ten times a
/// second for as long as it showed, which with a coding agent at work is hours.
public enum AOMIslandPointer: Equatable {
    /// Nothing to open.
    case none
    /// Only a click on it: the minimal island follows no pointer.
    case click
    /// The pointer coming in, or a click.
    case hover
    /// It is open: only the pointer leaving.
    case open
}

public enum AOMIslandModel {
    /// What the expanded island shows: the first activity large and three more
    /// beside it.
    public static let expandedLimit = 4

    /// Most urgent first; one kind keeps its oldest first.
    public static func ordered(_ activities: [AOMLiveActivity]) -> [AOMLiveActivity] {
        activities.sorted { a, b in
            if a.kind.priority != b.kind.priority { return a.kind.priority < b.kind.priority }
            if a.since != b.since { return a.since < b.since }
            return a.id < b.id
        }
    }

    public static func primary(_ activities: [AOMLiveActivity]) -> AOMLiveActivity? { ordered(activities).first }

    /// The second activity, shown as a detached circle beside a compact
    /// island; nil when there is one, or when the island is open.
    public static func detached(_ activities: [AOMLiveActivity], mode: AOMIslandMode) -> AOMLiveActivity? {
        guard mode == .compact || mode == .minimal else { return nil }
        let list = ordered(activities)
        return list.count > 1 ? list[1] : nil
    }

    /// The open island's rows and how many more there are.
    /// 9.5.9: `page` turns the small rows on, and round again at the end; those
    /// past the fourth were only counted.
    public static func expanded(_ activities: [AOMLiveActivity], page: Int = 0) -> (rows: [AOMLiveActivity], more: Int) {
        let list = ordered(activities), more = max(0, list.count - expandedLimit)
        guard more > 0 else { return (list, 0) }
        let size = expandedLimit - 1, others = list.dropFirst(), pages = (others.count + size - 1) / size
        // The last ones fill their page, so the island keeps its height.
        let start = min(max(0, page) % pages * size, others.count - size)
        return ([list[0]] + others.dropFirst(start).prefix(size), more)
    }

    /// What the island is now. A value change wins for its 1.6 s unless the
    /// pointer has opened the island; nothing running hides it.
    public static func mode(_ activities: [AOMLiveActivity], transient: AOMIslandTransient?, hovering: Bool) -> AOMIslandMode {
        if hovering, !activities.isEmpty { return .expanded }
        if transient != nil { return .transient }
        guard let first = primary(activities) else { return .hidden }
        return first.trailing.isEmpty ? .minimal : .compact
    }

    /// What the island listens for now. An agent at work has nothing to say
    /// for up to six hours, so the pointer isn't followed then, a value change
    /// over it included; a click opens it.
    public static func pointer(_ mode: AOMIslandMode, activities: [AOMLiveActivity]) -> AOMIslandPointer {
        guard mode != .hidden, let first = primary(activities) else { return .none }
        if mode == .expanded { return .open }
        return first.trailing.isEmpty ? .click : .hover
    }

    /// An agent that starts waiting is said once, not on every refresh.
    public static func newlyWaiting(_ activities: [AOMLiveActivity], announced: Set<String>) -> [AOMLiveActivity] {
        activities.filter { $0.kind == .agentWaiting && !announced.contains($0.id) }
    }

    /// "42:10", "1:15:03": a running timer says its hours.
    public static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

/// Where the island and its window sit. The window is one fixed transparent
/// panel at the notch, large enough for the expanded island and the
/// detached circle; the island grows inside it, so the morph is one
/// SwiftUI animation and the window never moves.
public struct AOMIslandGeometry: Equatable {
    public static let minimalWing: CGFloat = 26
    public static let compactWing: CGFloat = 92
    /// A state word gets room beside the notch without making compact wider
    /// than the single-activity expanded island.
    public static let compactWordWing: CGFloat = 132
    /// A value change's wings grow for a longer title ("Window Snapped").
    public static let transientWing: ClosedRange<CGFloat> = 92...160
    /// Open for one thing alone, and with others beside it (9.4).
    public static let expandedWidth: ClosedRange<CGFloat> = 400...500
    public static let rowHeight: CGFloat = 32
    /// Under the notch: the large figure with its buttons, or three rows. On a
    /// capsule the names that stand beside a notch have a line of their own.
    public static let heroHeight: CGFloat = 108
    public static let heroNames: CGFloat = 32
    public static let detachedSize: CGFloat = 26
    public static let detachedGap: CGFloat = 6
    /// Without a notch the island is a capsule this far under the menu bar.
    public static let pillGap: CGFloat = 8
    public static let pillHeight: CGFloat = 30

    /// The panel, in screen coordinates.
    public var panel: CGRect
    /// The notch, in panel coordinates from the top-left; zero without one.
    public var notch: CGRect
    public var notched: Bool
    /// The menu bar's height (the notch's height on a notched display).
    public var barHeight: CGFloat

    public init(panel: CGRect, notch: CGRect, notched: Bool, barHeight: CGFloat) {
        self.panel = panel
        self.notch = notch
        self.notched = notched
        self.barHeight = barHeight
    }

    public static func place(screen: CGRect, visibleTop: CGFloat, safeTop: CGFloat,
                             leftArea: CGFloat, rightArea: CGFloat) -> AOMIslandGeometry {
        let notched = safeTop > 0 && leftArea > 0 && rightArea > 0
        let notchWidth = notched ? max(0, screen.width - leftArea - rightArea) : 0
        let barHeight = notched ? safeTop : max(0, screen.maxY - visibleTop)
        let half = max(expandedWidth.upperBound / 2, notchWidth / 2 + transientWing.upperBound) + detachedGap + detachedSize + 8
        let height = (notched ? barHeight : pillGap + heroNames) + heroHeight + 8
        let midX = notched ? screen.minX + leftArea + notchWidth / 2 : screen.midX
        let x = min(max(screen.minX, midX - half), screen.maxX - half * 2)
        let top = notched ? screen.maxY : visibleTop
        let panel = CGRect(x: x, y: top - height, width: half * 2, height: height)
        let notch = notched ? CGRect(x: midX - x - notchWidth / 2, y: 0, width: notchWidth, height: barHeight) : .zero
        return AOMIslandGeometry(panel: panel, notch: notch, notched: notched, barHeight: barHeight)
    }

    /// The island's rectangle for a mode and row count, in panel
    /// coordinates from the top-left.
    /// The wing a value change needs for its title: about 7.5 pt a
    /// character at Callout semibold, plus the glyph and padding.
    public static func wing(for title: String) -> CGFloat {
        min(transientWing.upperBound, max(transientWing.lowerBound, CGFloat(title.count) * 7.5 + 44))
    }

    /// Title 3 semibold rounded letters measure about 7.8 pt at 15 pt. The
    /// insets leave the text whole; figures keep the usual wing.
    public static func compactTrailingWing(for text: String) -> CGFloat {
        guard text.contains(where: \.isLetter) else { return compactWing }
        let needed = (CGFloat(text.count) * 7.8 + 22).rounded(.up)
        return min(compactWordWing, max(compactWing, needed))
    }

    /// Compact wings for a state word. The right wing grows for the word and
    /// the name wing gives up only what it can spare, so the closed island
    /// never grows wider than the expanded island for one activity.
    public static func compactWings(for trailing: String, notchWidth: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
        let trailing = compactTrailingWing(for: trailing)
        guard trailing > compactWing else { return (compactWing, compactWing) }
        let room = expandedWidth.lowerBound - notchWidth - trailing
        return (min(compactWing, max(minimalWing, room)), trailing)
    }

    /// The compact island for an activity's trailing text.
    public func compactIsland(trailing: String) -> CGRect {
        let wings = Self.compactWings(for: trailing, notchWidth: notched ? notch.width : 0)
        let top: CGFloat = notched ? 0 : Self.pillGap
        let bar = notched ? barHeight : Self.pillHeight
        let width = notched ? notch.width + wings.leading + wings.trailing : wings.leading + wings.trailing + 16
        let x = notched ? notch.minX - wings.leading : panel.width / 2 - width / 2
        return CGRect(x: x, y: top, width: width, height: bar)
    }

    public func island(_ mode: AOMIslandMode, rows: Int = 1, wing: CGFloat = compactWing) -> CGRect {
        let midX = notched ? notch.midX : panel.width / 2
        let top: CGFloat = notched ? 0 : Self.pillGap
        let bar = notched ? barHeight : Self.pillHeight
        let base = notched ? notch.width : 0
        switch mode {
        case .hidden:
            return CGRect(x: midX - base / 2, y: top, width: base, height: notched ? barHeight : 0)
        case .minimal:
            // One wing, on the right: the notch keeps its left edge.
            let width = notched ? base + Self.minimalWing : Self.minimalWing * 3
            let x = notched ? notch.minX : midX - width / 2
            return CGRect(x: x, y: top, width: width, height: bar)
        case .compact, .transient:
            let side = mode == .transient ? wing : Self.compactWing
            let width = notched ? base + side * 2 : side * 2 + 16
            return CGRect(x: midX - width / 2, y: top, width: width, height: bar)
        case .expanded:
            let width = max(rows > 1 ? Self.expandedWidth.upperBound : Self.expandedWidth.lowerBound, base + 40)
            let height = (notched ? barHeight : Self.heroNames) + Self.heroHeight
            return CGRect(x: midX - width / 2, y: top, width: width, height: height)
        }
    }

    /// The detached circle, to the right of the compact or minimal island.
    public func detached(beside island: CGRect) -> CGRect {
        let size = Self.detachedSize
        return CGRect(x: island.maxX + Self.detachedGap, y: island.midY - size / 2, width: size, height: size)
    }

    /// The part that opens the island under the pointer: the island itself
    /// below the menu bar, and exactly the notch inside it, so the menu bar
    /// items beside the notch keep their clicks. 9.3.1: with no notch, the
    /// circle of a `second` activity opens it too; a click on it fell through
    /// to the window underneath.
    public func hoverZone(_ mode: AOMIslandMode, rows: Int, second: Bool = false, trailing: String = "") -> CGRect {
        if notched, mode != .expanded { return notch }
        let rect = mode == .compact ? compactIsland(trailing: trailing) : island(mode, rows: rows)
        return second ? rect.union(detached(beside: rect)) : rect
    }

    /// A panel point (top-left origin) for a screen point.
    public func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - panel.minX, y: panel.maxY - point.y)
    }

    /// A panel rectangle (top-left origin) on the screen.
    public func onScreen(_ rect: CGRect) -> CGRect {
        CGRect(x: panel.minX + rect.minX, y: panel.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
