import AOMCore
import Foundation

/// How the scheduler treats one mix thread: how often it woke late, and
/// whether it runs realtime. The mix thread writes, through atomics; the
/// event log reads at any time. (9.2: it kept a record of each of the last
/// 256 wake-ups as well, which nothing had read since 7.65.)
final class AirPlayMixTimeline {
    /// A wake-up this late is counted as throttled.
    static let lateWakeNanoseconds: UInt64 = 20_000_000

    let lateWakes = AudioAtomicCounter()
    /// The latest scheduler reading, packed (`AirPlayMixScheduling.pack`).
    private let schedulingWord = AudioAtomicCounter()

    func note(_ reading: AirPlayMixScheduling.Reading?) {
        schedulingWord.store(AirPlayMixScheduling.pack(reading))
    }

    var scheduling: AirPlayMixScheduling.Reading? { AirPlayMixScheduling.unpack(schedulingWord.load()) }
}
