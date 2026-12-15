import CoreAudio
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AudioDirectNeutralReleaseTests: XCTestCase {
    private func decide(_ session: AirPlayDirectPolicy.Kind?, needsProcessing: Bool, settled: Bool = false,
                        muted: Bool = false, playing: Bool = true, direct: Bool = true) -> AirPlayDirectPolicy.Decision {
        AirPlayDirectPolicy.decide(session: session, wantsDirect: direct, sameDevice: true, playing: playing,
                                  muted: muted, hasProcessObjects: true, idleSeconds: 0,
                                  needsProcessing: needsProcessing, neutralReleaseReady: settled)
    }

    func testNeutralStartsNativeAndReleasesOnlyOnceAfterAnEffectIsReset() {
        var session: AirPlayDirectPolicy.Kind? = nil
        var attaches = 0
        var releases = 0
        func sweep(needsProcessing: Bool, settled: Bool = false) {
            switch decide(session, needsProcessing: needsProcessing, settled: settled) {
            case .attach: attaches += 1; session = .direct
            case .releaseNeutral: releases += 1; session = nil
            case .keep, .wait: break
            default: XCTFail("unexpected transition")
            }
        }
        sweep(needsProcessing: false)
        XCTAssertEqual(attaches, 0)
        sweep(needsProcessing: true)
        sweep(needsProcessing: true)
        XCTAssertEqual(attaches, 1)
        sweep(needsProcessing: false)
        XCTAssertEqual(releases, 0, "a fader can cross unity without choosing it")
        sweep(needsProcessing: false, settled: true)
        sweep(needsProcessing: false, settled: true)
        XCTAssertEqual(releases, 1)
        XCTAssertNil(session)
        sweep(needsProcessing: true)
        sweep(needsProcessing: true)
        XCTAssertEqual(attaches, 2, "an actual effect rearms exactly once")
    }

    func testPreservesMuteEffectsAndTheQueuedPath() {
        XCTAssertEqual(decide(.direct, needsProcessing: false, settled: true, muted: true), .downgrade)
        XCTAssertEqual(decide(.muteOnly, needsProcessing: false, settled: true, muted: true), .keep)
        XCTAssertEqual(decide(nil, needsProcessing: false, muted: true), .attachMuteOnly)
        XCTAssertEqual(decide(.direct, needsProcessing: true, settled: true), .keep)
        XCTAssertEqual(decide(.direct, needsProcessing: true, settled: true, playing: false), .keep)
        XCTAssertEqual(decide(.muteOnly, needsProcessing: false, settled: true), .upgrade,
                       "the mute-only session may still share a tap with a retiring stream")
        XCTAssertEqual(decide(.queued, needsProcessing: false, settled: true, direct: false), .keep)
        XCTAssertEqual(decide(nil, needsProcessing: false, direct: false), .attach, "the caller retains queued-path policy")
    }

    func testOnlyAnUnpinnedDeviceAndUIDMatchingDefaultCanUseNativePlayback() throws {
        var snapshot = AudioControlSnapshot()
        let homePod = AudioOutputDevice(id: 70, uid: "homepod", name: "HomePod")
        let other = AudioOutputDevice(id: 71, uid: "other", name: "HomePod")
        snapshot.defaultOutputID = homePod.id
        snapshot.defaultOutputUID = homePod.uid
        snapshot.devices = [homePod, other]
        let suite = "AudioDirectNeutralReleaseTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bundleID = "com.example.player"
        let key = AOMDefaultsKey.audioRoute(bundleID)
        let mayPlayNatively = {
            snapshot.targetOutputUID(for: bundleID, defaults: defaults).flatMap(snapshot.device(uid:)).map {
                snapshot.usesUnpinnedDefaultOutput($0, bundleID: bundleID, defaults: defaults)
            } == true
        }
        XCTAssertTrue(mayPlayNatively())
        defaults.set(homePod.uid, forKey: key)
        XCTAssertFalse(mayPlayNatively(), "an explicit pin stays effective when the system output changes later")
        defaults.set(other.uid, forKey: key)
        XCTAssertFalse(mayPlayNatively())
        defaults.set("temporarily-unplugged", forKey: key)
        XCTAssertFalse(mayPlayNatively())
        XCTAssertEqual(defaults.string(forKey: key), "temporarily-unplugged")
        defaults.removeObject(forKey: key)
        XCTAssertFalse(snapshot.usesUnpinnedDefaultOutput(AudioOutputDevice(id: 73, uid: homePod.uid, name: homePod.name),
                                                          bundleID: bundleID, defaults: defaults))
    }

    private final class Clock {
        var now: TimeInterval = 0
        var work: [(at: TimeInterval, run: () -> Void)] = []

        var timing: AirPlayLifecycleTiming {
            .init(now: { self.now }, after: { delay, run in self.work.append((self.now + delay, run)) })
        }

        func fire(_ index: Int = 0, at now: TimeInterval) {
            self.now = now
            work.remove(at: index).run()
        }
    }

    func testExperimentIsOffWithoutDisablingTheExistingDirectPath() throws {
        let suite = "AudioDirectNeutralReleaseTests.flag." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(AirPlayDirectStream.isEnabled(defaults: defaults))
        XCTAssertFalse(AirPlayDirectNeutralRelease.isEnabled(defaults: defaults))

        defaults.set(true, forKey: AirPlayDirectNeutralRelease.enabledKey)
        defaults.set(false, forKey: AirPlayDirectStream.enabledKey)
        XCTAssertTrue(AirPlayDirectNeutralRelease.isEnabled(defaults: defaults))
        XCTAssertFalse(AirPlayDirectStream.isEnabled(defaults: defaults), "the experiment never changes the chosen route")
    }

    func testEarlyWakeReschedulesOnlyTheRemainingHold() throws {
        let homePod = try XCTUnwrap(AudioOutputTarget(id: 70, uid: "homepod"))
        let clock = Clock()
        let gate = AirPlayDirectNeutralRelease(timing: clock.timing)
        var wakeups = 0
        let recheck = { wakeups += 1 }
        XCTAssertFalse(gate.observe(route: homePod, generation: 1, recheck: recheck))
        clock.fire(at: 0.4)
        XCTAssertEqual(wakeups, 0)
        XCTAssertEqual(try XCTUnwrap(clock.work.first).at, 1, accuracy: 0.0001)
        XCTAssertFalse(gate.observe(route: homePod, generation: 1, recheck: recheck))
        XCTAssertEqual(clock.work.count, 1, "a normal early sweep does not queue a second wake")
        clock.fire(at: 1)
        XCTAssertEqual(wakeups, 1)
        XCTAssertTrue(gate.observe(route: homePod, generation: 1, recheck: recheck))
        XCTAssertNil(gate.pending)
    }

    func testSetterCancellationAndTopologyChangeInvalidateScheduledWake() throws {
        let homePod = try XCTUnwrap(AudioOutputTarget(id: 70, uid: "homepod"))
        let clock = Clock()
        let gate = AirPlayDirectNeutralRelease(timing: clock.timing)
        var wakeups = 0
        let recheck = { wakeups += 1 }
        func observe(_ generation: UInt64 = 1) -> Bool {
            gate.observe(route: homePod, generation: generation, recheck: recheck)
        }

        XCTAssertFalse(observe())
        let original = gate.pending
        gate.gainDidChange(1, muted: true) // same gate as both gain/mute setters
        clock.now = 0.2
        XCTAssertFalse(observe())
        XCTAssertNotEqual(gate.pending, original)
        gate.balanceDidChange(-0.25)
        clock.now = 0.4
        XCTAssertFalse(observe())
        gate.processingDidChange() // shared by route, EQ, boost and overdrive setters
        clock.now = 0.6
        XCTAssertFalse(observe())
        clock.now = 0.7
        XCTAssertFalse(observe(2))
        while clock.work.count > 1 { clock.fire(at: clock.work[0].at) }
        XCTAssertEqual(wakeups, 0)
        clock.fire(at: 1.7)
        XCTAssertEqual(wakeups, 1)
        XCTAssertTrue(observe(2))
    }

    func testMissingRouteOrVerificationCannotRelease() throws {
        let homePod = try XCTUnwrap(AudioOutputTarget(id: 70, uid: "homepod"))
        let clock = Clock()
        let gate = AirPlayDirectNeutralRelease(timing: clock.timing)
        XCTAssertFalse(gate.observe(route: homePod, generation: 1, recheck: {}))
        clock.now = 2
        XCTAssertFalse(gate.observe(route: homePod, generation: nil, recheck: {}))
        XCTAssertNil(gate.pending)
        XCTAssertFalse(gate.observe(route: nil, generation: 1, recheck: {}))
    }

    func testRetirementTimeoutRetriesSameTapWithoutUnfencingIt() throws {
        let clock = Clock()
        let handoffs = AirPlayNeutralTeardowns(timing: clock.timing)
        let tap = AirPlayRetiringTap(objectID: 72, uid: UUID())
        var retries: [(AirPlayNeutralTeardowns.Ticket, (AirPlayRetiringTap.Result) -> Void)] = []
        var changes: [AirPlayNeutralTeardowns.State?] = []
        let ticket = try XCTUnwrap(handoffs.begin(pid: 12, bundleID: "player", launchedAt: nil, tap: tap,
                                                retry: { retries.append(($0, $1)) }, changed: { changes.append($0) }))
        clock.fire(at: 4.9)
        XCTAssertEqual(handoffs.state(pid: 12, bundleID: "player"), .pending)
        XCTAssertTrue(retries.isEmpty)
        clock.fire(at: 5)
        XCTAssertEqual(handoffs.state(pid: 12, bundleID: "player"), .timedOut)
        XCTAssertTrue(handoffs.blocks(pid: 12))
        XCTAssertFalse(handoffs.blocks(pid: 13))
        XCTAssertEqual(retries.map { $0.0 }, [ticket])
        XCTAssertTrue(handoffs.reconnect(pid: 12, bundleID: "player"))
        XCTAssertEqual(retries.count, 1, "manual retry cannot double-book an outstanding HAL call")

        let firstReply = try XCTUnwrap(retries.first).1
        firstReply(.unconfirmed(kAudioHardwareUnspecifiedError))
        XCTAssertTrue(handoffs.blocks(pid: 12), "timeout and refusal are not proof the old tap is gone")
        XCTAssertFalse(handoffs.reconnect(pid: 12, bundleID: "unrelated"))
        XCTAssertTrue(handoffs.reconnect(pid: 12, bundleID: "player"))
        XCTAssertEqual(retries.map { $0.0 }, [ticket, ticket])
        let nextReply = try XCTUnwrap(retries.dropFirst().first).1
        firstReply(.gone)
        XCTAssertTrue(handoffs.blocks(pid: 12), "duplicate/late receipt cannot affect the newer retry")
        nextReply(.gone)
        XCTAssertFalse(handoffs.blocks(pid: 12))
        XCTAssertEqual(changes, [.timedOut, .failed, nil])
    }

    func testTerminationAndLateExactResultCannotClearAReplacementTicket() throws {
        let clock = Clock()
        let handoffs = AirPlayNeutralTeardowns(timing: clock.timing)
        let launch = Date(timeIntervalSince1970: 50)
        let first = try XCTUnwrap(handoffs.begin(pid: 12, bundleID: "player", launchedAt: launch,
            tap: .init(objectID: 7, uid: UUID()), retry: { _, _ in XCTFail("stale retry") }, changed: { _ in }))
        handoffs.removeTerminated(pid: 12, bundleID: "player", launchedAt: launch.addingTimeInterval(-1))
        XCTAssertTrue(handoffs.blocks(pid: 12))
        handoffs.removeTerminated(pid: 12, bundleID: "player", launchedAt: launch)
        let second = try XCTUnwrap(handoffs.begin(pid: 12, bundleID: "player", launchedAt: nil,
            tap: .init(objectID: 7, uid: UUID()), retry: { _, _ in XCTFail("unexpected retry") }, changed: { _ in }))
        XCTAssertFalse(handoffs.finish(first, result: .gone))
        XCTAssertTrue(handoffs.blocks(pid: 12))
        XCTAssertTrue(handoffs.finish(second, result: .gone))
        XCTAssertFalse(handoffs.blocks(pid: 12))
        while !clock.work.isEmpty { clock.fire(at: 5) }
    }

    func testLateFirstDestroyCanUnfenceOnlyItsOwnTimedOutRetirement() throws {
        let clock = Clock()
        let handoffs = AirPlayNeutralTeardowns(timing: clock.timing)
        var completeRetry: ((AirPlayRetiringTap.Result) -> Void)?
        let ticket = try XCTUnwrap(handoffs.begin(pid: 12, bundleID: "player", launchedAt: nil,
            tap: .init(objectID: 7, uid: UUID()), retry: { _, finish in completeRetry = finish }, changed: { _ in }))
        clock.fire(at: 5)
        XCTAssertTrue(handoffs.blocks(pid: 12))
        XCTAssertTrue(handoffs.finish(ticket, result: .gone))
        XCTAssertFalse(handoffs.blocks(pid: 12))
        completeRetry?(.unconfirmed(nil))
        XCTAssertNil(handoffs.state(pid: 12, bundleID: "player"))
    }

    func testRecoveryNeverDestroysAReusedOrUnconfirmedObjectID() {
        let tap = AirPlayRetiringTap(objectID: 7, uid: UUID())
        var destroyed: [AudioObjectID] = []
        func retire(identity: AirPlayRetiringTap.Identity, status: OSStatus) -> AirPlayRetiringTap.Result {
            tap.retire(identify: { XCTAssertEqual($0, tap); return identity }, destroy: {
                destroyed.append($0)
                return status
            })
        }
        XCTAssertEqual(retire(identity: .unknown, status: noErr), .unconfirmed(nil))
        XCTAssertEqual(retire(identity: .gone, status: noErr), .gone)
        XCTAssertTrue(destroyed.isEmpty)
        XCTAssertEqual(retire(identity: .exact, status: kAudioHardwareUnspecifiedError), .unconfirmed(kAudioHardwareUnspecifiedError))
        XCTAssertEqual(retire(identity: .exact, status: kAudioHardwareBadObjectError), .gone)
        XCTAssertEqual(destroyed, [7, 7])
    }
}
