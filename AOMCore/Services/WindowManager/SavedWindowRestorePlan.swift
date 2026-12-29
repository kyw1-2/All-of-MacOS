import AppKit
import Combine

/// Workbench 2 (D22): how a saved layout maps onto the windows and displays
/// there are now. The rules are restore's own (7.x), moved here so the
/// editor can show the plan before anything moves.
public struct SavedWindowRestorePlan: Equatable {
    public enum SkipReason: Equatable {
        /// No open window matches, or more than one does.
        case windowNotFound
        /// Another saved window already took the match.
        case alreadyMatched
        /// The display it was saved on isn't connected.
        case displayMissing
        case displayAmbiguous
        /// The saved frame or the display's usable area isn't usable.
        case invalidGeometry

        public var text: String {
            switch self {
            case .windowNotFound: return "Window closed or ambiguous"
            case .alreadyMatched: return "Matched by another saved window"
            case .displayMissing: return "Its display isn't connected"
            case .displayAmbiguous: return "Can't identify one display"
            case .invalidGeometry: return "Saved size can't be used"
            }
        }
    }

    public struct Move: Equatable {
        public var placement: Int
        public var candidate: Int
        public var display: Int
        public var frame: CGRect
    }

    public struct Skip: Equatable {
        public var placement: Int
        public var reason: SkipReason
    }

    public var displaysChanged = false
    /// Only another set of displays is worth a look first. An app that is
    /// closed today isn't: the rest goes back at one press.
    public var needsReview: Bool {
        displaysChanged || skipped.contains { $0.reason == .displayMissing || $0.reason == .displayAmbiguous }
    }
    public var moves: [Move] = []
    public var skipped: [Skip] = []

    public static func make(_ windows: [SavedWindowPlacement], candidates: [SavedWindowPlacement], displayIDs: [String],
                     visibleFrames: [CGRect]) -> SavedWindowRestorePlan {
        var plan = SavedWindowRestorePlan()
        var matched = Set<Int>()
        for (index, placement) in windows.enumerated() {
            // A lone survivor can have an identifier shared by several saved
            // windows. Don't let a closed sibling claim it as a renamed window.
            guard let match = SavedWindowPlacement.uniqueMatch(placement, in: candidates),
                  candidates[match].title == placement.title || !windows.indices.contains(where: {
                      $0 != index && windows[$0].bundleID == placement.bundleID && windows[$0].identifier == placement.identifier
                  }) else {
                plan.skipped.append(Skip(placement: index, reason: .windowNotFound)); continue
            }
            guard !matched.contains(match) else {
                plan.skipped.append(Skip(placement: index, reason: .alreadyMatched)); continue
            }
            guard !placement.displayID.isEmpty, displayIDs.filter({ $0 == placement.displayID }).count <= 1 else {
                plan.skipped.append(Skip(placement: index, reason: .displayAmbiguous)); continue
            }
            guard let screen = displayIDs.firstIndex(of: placement.displayID), visibleFrames.indices.contains(screen) else {
                plan.skipped.append(Skip(placement: index, reason: .displayMissing)); continue
            }
            let visible = visibleFrames[screen]
            let frame = placement.normalizedFrame
            guard [frame.minX, frame.minY, frame.width, frame.height, visible.width, visible.height].allSatisfy(\.isFinite),
                  frame.width > 0, frame.height > 0, visible.width > 0, visible.height > 0 else {
                plan.skipped.append(Skip(placement: index, reason: .invalidGeometry)); continue
            }
            matched.insert(match)
            var rect = WindowGeometry.snapFrame(normalized: placement.normalizedFrame, visible: visible)
            rect.size.width = min(rect.width, visible.width); rect.size.height = min(rect.height, visible.height)
            rect.origin.x = max(visible.minX, min(rect.minX, visible.maxX-rect.width))
            rect.origin.y = max(visible.minY, min(rect.minY, visible.maxY-rect.height))
            plan.moves.append(Move(placement: index, candidate: match, display: screen, frame: rect))
        }
        return plan
    }
}
