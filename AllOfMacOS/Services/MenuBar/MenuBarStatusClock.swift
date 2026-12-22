import AOMCore
import Foundation

/// 9.0 (survey 11-2): when the words beside AOM's icon have to be read again.
/// A pinned system reading ticks every two seconds. A volume or a battery
/// percentage comes with its change, and a count of minutes at the moment it
/// moves; a timer used to rebuild the whole title every 20 seconds for each.
@MainActor
final class MenuBarStatusClock {
    /// What the title shows now that moves on its own.
    struct Needs: Equatable {
        var stats = false
        var volume = false
        var battery = false
        /// The next moment a count of minutes changes.
        var next: Date?
    }

    private let tick: @MainActor (_ stats: Bool) -> Void
    private var needs = Needs()
    private var timer: Timer?
    private var volume: AudioLevelListener?
    private var power: UUID?

    init(tick: @escaping @MainActor (_ stats: Bool) -> Void) { self.tick = tick }

    func follow(_ next: Needs) {
        guard next != needs else { return }
        if next.stats != needs.stats || next.next != needs.next { schedule(next) }
        if next.volume != needs.volume {
            volume?.stop()
            volume = next.volume ? AudioLevelListener(followsInput: false) : nil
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

    private func schedule(_ next: Needs) {
        timer?.invalidate()
        timer = nil
        if next.stats {
            start(Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick(true) } }, tolerance: 0.4)
        } else if let date = next.next {
            start(Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.needs.next = nil
                    self.tick(false)
                }
            }, tolerance: 1)
        }
    }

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
