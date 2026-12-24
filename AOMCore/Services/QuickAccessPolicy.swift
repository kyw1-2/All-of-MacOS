import Foundation

/// Pure quick-access rules; kept outside AppKit to make state transitions
/// deterministic and regression-testable.
public enum QuickAccessPolicy {
    public static let maximumVisible = 3

    /// Only recordings ask before going to the Trash (CleanShot's
    /// "confirm video delete"); screenshots stay in Capture History either way.
    public static func confirmsTrash(isVideo: Bool) -> Bool { isVideo }

    /// One rule for every capture surface (Quick Access card, expanded
    /// preview, Capture History, pinned window): a completed Copy, Save, Pin,
    /// Annotate, Delete, Share or drag-out closes the surface; ⌥ keeps it
    /// open; a failure never closes it, so the result is not lost.
    public static func closesSurface(afterSucceeded succeeded: Bool, optionPressed: Bool) -> Bool {
        succeeded && !optionPressed
    }

    /// After Capture is a single choice. Copy or Save already gave feedback,
    /// so a Quick Access card follows only when the user asked for both, or
    /// when the copy/save failed and the card is the way to recover.
    public static func showsOverlayAfterCapture(action: AfterCaptureAction, overlayEnabled: Bool,
                                         alsoAfterCopyOrSave: Bool, actionSucceeded: Bool) -> Bool {
        switch action {
        case .showOverlay: return true
        case .copyToClipboard, .saveToDisk:
            return !actionSucceeded || (overlayEnabled && alsoAfterCopyOrSave)
        case .openAnnotate, .doNothing: return false
        }
    }

    /// Bounded layout for 1–3 overlays on short displays.
    /// Cards may overlap gracefully when their combined height exceeds the
    /// usable screen, but they must never all collapse into one clamped origin.
    public static func stackStride(visibleHeight: CGFloat, cardHeight: CGFloat,
                            count: Int, margin: CGFloat = 20) -> CGFloat {
        guard count > 1 else { return 0 }
        let space = max(0, visibleHeight - 2 * margin - cardHeight)
        return min(cardHeight + 12, space / CGFloat(count - 1))
    }

    public static func restoredIDs(_ stored: [String], present: Set<UUID>) -> [UUID] {
        Array(stored.compactMap(UUID.init(uuidString:))
            .filter { present.contains($0) }.suffix(maximumRestoreHistory))
    }
    public static let maximumRestoreHistory = 20

    public static func effectiveInterval(mode: OverlayAutoClose, configured: Int, forced: TimeInterval?) -> TimeInterval? {
        if let forced { return forced > 0 ? forced : nil }
        return mode == .afterInterval ? TimeInterval(max(1, configured)) : nil
    }

    /// The reference application advertises Option as the temporary inverse
    /// of its saved drag-close preference. Only a successful drop can close.
    /// This AOM behavior is independently specified, not runtime parity proof.
    public static func shouldCloseAfterDrag(mode: OverlayAutoClose, separateToggle: Bool,
                                     succeeded: Bool, optionPressed: Bool = false) -> Bool {
        guard succeeded else { return false }
        return (mode == .afterDrag || separateToggle) != optionPressed
    }

    /// Option temporarily inverts whether Save asks for a destination/name.
    /// An explicit Save As action must always show the panel instead.
    public static func shouldPromptSave(asksForName: Bool, optionPressed: Bool) -> Bool {
        asksForName != optionPressed
    }

    /// Converts an `NSEvent.scrollingDelta*` value into physical finger motion
    /// (positive = right / down) so the gesture is independent of the user's
    /// "natural scrolling" setting. With natural scrolling
    /// (`isDirectionInvertedFromDevice == true`) deltas already follow the fingers.
    public static func fingerDelta(_ scrollingDelta: CGFloat, invertedFromDevice: Bool) -> CGFloat {
        invertedFromDevice ? scrollingDelta : -scrollingDelta
    }

    /// Two-finger swipe toward the overlay's screen edge dismisses it; a swipe
    /// down temporarily hides every overlay (CleanShot quick tips).
    public static func swipeGesture(fingerDX: CGFloat, fingerDY: CGFloat,
                             isLeftCorner: Bool, threshold: CGFloat = 65) -> QuickAccessSwipe? {
        if abs(fingerDX) >= abs(fingerDY) {
            let towardEdge = isLeftCorner ? fingerDX < -threshold : fingerDX > threshold
            return towardEdge ? .dismiss : nil
        }
        return fingerDY > threshold ? .hideAll : nil
    }
}

public enum QuickAccessSwipe: Equatable {
    case dismiss, hideAll
}
