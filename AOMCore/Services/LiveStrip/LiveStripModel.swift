import CoreGraphics
import Foundation

/// 8.18 (spec "AOM UI/UX 레퍼런스 300+", UI 1; NotchNook, Notch Space,
/// Dynamic Island): what is running now, gathered in one band under the
/// notch. Collapsed it shows the most urgent line; hovered it opens to at
/// most four. Each line has words for its state, never only a colour.
public struct LiveStripItem: Identifiable, Equatable {
    public enum Kind: String, CaseIterable {
        /// An agent (Claude Code, Codex) waits for an approval.
        case agentWaiting
        case recording
        /// A meeting or class that starts within ten minutes.
        case meetingSoon
        case focus
        case focusBreak
        case runbook
        /// An agent finished its turn.
        case agentDone
        case meeting
        /// An agent is working.
        case agentWorking

        /// Lower wins the collapsed line and the top of the list.
        public var rank: Int { Self.allCases.firstIndex(of: self) ?? Self.allCases.count }
    }

    public var id: String
    public var kind: Kind
    public var symbol: String
    /// "Focus", "REC", "Claude".
    public var title: String
    /// "42:10", "Waiting for approval · my-repo".
    public var detail: String
    /// 0...1 for a ring (focus, runbook); nil draws none.
    public var progress: Double?
    /// What the line's Return or click does, said for VoiceOver and the tooltip.
    public var actionTitle: String
    /// Breaks a tie between two lines of one kind: older first.
    public var since: Date

    public init(id: String, kind: Kind, symbol: String, title: String, detail: String, progress: Double? = nil,
                actionTitle: String, since: Date = .distantPast) {
        self.id = id
        self.kind = kind
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.progress = progress.map { min(1, max(0, $0)) }
        self.actionTitle = actionTitle
        self.since = since
    }

    /// "Claude, waiting for approval, my-repo" for VoiceOver.
    public var spoken: String { detail.isEmpty ? title : "\(title), \(detail)" }
}

public enum LiveStripModel {
    /// Lines shown when the band is open.
    public static let expandedLimit = 4

    /// Most urgent first; the same kind keeps its oldest first.
    public static func ordered(_ items: [LiveStripItem]) -> [LiveStripItem] {
        items.sorted { a, b in
            if a.kind.rank != b.kind.rank { return a.kind.rank < b.kind.rank }
            if a.since != b.since { return a.since < b.since }
            return a.id < b.id
        }
    }

    /// The collapsed band's one line; nil hides the band.
    public static func collapsed(_ items: [LiveStripItem]) -> LiveStripItem? { ordered(items).first }

    /// The open band's lines and how many more wait below them.
    public static func expanded(_ items: [LiveStripItem]) -> (lines: [LiveStripItem], more: Int) {
        let all = ordered(items)
        return (Array(all.prefix(expandedLimit)), max(0, all.count - expandedLimit))
    }

    /// "42:10", "1:15:03": a running timer says its hours (DESIGN.md 7.40).
    public static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

/// Where the band sits. On a display with a notch it hangs from the notch:
/// its top part is the notch's own width, so no menu bar item beside the
/// notch is ever covered; its body opens below the menu bar. On a display
/// without one it is a pill under the menu bar's centre.
public struct LiveStripGeometry: Equatable {
    public var frame: CGRect
    /// Height of the part that sits behind the notch (0 without a notch).
    public var notchHeight: CGFloat
    /// The notch's width (0 without one).
    public var notchWidth: CGFloat

    public init(frame: CGRect, notchHeight: CGFloat, notchWidth: CGFloat) {
        self.frame = frame
        self.notchHeight = notchHeight
        self.notchWidth = notchWidth
    }

    /// The pill's gap under the menu bar on a display without a notch.
    public static let pillGap: CGFloat = 6
    public static let maxWidth: CGFloat = 380

    /// - Parameters:
    ///   - screen: the display's frame.
    ///   - visibleTop: the visible frame's top (the menu bar's bottom edge).
    ///   - safeTop: the display's top safe-area inset (the notch's height), 0 without a notch.
    ///   - leftArea, rightArea: widths of the menu bar areas beside the notch.
    ///   - body: the content's size below the menu bar.
    public static func place(screen: CGRect, visibleTop: CGFloat, safeTop: CGFloat, leftArea: CGFloat,
                             rightArea: CGFloat, body: CGSize) -> LiveStripGeometry {
        let bodyWidth = min(maxWidth, max(0, body.width))
        if safeTop > 0, leftArea > 0, rightArea > 0 {
            let notchWidth = max(0, screen.width - leftArea - rightArea)
            let width = max(notchWidth, bodyWidth)
            // The notch sits between the two areas, not always at the centre.
            let notchMidX = screen.minX + leftArea + notchWidth / 2
            let x = min(max(screen.minX, notchMidX - width / 2), screen.maxX - width)
            let height = safeTop + body.height
            return LiveStripGeometry(frame: CGRect(x: x, y: screen.maxY - height, width: width, height: height),
                                     notchHeight: safeTop, notchWidth: notchWidth)
        }
        let x = screen.midX - bodyWidth / 2
        let y = visibleTop - pillGap - body.height
        return LiveStripGeometry(frame: CGRect(x: x, y: y, width: bodyWidth, height: body.height),
                                 notchHeight: 0, notchWidth: 0)
    }
}
