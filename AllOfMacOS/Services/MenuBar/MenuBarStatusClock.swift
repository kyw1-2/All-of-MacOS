import AOMCore
import Combine
import Foundation

/// 9.0 (survey 11-2): when the words beside AOM's icon have to be read again.
/// A pinned system reading ticks as often as the person chose. A volume or a battery
/// percentage comes with its change, and a count of minutes at the moment it
/// moves; a timer used to rebuild the whole title every 20 seconds for each.
/// While the screen is locked or off nothing is read (9.2, re-review 05-16).
@MainActor
final class MenuBarStatusClock {
    /// What the title shows now that moves on its own.
    struct Needs: Equatable {
        var stats = false
        /// How long a system reading stands.
        var every: TimeInterval = 2
        var volume = false
        var battery = false
        /// The next moment a count of minutes changes.
        var next: Date?
    }

    private let tick: @MainActor (_ stats: Bool) -> Void
    private let screen: AOMScreenUse
    private var requested = Needs()
    private(set) var needs = Needs()
    private var timer: Timer?
    private var volume: AudioLevelListener?
    private var power: UUID?
    private var screenUse: AnyCancellable?
    private var screenInUse = true

    init(screen: AOMScreenUse? = nil, tick: @escaping @MainActor (_ stats: Bool) -> Void) {
        self.screen = screen ?? .shared
        self.tick = tick
    }

    func follow(_ next: Needs) {
        requested = next
        if next == Needs() {
            screenUse = nil
        } else if screenUse == nil {
            screenInUse = screen.isInUse
            screenUse = screen.$isInUse.dropFirst().sink { [weak self] in self?.screenChanged($0) }
        }
        apply(screenInUse ? next : Needs())
    }

    private func apply(_ next: Needs) {
        guard next != needs else { return }
        if next.stats != needs.stats || next.every != needs.every || next.next != needs.next { schedule(next) }
        if next.volume != needs.volume {
            volume?.stop()
            volume = next.volume ? AudioLevelListener(.output) : nil
            volume?.start { [weak self] in self?.tick(false) }
        }
        if next.battery != needs.battery {
            AOMPowerSourceMonitor.shared.remove(power)
            power = next.battery ? AOMPowerSourceMonitor.shared.add { MainActor.assumeIsolated { HardwareCareModel.shared.refreshBattery() } } : nil
            if next.battery { HardwareCareModel.shared.refreshBattery() }
        }
        needs = next
    }

    func stop() { follow(Needs()) }

    /// Back at the screen: a reading at once. A count of minutes that moved
    /// meanwhile has its moment behind it, so its timer fires by itself.
    private func screenChanged(_ isInUse: Bool) {
        guard isInUse != screenInUse else { return }
        screenInUse = isInUse
        apply(isInUse ? requested : Needs())
        if needs.stats || needs.volume { tick(needs.stats) }
    }

    private func schedule(_ next: Needs) {
        timer?.invalidate()
        timer = nil
        guard screenInUse else { return }
        if next.stats {
            // The first one soon: a share of the processor needs two looks.
            start(Timer(fire: Date().addingTimeInterval(min(Self.firstAfter, next.every)), interval: next.every, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(true) }
            }, tolerance: next.every / 5)
        } else if let date = next.next {
            start(Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.needs.next = nil
                    self.requested.next = nil
                    if self.requested == Needs() { self.screenUse = nil }
                    self.tick(false)
                }
            }, tolerance: 1)
        }
    }

    private static let firstAfter: TimeInterval = 2

    private func start(_ timer: Timer, tolerance: TimeInterval) {
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Counts of minutes run down to a date, so each moves a whole number of
    /// minutes before it. The soonest of those moments, in tenths of a second
    /// so that asking twice gives the same one.
    nonisolated static func nextMinute(after now: Date, towards dates: [Date]) -> Date? {
        dates.map { date -> Date in
            let left = date.timeIntervalSince(now)
            guard left > 0 else { return now.addingTimeInterval(60) }
            let part = left.truncatingRemainder(dividingBy: 60)
            let moment = now.addingTimeInterval(part > 0.01 ? part : part + 60)
            return Date(timeIntervalSinceReferenceDate: (moment.timeIntervalSinceReferenceDate * 10 - 0.00001).rounded(.up) / 10)
        }.min()
    }
}
