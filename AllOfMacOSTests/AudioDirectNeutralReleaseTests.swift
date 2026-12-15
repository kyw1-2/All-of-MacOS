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
        XCTAssertEqual(decide(.muteOnly, needsProcessing: false, settled: true), .releaseNeutral,
                       "unmute does not need a renderer when native output is independently confirmed")
        XCTAssertEqual(decide(.muteOnly, needsProcessing: false), .upgrade, "otherwise retain the normal route transition")
        XCTAssertEqual(decide(.queued, needsProcessing: false, settled: true, direct: false), .keep)
        XCTAssertEqual(decide(nil, needsProcessing: false, direct: false), .attach, "the caller retains queued-path policy")
    }

    func testOnlyTheSameDeviceAndUIDAsTheDefaultCanUseNativePlayback() throws {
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
        let resolvedIsDefault = {
            snapshot.targetOutputUID(for: bundleID, defaults: defaults).flatMap(snapshot.device(uid:)).map(snapshot.isDefaultOutput) == true
        }
        XCTAssertTrue(resolvedIsDefault())
        defaults.set(homePod.uid, forKey: key)
        XCTAssertTrue(resolvedIsDefault())
        defaults.set(other.uid, forKey: key)
        XCTAssertFalse(resolvedIsDefault())
        defaults.set("temporarily-unplugged", forKey: key)
        XCTAssertTrue(resolvedIsDefault())
        XCTAssertEqual(defaults.string(forKey: key), "temporarily-unplugged")
        XCTAssertFalse(snapshot.isDefaultOutput(AudioOutputDevice(id: 73, uid: homePod.uid, name: homePod.name)))
    }

    func testEffectOrTopologyChangeRejectsOldCheckAndRestartsTheHold() throws {
        let homePod = try XCTUnwrap(AudioOutputTarget(id: 70, uid: "homepod"))
        var gate = AirPlayDirectNeutralRelease()
        guard case .recheck(let original) = gate.observe(route: homePod, generation: 1, now: 0) else { return XCTFail() }
        XCTAssertEqual(gate.observe(route: homePod, generation: 1, now: 0.5), .keep)
        gate.cancel()
        guard case .recheck(let newer) = gate.observe(route: homePod, generation: 1, now: 1) else { return XCTFail() }
        XCTAssertNotEqual(original, newer)
        XCTAssertEqual(gate.observe(route: homePod, generation: 1, now: 1.5), .keep)
        guard case .recheck(let newest) = gate.observe(route: homePod, generation: 2, now: 2) else { return XCTFail() }
        XCTAssertEqual(gate.pending, newest)
        XCTAssertEqual(gate.observe(route: homePod, generation: 2, now: 2.5), .keep)
        XCTAssertEqual(gate.observe(route: homePod, generation: 2, now: 3), .release)
        XCTAssertNil(gate.pending)
    }

    func testMissingRouteOrVerificationCannotRelease() throws {
        let homePod = try XCTUnwrap(AudioOutputTarget(id: 70, uid: "homepod"))
        var gate = AirPlayDirectNeutralRelease()
        guard case .recheck = gate.observe(route: homePod, generation: 1, now: 0) else { return XCTFail() }
        XCTAssertEqual(gate.observe(route: homePod, generation: nil, now: 2), .keep)
        XCTAssertNil(gate.pending)
        XCTAssertEqual(gate.observe(route: nil, generation: 1, now: 3), .keep)
    }
}
