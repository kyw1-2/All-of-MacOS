import Combine
import Darwin
import XCTest
import SwiftUI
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

    @MainActor
    func testHiddenMixerDefers100ServiceChangesWhileFloatingMixerStaysCurrent() async {
        let model = SurfaceModel()
        let page = AudioSurfaceUpdates(model, visible: false)
        let panel = AudioSurfaceUpdates(model)
        var prior = 0
        var desk = 0
        var floating = 0
        let subscriptions = [
            model.objectWillChange.sink { prior += 1 },
            page.objectWillChange.sink { desk += 1 },
            panel.objectWillChange.sink { floating += 1 }
        ]
        defer { subscriptions.forEach { $0.cancel() } }
        page.setVisible(true)
        page.setVisible(false)
        let level = panel.binding(\.level)
        for next in 1...100 { level.wrappedValue = next }
        XCTAssertEqual(prior, 100)
        XCTAssertEqual(desk, 0)
        XCTAssertEqual(floating, 100)
        page.setVisible(true)
        XCTAssertEqual(desk, 1)
        XCTAssertEqual(page.service.level, 100)
        XCTAssertEqual(page.binding(\.level).wrappedValue, 100)
        print("Audio surface service deliveries: source=\(prior) hidden=0 includingResume=\(desk) floating=\(floating)")

        // A redundant visibility report or appearance-only transition does
        // not restart the service. Both surfaces still receive real changes.
        page.setVisible(true)
        page.setVisible(false)
        page.setVisible(true)
        XCTAssertEqual(desk, 1)
        page.binding(\.level).wrappedValue = 45
        XCTAssertEqual(panel.service.level, 45)
        XCTAssertEqual(floating, 101)
        XCTAssertEqual(desk, 2)
    }

    @MainActor
    func testClosingOneMixerReleasesItsScopeWithoutClosingTheOther() async {
        let model = SurfaceModel()
        let page = AudioSurfaceUpdates(model)
        var panel: AudioSurfaceUpdates<SurfaceModel>? = AudioSurfaceUpdates(model)
        weak var released = panel
        var desk = 0
        var floating = 0
        let a = page.objectWillChange.sink { desk += 1 }
        let b = panel?.objectWillChange.sink { floating += 1 }
        defer { a.cancel(); b?.cancel() }
        model.level = 12
        panel = nil
        XCTAssertNil(released)
        model.level = 55
        XCTAssertEqual(desk, 2)
        XCTAssertEqual(floating, 1)
        XCTAssertEqual(page.service.level, 55)
        let reopened = AudioSurfaceUpdates(model)
        XCTAssertEqual(reopened.service.level, 55)
        page.setVisible(false)
        reopened.binding(\.level).wrappedValue = 71
        page.setVisible(true)
        XCTAssertEqual(page.service.level, 71)
        XCTAssertEqual(desk, 3)
        XCTAssertEqual(floating, 1)
    }

    /// 9.2: the list of apps is made only while a view shows it.
    @MainActor
    func testAModelIsToldWhichViewsShowIt() {
        let model = ListedModel()
        let page = AudioSurfaceUpdates(model, visible: false)
        XCTAssertEqual(model.count, 0)
        autoreleasepool {
            let panel = AudioSurfaceUpdates(model)
            XCTAssertEqual(model.count, 1)
            withExtendedLifetime(panel) { page.setVisible(true) }
            XCTAssertEqual(model.count, 2)
        }
        XCTAssertEqual(model.count, 1, "a closed panel no longer shows it")
        page.setVisible(false)
        XCTAssertEqual(model.count, 0)
    }

    private final class ListedModel: ObservableObject, AudioListed {
        private let surfaces = NSHashTable<AnyObject>.weakObjects()
        var count: Int { surfaces.allObjects.count }
        func setListed(_ listed: Bool, by surface: AnyObject) {
            if listed { surfaces.add(surface) } else { surfaces.remove(surface) }
        }
    }

    private final class SurfaceModel: ObservableObject {
        @Published var level = 0
    }

    /// Before this change every meter observed the same published dictionary.
    private final class SharedLevels: ObservableObject {
        @Published var levels: [pid_t: Float] = [:]
    }
}
