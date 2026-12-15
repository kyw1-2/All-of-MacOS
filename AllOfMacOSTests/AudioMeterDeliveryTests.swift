import Combine
import Darwin
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Deterministic UI delivery counts, not a claim about rendering time or DSP.
/// No audio devices are consulted; one tick models 100 ms of meter display.
final class AudioMeterDeliveryTests: XCTestCase {
    private func app(_ pid: pid_t, output: String = "speakers") -> AppAudioState {
        AppAudioState(pid: pid, name: "App \(pid)", bundleID: "app.\(pid)", gain: 1,
                      muted: false, tapped: true, isPlaying: true, processing: .applied(output))
    }

    @MainActor
    func testOneChangingChannelOnlyDeliversToItsMeter() async {
        for count in [1, 5, 20] {
            let apps = (1...count).map { app(pid_t($0)) }
            let meters = AppAudioMeters()
            meters.reconcile(apps)
            let old = SharedLevels()
            var shared = 0
            var targeted = 0
            var subscriptions = Set<AnyCancellable>()
            for app in apps {
                old.$levels.dropFirst().sink { _ in shared += 1 }.store(in: &subscriptions)
                meters.reading(for: app).$level.dropFirst().sink { _ in targeted += 1 }.store(in: &subscriptions)
            }
            func display(_ tick: Int, all: Bool) {
                func value(_ pid: pid_t) -> Float {
                    guard all || pid == 1 else { return 0 }
                    return tick.isMultiple(of: 2) ? 0.25 : 0.75
                }
                let levels = Dictionary(uniqueKeysWithValues: apps.map { ($0.pid, value($0.pid)) })
                if old.levels != levels { old.levels = levels }
                meters.sample { value($0.pid) }
            }
            withExtendedLifetime(subscriptions) {
                for tick in 0..<100 { display(tick, all: false) }
                XCTAssertEqual(shared, 100 * count)
                XCTAssertEqual(targeted, 100)
                print("Audio meter deliveries: channels=\(count) varying=1 shared=\(shared) targeted=\(targeted)")
                shared = 0
                targeted = 0
                for tick in 0..<100 { display(tick, all: true) }
                XCTAssertEqual(shared, 100 * count)
                XCTAssertEqual(targeted, shared, "Do not save work by dropping real changes")
                for _ in 0..<100 { display(99, all: true) }
                XCTAssertEqual(targeted, 100 * count, "Identical ticks are silent")
            }
        }
    }

    @MainActor
    func testRetainsUnchangedTracksButNotReusedPIDsOrMovedOutputs() async {
        let meters = AppAudioMeters()
        let one = app(1), two = app(2)
        meters.reconcile([one, two])
        let old = meters.reading(for: one)
        let retained = meters.reading(for: two)
        meters.sample { _ in 0.8 }

        let moved = app(1, output: "headphones")
        meters.reconcile([two, moved])
        XCTAssertEqual(old.level, 0)
        XCTAssertTrue(retained === meters.reading(for: two))
        XCTAssertEqual(retained.level, 0.8)
        let next = meters.reading(for: moved)
        XCTAssertFalse(old === next)
        XCTAssertEqual(next.level, 0)
        meters.sample { $0.matches(bundle: moved.bundleID, output: "speakers") ? 0.9 : 0 }
        XCTAssertEqual(next.level, 0, "A stale hardware session cannot illuminate a new output")
        meters.sample { _ in 0.5 }
        var reused = moved
        reused.bundleID = "replacement"
        meters.reconcile([reused])
        XCTAssertEqual(next.level, 0)
        XCTAssertEqual(retained.level, 0)
        XCTAssertFalse(next === meters.reading(for: reused))
        meters.sample { $0.matches(bundle: moved.bundleID, output: "headphones") ? 0.9 : 0 }
        XCTAssertEqual(meters.reading(for: reused).level, 0)
        XCTAssertEqual(meters.reading(for: one).level, 0)
    }

    @MainActor
    func testClearsInactiveAndDiscrepantRoutesAndStopsSamplingThem() async {
        let meters = AppAudioMeters()
        let initial = app(1)
        let changes: [(inout AppAudioState) -> Void] = [
            { $0.muted = true }, { $0.isPlaying = false }, { $0.tapped = false },
            { $0.outputDeviceUID = "other" }, { $0.error = "Unavailable" },
            { $0.processing = .native }, { $0.processing = .off }, { $0.processing = .connecting },
            { $0.processing = .reconnecting("speakers") }, { $0.processing = .applied("") }
        ]
        for change in changes {
            meters.reconcile([initial])
            let visible = meters.reading(for: initial)
            meters.sample { _ in 0.384 }
            XCTAssertEqual(visible.level, 0.38)
            var silent = initial
            change(&silent)
            meters.reconcile([silent])
            XCTAssertEqual(visible.level, 0)
            meters.sample { _ in XCTFail("An inactive channel must not read audio"); return 1 }
            XCTAssertEqual(meters.reading(for: silent).level, 0)
        }
        meters.reconcile([initial])
        let visible = meters.reading(for: initial)
        meters.sample { _ in 1.2 }
        XCTAssertEqual(visible.level, 1)
        meters.sample { _ in .nan }
        XCTAssertEqual(visible.level, 0)
        meters.sample { _ in 0.25 }
        meters.silence()
        XCTAssertEqual(visible.level, 0)
        meters.sample { _ in 0.4 }
        XCTAssertEqual(visible.level, 0.4, "Returning to the same visible track resumes its reading")
    }

    /// Before this change every meter observed the same published dictionary.
    private final class SharedLevels: ObservableObject {
        @Published var levels: [pid_t: Float] = [:]
    }
}
