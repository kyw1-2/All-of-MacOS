import AOMCore
import AppKit
import SwiftUI

/// 9.0: the running timers. One system timer waits for the nearest end, so
/// ten timers cost what one does and none costs anything per second; the
/// island and the panel count down only while they are on screen. Saved, so a
/// timer rings after AOM restarts, and once if it ended while AOM was closed.
@MainActor
final class AOMTimers: ObservableObject {
    static let shared = AOMTimers()
    static let didChange = Notification.Name("AOMTimersDidChange")
    static let storageKey = "AOMQuickTimers"
    static let limit = 8

    @Published private(set) var timers: [AOMQuickTimer] = []
    /// Rang and waiting for OK.
    @Published private(set) var done: [AOMQuickTimer] = []
    private var alarm: Timer?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        timers = defaults.decoded([AOMQuickTimer].self, forKey: Self.storageKey) ?? []
    }

    /// After launch: ring what ended meanwhile and wait for the rest.
    func restore() {
        guard !timers.isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        ring()
    }

    /// Starts one; the soonest ends first in the list. nil when there are eight already.
    @discardableResult
    func start(seconds: Int, label: String = "", now: Date = Date()) -> AOMQuickTimer? {
        guard timers.count < Self.limit, AOMTimerQuery.range.contains(seconds) else { return nil }
        let timer = AOMQuickTimer(label: label, length: TimeInterval(seconds), now: now)
        timers.append(timer)
        changed()
        return timer
    }

    func toggle(_ id: UUID, now: Date = Date()) {
        edit(id) { $0.isPaused ? $0.resume(at: now) : $0.pause(at: now) }
    }

    func add(_ seconds: TimeInterval, to id: UUID, now: Date = Date()) { edit(id) { $0.add(seconds, at: now) } }

    func cancel(_ id: UUID) {
        let previous = timers
        timers.removeAll { $0.id == id }
        done.removeAll { $0.id == id }
        changed(from: previous)
    }

    /// The same length again, from the row that just rang.
    func `repeat`(_ id: UUID, now: Date = Date()) {
        guard let timer = done.first(where: { $0.id == id }) else { return }
        done.removeAll { $0.id == id }
        timers.append(AOMQuickTimer(label: timer.label, length: timer.length, now: now))
        changed()
    }

    private func edit(_ id: UUID, _ change: (inout AOMQuickTimer) -> Void) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        let previous = timers
        change(&timers[index])
        changed(from: previous)
    }

    private func changed(from previous: [AOMQuickTimer]? = nil) {
        timers.sort { ($0.end ?? .distantFuture) < ($1.end ?? .distantFuture) }
        if !PresetManager.isUIPreview, previous != timers { defaults.setEncoded(timers, forKey: Self.storageKey) }
        schedule()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// The clock the alarm counts on stands still while the Mac sleeps, and
    /// setting the Mac's clock moves the end: the alarm is set anew after
    /// either. 9.2: a timer rang as much later as the Mac had slept.
    private var clockObservers: [(NotificationCenter, NSObjectProtocol)] = []

    private func followClock(_ follows: Bool) {
        guard follows == clockObservers.isEmpty else { return }
        for (center, token) in clockObservers { center.removeObserver(token) }
        clockObservers = []
        guard follows else { return }
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification), (.default, .NSSystemClockDidChange)] {
            clockObservers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.clockMoved() }
            }))
        }
    }

    func clockMoved(now: Date = Date()) {
        if timers.contains(where: { $0.isDone(at: now) }) { ring(now: now) } else { schedule() }
    }

    private func schedule() {
        alarm?.invalidate()
        alarm = nil
        guard !PresetManager.isRunningTests else { return }
        let end = timers.compactMap(\.end).min()
        followClock(end != nil)
        guard let end else { return }
        let timer = Timer(fire: end, interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { AOMTimers.shared.ring() }
        }
        RunLoop.main.add(timer, forMode: .common)
        alarm = timer
    }

    func ring(now: Date = Date()) {
        let previous = timers
        let ended = timers.filter { $0.isDone(at: now) }
        timers.removeAll { $0.isDone(at: now) }
        done.append(contentsOf: ended)
        changed(from: previous)
        guard let last = ended.last, !PresetManager.isRunningTests else { return }
        AOMSystemSound.play("Glass")
        GestureHUD.shared.show(title: "Time's Up", detail: ended.count > 1 ? "\(ended.count) timers" : last.title, icon: "bell.fill")
        AccessibilityNotification.Announcement("Time's up: \(last.title)").post()
    }
}
