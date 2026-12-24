import AOMCore
import AppKit
import Combine
import EventKit
import SwiftUI

/// 9.0 (redesign spec, "맥락"; Arc's Spaces, "an instant visual clue for
/// what Space you're in"): Class, Build or Everyday. Chosen with the dots at
/// the bottom of the sidebar (⌃⌥1–⌃⌥3), or guessed: a class or meeting within
/// ten minutes means Class, a developer tool in front means Build. The
/// guess reads today's events as the Today page has them, the next event of
/// Meeting Alerts and the frontmost app's bundle identifier.
@MainActor
final class AOMContextStore: ObservableObject {
    static let shared = AOMContextStore()

    @Published private(set) var state: AOMContextState

    private let defaults: UserDefaults
    private var watches: Set<AnyCancellable> = []
    private var nextLook: Timer?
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
        follow()
    }

    func start() {
        guard !started else { return }
        started = true
        follow()
    }

    /// Only the guess needs the front app and the calendar; a context chosen
    /// by hand rests them (9.2). A class is found without Meeting Alerts too.
    private func follow() {
        guard started, state.isAuto != !watches.isEmpty else { return }
        guard state.isAuto else {
            watches.removeAll()
            nextLook?.invalidate()
            nextLook = nil
            return
        }
        let center = NotificationCenter.default
        func watch(_ news: AnyPublisher<Void, Never>, _ then: @escaping @MainActor (AOMContextStore) -> Void) {
            news.receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { if let self { then(self) } } }
                .store(in: &watches)
        }
        watch(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .map { _ in () }.eraseToAnyPublisher()) { $0.guess() }
        watch(center.publisher(for: MeetingAlerts.didUpdate).map { _ in () }.eraseToAnyPublisher()) { $0.guess() }
        guard !PresetManager.isUIPreview else { return guess() }
        watch(AOMTodaySource.shared.$events.map { _ in () }.eraseToAnyPublisher()) { $0.guess() }
        // A calendar that syncs tells many times.
        watch(center.publisher(for: .EKEventStoreChanged).map { _ in () }
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main).eraseToAnyPublisher()) { _ in AOMTodaySource.shared.refresh(force: true) }
        // Another time zone has another midnight.
        watch(center.publisher(for: .NSCalendarDayChanged).merge(with: center.publisher(for: .NSSystemTimeZoneDidChange))
            .map { _ in () }.eraseToAnyPublisher()) { _ in AOMTodaySource.shared.refresh(force: true) }
        // 9.3.1: the clock `nextLook` counts on stands still while the Mac
        // sleeps, and setting the Mac's clock moves the class: opened at five
        // to ten, Class came as much later as the Mac had slept.
        watch(center.publisher(for: .NSSystemClockDidChange)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification))
            .map { _ in () }.eraseToAnyPublisher()) { $0.clockMoved() }
        AOMTodaySource.shared.refresh()
        guess()
    }

    private func clockMoved() {
        nextLook?.invalidate()
        nextLook = nil
        AOMTodaySource.shared.refresh()
        guess()
    }

    /// Looks again when a class comes near or is over.
    private func lookAgain(for events: [AOMDayEvent], now: Date) {
        let date = AOMContextState.nextClassChange(events, now: now)?.addingTimeInterval(1)
        if let nextLook, nextLook.isValid, nextLook.fireDate == date { return }
        nextLook?.invalidate()
        nextLook = date.map { date in
            let timer = Timer(fire: date, interval: 0, repeats: false) { _ in
                MainActor.assumeIsolated { AOMContextStore.shared.guess() }
            }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    func guess(now: Date = Date()) {
        let events = PresetManager.isUIPreview ? [] : AOMTodaySource.shared.events
        lookAgain(for: events, now: now)
        let soon = AOMContextState.isClassSoon(events, now: now)
            || MeetingAlerts.shared.upcoming.map { $0.start.timeIntervalSince(now) <= AOMContextState.classLead } ?? false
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
