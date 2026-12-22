import AOMCore
import AppKit
import Combine
import SwiftUI

/// 9.0 (redesign spec, "맥락"; Arc's Spaces, "an instant visual clue for
/// what Space you're in"): Class, Build or Everyday. Chosen with the dots at
/// the bottom of the sidebar (⌃⌥1–⌃⌥3), or guessed: a class or meeting within
/// ten minutes means Class, a developer tool in front means Build. The
/// guess reads only the next calendar event AOM already watches for
/// Meeting Alerts and the frontmost app's bundle identifier.
@MainActor
final class AOMContextStore: ObservableObject {
    static let shared = AOMContextStore()

    @Published private(set) var state: AOMContextState

    private let defaults: UserDefaults
    private var observers: [NSObjectProtocol] = []
    private var started = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let manual = defaults.string(forKey: AOMContextState.defaultsKey).flatMap(AOMContextKind.init(rawValue:))
        state = AOMContextState(manual: manual, auto: .everyday)
    }

    var current: AOMContextKind { state.current }

    /// Pick a context by hand; picking the one already chosen goes back to auto.
    func choose(_ kind: AOMContextKind?) {
        let next = kind == state.manual ? nil : kind
        state.manual = next
        if let next { defaults.set(next.rawValue, forKey: AOMContextState.defaultsKey) }
        else { defaults.removeObject(forKey: AOMContextState.defaultsKey) }
        changed()
    }

    func start() {
        guard !started else { return }
        started = true
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { AOMContextStore.shared.guess() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: MeetingAlerts.didUpdate, object: nil,
                                                                queue: .main) { _ in
            MainActor.assumeIsolated { AOMContextStore.shared.guess() }
        })
        guess()
    }

    func guess(now: Date = Date()) {
        let soon = MeetingAlerts.shared.upcoming.map { $0.start.timeIntervalSince(now) <= 10 * 60 } ?? false
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let next = AOMContextState.guess(classSoon: soon, developerToolFront: AOMContextState.developerTools.contains(front))
        guard next != state.auto else { return }
        state.auto = next
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    static let didChange = Notification.Name("AOMContextStore.didChange")
}
