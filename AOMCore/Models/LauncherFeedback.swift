import Foundation

/// 8.11 (spec UX-01, R-10): what the launcher's footer says on its left
/// after a command that keeps the launcher open — running, done or failed —
/// in place of a separate HUD. A success stays 3.5 s; a failure stays until
/// the next keystroke. A screen's own notice line wins over it.
public struct LauncherFeedback: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case running, success, failure }

    public let kind: Kind
    public let text: String
    public let postedAt: Date
    /// Bumped on every post, so a timer started by an older line never
    /// clears a newer one.
    public let ticket: Int

    public static let successSeconds: TimeInterval = 3.5

    public init(kind: Kind, text: String, postedAt: Date = Date(), ticket: Int = 0) {
        self.kind = kind
        self.text = text
        self.postedAt = postedAt
        self.ticket = ticket
    }

    /// Pure: whether the line is still shown at `now`. Only a success
    /// expires on its own.
    public func isVisible(at now: Date) -> Bool {
        kind != .success || now.timeIntervalSince(postedAt) < Self.successSeconds
    }

    /// Pure: whether the footer shows the line — not while a screen shows
    /// its own notice, and never an empty one.
    public static func footerShows(_ feedback: LauncherFeedback?, screenNotice: String?, now: Date = Date()) -> Bool {
        guard let feedback, screenNotice == nil else { return false }
        return !feedback.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && feedback.isVisible(at: now)
    }

    /// Pure: the result sentence when a command reports nothing itself —
    /// "Turn On Keep Awake: done" rather than the command's bare name.
    public static func fallbackText(verb: String, target: String) -> String {
        var action = verb.trimmingCharacters(in: .whitespaces)
        if action.hasSuffix("…") { action.removeLast() }
        let subject = target.trimmingCharacters(in: .whitespaces)
        if subject.isEmpty || action.localizedCaseInsensitiveContains(subject) { return "\(action): done" }
        if action.isEmpty { return "\(subject): done" }
        return "\(action) \(subject): done"
    }
}
