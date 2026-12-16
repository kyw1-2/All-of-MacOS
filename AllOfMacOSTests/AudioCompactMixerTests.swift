import Darwin
import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AudioCompactMixerTests: XCTestCase {
    private func app(_ pid: pid_t, _ bundle: String, playing: Bool = false, muted: Bool = false,
                     processing: AppAudioState.Processing = .idle, output: String? = nil) -> AppAudioState {
        AppAudioState(pid: pid, name: bundle, bundleID: bundle, gain: 1,
                      muted: muted, tapped: playing, outputDeviceUID: output,
                      isPlaying: playing, processing: processing)
    }

    func testEffectAdjustmentsKeepEveryMarkAndSuppressDuplicateDragWrites() {
        let cases: [(AudioAdjustmentScale, Int)] = [(.appBalance, 200), (.outputBalance, 40), (.overdrive, 60)]
        for (scale, stops) in cases {
            let bounds = scale.bounds
            let span = bounds.upperBound - bounds.lowerBound
            var previous = bounds.lowerBound
            var changes: [Double] = [previous]
            // Multiple pointer locations can map to the same stored mark.
            for i in 0...6000 {
                let raw = bounds.lowerBound + span * Double(i) / 6000
                if let next = scale.change(raw, from: previous) {
                    changes.append(next)
                    previous = Double(Float(next))
                }
            }
            XCTAssertEqual(changes.count, stops + 1)
            XCTAssertEqual(changes.last, bounds.upperBound)
            for (index, value) in changes.enumerated() {
                let readback = Double(Float(value))
                XCTAssertEqual(scale.snapped(readback), value)
                XCTAssertEqual(scale.adjacent(readback, up: true), changes[min(index + 1, stops)])
                XCTAssertEqual(scale.adjacent(readback, up: false), changes[max(index - 1, 0)])
            }
            XCTAssertNil(scale.change(.nan, from: 0))
            XCTAssertNil(scale.change(.infinity, from: 0))
        }
        XCTAssertEqual(AudioAdjustmentScale.outputBalance.adjacent(-0.03, up: true), 0)
        XCTAssertEqual(AudioAdjustmentScale.outputBalance.adjacent(-0.03, up: false), -0.05)
        XCTAssertEqual(AudioAdjustmentScale.overdrive.snapped(9), 4)
        XCTAssertEqual(AudioAdjustmentScale.overdrive.snapped(.nan), 1)
    }

    func testChannelBankPreservesTheLastVisibleCardAndBothSelectionGutters() {
        let width: CGFloat = 632 // 980 minus inspector, divider allowance and page margins
        let gutter = AudioChannelLayout.gutter
        let previous = 5 * AudioChannelLayout.preferred + 6 * gutter
        let five = AudioChannelLayout.stripWidth(available: width, count: 5)
        XCTAssertGreaterThan(previous, width)
        XCTAssertLessThanOrEqual(5 * five + 6 * gutter, width)
        XCTAssertGreaterThanOrEqual(five, AudioChannelLayout.minimum)
        XCTAssertEqual(AudioChannelLayout.stripWidth(available: width, count: 30), five,
                       "Additional apps scroll, they do not shrink the visible strips")
        XCTAssertEqual(AudioChannelLayout.stripWidth(available: 1100, count: 5), AudioChannelLayout.preferred)
        let narrow = AudioChannelLayout.minimumBankWidth
        XCTAssertEqual(AudioChannelLayout.stripWidth(available: narrow, count: 3) * 3 + 4 * gutter, narrow)
        XCTAssertEqual(AudioChannelLayout.stripWidth(available: 0, count: 0), AudioChannelLayout.preferred)
    }

    func testRecentKeepsCurrentFavoritesSelectionMuteAndDiagnostics() {
        let apps = [app(1, "favorite"), app(2, "playing", playing: true),
                    app(3, "recent"), app(4, "inspected"), app(5, "muted", muted: true),
                    app(6, "failed", processing: .error),
                    app(7, "recovering", processing: .reconnecting("receiver")),
                    app(8, "old", output: "receiver")]
        let listing = AudioMixerListing(apps: apps, favorites: ["favorite"], hidden: [], showAll: false, query: "") {
            AudioMixerScope.recent.keeps($0, recent: $0.pid == 3, configured: $0.outputDeviceUID != nil, selected: $0.pid == 4)
        }
        XCTAssertEqual(listing.favorites.map(\.pid), [1])
        XCTAssertEqual(listing.active.first?.pid, 2)
        XCTAssertEqual(Set(listing.all.map(\.pid)), Set<pid_t>(1...7))
        XCTAssertTrue(AudioMixerScope.mix.keeps(apps[7], recent: false, configured: true, selected: false))
    }

    func testRecentEndsAtSixtySecondsWithoutAcceptingFutureObservations() {
        XCTAssertTrue(AudioMixerScope.isRecent(last: 100, now: 100))
        XCTAssertTrue(AudioMixerScope.isRecent(last: 100, now: 159.99))
        XCTAssertFalse(AudioMixerScope.isRecent(last: 100, now: 160))
        XCTAssertFalse(AudioMixerScope.isRecent(last: 100, now: 99))
        XCTAssertFalse(AudioMixerScope.isRecent(last: .nan, now: 160))
    }

    func testScopeRespectsExistingShowAllPreferenceUntilExplicitChoice() throws {
        let suite = "AudioCompactMixerTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AudioMixerScope.stored(defaults), .mix)
        defaults.set(true, forKey: "AOMAudioShowAllApps")
        XCTAssertEqual(AudioMixerScope.stored(defaults), .all)
        defaults.set("recent", forKey: "AOMAudioMixerScope")
        XCTAssertEqual(AudioMixerScope.stored(defaults), .recent)
    }

    func testSavedBypassedAndAppliedAreDistinctAndUseTheRightUID() {
        let directory = AudioWorkspaceDirectory()
        let route = directory.route(for: nil)
        let applied = app(10, "music", playing: true, processing: .applied("local"))
        let native = app(10, "music", playing: true, processing: .native)
        let off = AudioMixPresentation(app: applied, enabled: false, route: route, currentUID: "local", airPlayBypass: true)
        XCTAssertEqual(off.effectMode, .saved)
        XCTAssertTrue(off.canInspect)
        XCTAssertFalse(off.canEdit)
        XCTAssertFalse(off.showsMeter)
        XCTAssertEqual(off.rowStatus(muted: true), "Saved")

        let bypassed = AudioMixPresentation(app: native, enabled: true, route: route, currentUID: "local", airPlayBypass: true)
        XCTAssertEqual(bypassed.effectMode, .bypassed)
        XCTAssertTrue(bypassed.canEdit, "A bypass can still store a mix for later")
        XCTAssertFalse(bypassed.showsMeter)
        XCTAssertTrue(bypassed.volumeValue("50%").contains("saved"))
        XCTAssertEqual(bypassed.rowStatus(muted: true), "Bypassed")

        let replaced = AudioMixPresentation(app: applied, enabled: true, route: route, currentUID: "new")
        XCTAssertEqual(replaced.status, .connecting)
        XCTAssertEqual(replaced.effectMode, .saved)
        XCTAssertFalse(replaced.showsMeter)

        let verified = AudioMixPresentation(app: applied, enabled: true, route: route, currentUID: "local")
        XCTAssertEqual(verified.effectMode, .applied)
        XCTAssertTrue(verified.showsMeter)
        XCTAssertEqual(verified.rowStatus(muted: true, timed: true), "Timed Mute")
    }

    func testOnlyAppliedMixCanAdvertiseBoostOrUnexpiredMute() {
        let route = AudioWorkspaceDirectory().route(for: nil)
        let source = app(10, "music", processing: .applied("local"))
        let active = AudioMixPresentation(app: source, enabled: true, route: route, currentUID: "local")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let end = now.addingTimeInterval(10)
        XCTAssertTrue(active.showsBoost(1.5))
        XCTAssertFalse(active.showsBoost(1))
        XCTAssertEqual(active.activeMuteEnd(muted: true, deadline: end, now: now), end)
        XCTAssertNil(active.activeMuteEnd(muted: false, deadline: end, now: now))
        XCTAssertNil(active.activeMuteEnd(muted: true, deadline: end, now: end))
        XCTAssertNil(active.activeMuteEnd(muted: true, deadline: nil, now: now))
        let native = app(10, "music", processing: .native)
        for inactive in [
            AudioMixPresentation(app: source, enabled: false, route: route, currentUID: "local"),
            AudioMixPresentation(app: source, enabled: true, route: route, currentUID: "new"),
            AudioMixPresentation(app: native, enabled: true, route: route, currentUID: "local", airPlayBypass: true)
        ] {
            XCTAssertFalse(inactive.showsBoost(1.5))
            XCTAssertNil(inactive.activeMuteEnd(muted: true, deadline: end, now: now))
        }
    }

    func testRouteMenuRequiresTheSameEditableAppAtOpenAndDispatch() {
        let source = app(10, "music", processing: .applied("studio"), output: "studio")
        let idle = app(10, "music", processing: .idle, output: "studio")
        XCTAssertTrue(AudioMixPresentation.canRoute(source, live: idle, enabled: true))
        XCTAssertFalse(AudioMixPresentation.canRoute(source, live: source, enabled: false))
        for stale in [app(10, "music", processing: .off, output: "studio"),
                      app(10, "different", output: "studio"), app(11, "music", output: "studio"),
                      app(10, "music", output: "other")] {
            XCTAssertFalse(AudioMixPresentation.canRoute(source, live: stale, enabled: true))
            XCTAssertFalse(AudioMixPresentation.canRoute(stale, live: source, enabled: true))
        }
        for unsupported in [app(9, ""), app(9, "pid-9")] {
            XCTAssertFalse(AudioMixPresentation.canRoute(unsupported, live: unsupported, enabled: true))
        }
    }

    func testLiveSystemOutputAndSilentAppUseDifferentEvidence() {
        XCTAssertEqual(AudioRouteState.native.systemLabel(airPlay: false, muted: false), "System Output")
        XCTAssertEqual(AudioRouteState.native.systemLabel(airPlay: true, muted: true), "AirPlay by macOS · Muted")
        XCTAssertTrue(AudioRouteState.error.systemLabel(airPlay: false, muted: true).contains("Error"))
        var track = app(10, "music", playing: true, processing: .applied("local"))
        let route = AudioWorkspaceDirectory().route(for: nil)
        func presentation() -> AudioMixPresentation {
            AudioMixPresentation(app: track, enabled: true, route: route, currentUID: "local")
        }
        XCTAssertEqual(presentation().rowSymbol(muted: false), "waveform")
        track.isPlaying = false
        XCTAssertFalse(presentation().showsMeter, "An old tap is not evidence of current signal")
        XCTAssertEqual(presentation().rowSymbol(muted: false), "checkmark.circle")
        XCTAssertEqual(presentation().rowSymbol(muted: true), "speaker.slash")
        XCTAssertEqual(presentation().rowSymbol(muted: true, timed: true), "clock")
        track.error = "Device missing"
        XCTAssertEqual(presentation().rowSymbol(muted: true), "exclamationmark.triangle")
        XCTAssertEqual(presentation().rowStatus(muted: true), "Error")
    }

    func testReconnectTargetsCannotFollowReusedPIDOrDifferentProcessOfSameApp() {
        let reviewed = app(12, "player")
        XCTAssertFalse(AppAudioMixerService.matches(reviewed, in: [app(12, "different")]))
        XCTAssertFalse(AppAudioMixerService.matches(reviewed, in: [app(13, "player")]))
        XCTAssertTrue(AppAudioMixerService.matches(reviewed, in: [app(12, "player", playing: true)]))
    }
}
