import Combine
import Foundation

/// An explicit diagnostic about *one existing AOM binding*, not an input
/// listener. Only its identity, enum outcome, and relative time are retained.
@MainActor
public final class ShortcutDiagnosticSession: ObservableObject {
    public nonisolated static let shared = ShortcutDiagnosticSession()
    public nonisolated init() {}

    public enum Target: Equatable, Sendable {
        case launcher(UInt32?), quickEntry(UInt32?), automation(UUID)
    }

    public enum Stage: String, Equatable, Sendable {
        case registered = "Registration is active"
        case notRegistered = "No active registration"
        case registrationRefused = "Registration was refused"
        case changed = "Binding changed; queued event discarded"
        case matched = "AOM received its binding"
        case suppressed = "Suppressed or paused by AOM"
        case wrongScope = "The saved rule's current scope did not match"
        case waiting = "Waiting for the configured delay"
        case busy = "AOM's execution limit or running policy refused it"
        case invalid = "The action sequence could not be admitted"
        case dispatched = "Dispatched to the AOM action"
        case completed = "Action sequence completed"
        case failed = "Action sequence reported a failure"
        case stopped = "Action sequence stopped"
        case noCondition = "The action conditions were not met"
        case permissionMissing = "Required access is not available"
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let id: Int
        public let elapsed: TimeInterval
        public let stage: Stage
    }

    public struct Ticket: Equatable, Sendable {
        fileprivate let id: UUID
        fileprivate let target: Target
        fileprivate let started: TimeInterval
        fileprivate let expires: TimeInterval
    }

    public static let lifetime: TimeInterval = 20
    public static let rowLimit = 100
    @Published public private(set) var running = false
    @Published public private(set) var rows: [Row] = []
    private nonisolated let admission = AOMLocked<Ticket?>(nil)
    private var current: Ticket?

    @discardableResult
    public func begin(_ target: Target, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Ticket {
        clear()
        let ticket = Ticket(id: UUID(), target: target, started: now, expires: now + Self.lifetime)
        current = ticket; admission.value = ticket; running = true
        return ticket
    }

    /// Stop collecting but leave the bounded explanation visible until the
    /// person closes the diagnostic. Privacy/permission loss calls clear().
    public func finish(_ ticket: Ticket) {
        guard current == ticket else { return }
        admission.value = nil; running = false
    }

    public func stopCollecting() { if let current { finish(current) } }

    public func clear() {
        admission.value = nil; current = nil; running = false; rows = []
    }

    public nonisolated func forAutomation(_ id: UUID) -> Ticket? {
        guard let ticket = admission.value, ticket.target == .automation(id) else { return nil }
        return ticket
    }

    public nonisolated func forCarbon(_ id: UInt32) -> Ticket? {
        guard let ticket = admission.value else { return nil }
        switch ticket.target {
        case .launcher(let number), .quickEntry(let number): return number == id ? ticket : nil
        case .automation: return nil
        }
    }

    /// Existing binding dispatch paths only. No extra event tap, typed text,
    /// key codes, app contents, clipboard or persisted diagnostic log.
    public nonisolated func note(_ ticket: Ticket?, _ stage: Stage,
                                 now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let ticket, now >= ticket.started, now < ticket.expires,
              admission.value == ticket else { return }
        AOMMain.now { [weak self] in self?.append(ticket, stage, now: now) }
    }

    private func append(_ ticket: Ticket, _ stage: Stage, now: TimeInterval) {
        guard current == ticket, admission.value == ticket, running,
              rows.count < Self.rowLimit else { return }
        rows.append(Row(id: rows.count, elapsed: now - ticket.started, stage: stage))
        if rows.count == Self.rowLimit { finish(ticket) }
    }
}
