import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Pure snapshots only. No HAL access, default-device changes or live mixer.
final class AudioRouteAndVolumeTests: XCTestCase {
    func testEveryStoredTickStepsInBothDirectionsIncludingUnity() {
        let ticks = Array(0...100) + Array(stride(from: 105, through: 400, by: 5))
        for i in ticks.indices {
            let input = AOMVolumeScale.stored(AOMVolumeScale.gain(shown: Double(ticks[i]) / 100))
            for up in [false, true] {
                let next = AOMVolumeScale.stepped(input, up: up)
                let saved = AOMVolumeScale.stored(next)
                let target = ticks[min(ticks.count - 1, max(0, i + (up ? 1 : -1)))]
                XCTAssertEqual(AOMVolumeScale.percent(saved), target, "From \(ticks[i])%, up: \(up)")
            }
        }
        XCTAssertEqual(AOMVolumeScale.stepped(Double(Float(1).nextDown), up: true), 1.05)
        XCTAssertEqual(AOMVolumeScale.percent(AOMVolumeScale.stepped(Double(Float(1).nextUp), up: false)), 99)
        XCTAssertEqual(AOMVolumeScale.stepped(1.12, up: true), 1.15)
        XCTAssertEqual(AOMVolumeScale.stepped(1.12, up: false), 1.10)
        XCTAssertEqual(AOMVolumeScale.stored(1.51), 1.5)
    }

    func testPreferenceIsNotProofOfPlaybackAndRecoveryIsBoundToUID() {
        let left = AudioOutputDevice(id: 1, uid: "left", name: "Display")
        let right = AudioOutputDevice(id: 2, uid: "right", name: "Display")
        let both = AudioWorkspaceDirectory(devices: [left, right], currentID: left.id)
        let disconnected = AudioWorkspaceDirectory(devices: [left], currentID: left.id)
        var app = AppAudioState(pid: 42, name: "Music", gain: 1, muted: false, tapped: true,
                                outputDeviceUID: right.uid, processing: .applied(right.uid))
        func status(_ directory: AudioWorkspaceDirectory, enabled: Bool = true) -> AudioRouteState {
            AudioRouteState.application(app, enabled: enabled, route: directory.route(for: app.outputDeviceUID),
                                        currentUID: directory.current?.uid)
        }

        XCTAssertEqual(status(both), .applied)
        XCTAssertEqual(status(disconnected), .reconnecting)
        app.processing = .overloaded(left.uid)
        XCTAssertEqual(status(disconnected), .reconnecting)
        app.error = "Output failed"
        XCTAssertEqual(status(disconnected), .error)
        XCTAssertEqual(status(both, enabled: false), .off)
        app.error = nil
        app.processing = .applied(left.uid)
        XCTAssertEqual(status(both), .connecting, "Fallback is still active")
        app.processing = .reconnecting(right.uid)
        XCTAssertEqual(status(both), .reconnecting)
        app.processing = .overloaded(right.uid)
        XCTAssertEqual(status(both), .overloaded)
        app.processing = .applied(right.uid)
        XCTAssertEqual(status(both), .applied)
        app.processing = .native
        XCTAssertEqual(status(both), .native)
        app.processing = .idle
        XCTAssertEqual(status(both), .idle)
    }

    func testMasterDoesNotInheritAnotherOutputsWarnings() {
        let recovering = AppAudioState(pid: 1, name: "A", gain: 1, muted: false, tapped: false,
                                       processing: .reconnecting("A"))
        var warning = recovering
        warning.processing = .overloaded("A")
        XCTAssertNotEqual(warning, recovering, "A state-only change must update the published list")
        let apps = [warning, recovering]
        XCTAssertEqual(AudioRouteState.system(uid: "A", issue: true, switching: false, apps: apps), .error)
        XCTAssertEqual(AudioRouteState.system(uid: "A", issue: false, switching: false, apps: apps), .reconnecting)
        XCTAssertEqual(AudioRouteState.system(uid: "A", issue: false, switching: false, apps: [warning]), .overloaded)
        XCTAssertEqual(AudioRouteState.system(uid: "B", issue: false, switching: false, apps: apps), .native)
        XCTAssertEqual(AudioRouteState.system(uid: "B", issue: false, switching: true, apps: apps), .connecting)
        XCTAssertEqual(AudioRouteState.system(uid: nil, issue: false, switching: false, apps: []), .reconnecting)
    }

    func testNativeSystemOutputCannotClaimAnUnconfirmedMix() {
        func status(_ apps: [AppAudioState], switching: Bool = false) -> AudioRouteState {
            AudioRouteState.system(uid: "speakers", issue: false, switching: switching, apps: apps)
        }
        var app = AppAudioState(pid: 12, name: "Music", bundleID: "music", gain: 0.8,
                                muted: false, tapped: true, isPlaying: true, processing: .native)
        XCTAssertEqual(status([]), .native, "Having a default device alone is not evidence of a mix")
        XCTAssertEqual(status([app]), .native)
        app.processing = .applied("headphones")
        XCTAssertEqual(status([app]), .native)
        app.processing = .applied("speakers")
        XCTAssertEqual(status([app]), .applied)
        XCTAssertEqual(status([app], switching: true), .connecting)
        app.outputDeviceUID = "headphones"
        XCTAssertEqual(status([app]), .native, "The previous route is still draining")
        app.outputDeviceUID = "speakers"
        app.error = "Unavailable"
        XCTAssertEqual(status([app]), .native)
    }

    func testMixOffSuppressesStaleTapPlaybackAndAdjustmentsWithoutChangingTheSavedValue() {
        let device = AudioOutputDevice(id: 1, uid: "speaker", name: "Speakers")
        let directory = AudioWorkspaceDirectory(devices: [device], currentID: device.id)
        var app = AppAudioState(pid: 42, name: "Music", bundleID: "music", gain: 0.8, muted: false,
                                tapped: true, magicBoost: true, isPlaying: true, processing: .applied(device.uid))
        func display(_ enabled: Bool, simulated: Bool = false) -> AudioMixPresentation {
            AudioMixPresentation(app: app, enabled: enabled, route: directory.route(for: app.outputDeviceUID),
                                 currentUID: directory.current?.uid, simulatedSignal: simulated)
        }

        XCTAssertTrue(display(true).showsMeter)
        XCTAssertTrue(display(true).showsPlayback)
        XCTAssertTrue(display(true).canEdit)
        XCTAssertEqual(display(true).volumeValue("80%"), "80%")
        let off = display(false, simulated: true)
        XCTAssertEqual(off.status, .off)
        XCTAssertFalse(off.showsMeter)
        XCTAssertFalse(off.showsPlayback)
        XCTAssertFalse(off.canEdit)
        XCTAssertEqual(off.volumeValue("80%"), "Mixing off, saved value 80%")
        XCTAssertEqual(app.gain, 0.8)
        XCTAssertTrue(app.magicBoost)

        app.muted = true
        XCTAssertFalse(display(true, simulated: true).showsMeter)
        XCTAssertFalse(display(true).showsPlayback)
        app.muted = false
        app.processing = .connecting
        XCTAssertFalse(display(true).showsMeter)
        XCTAssertEqual(display(true).volumeValue("80%"), "Connecting, saved value 80%")
        app.processing = .applied(device.uid)
        app.outputDeviceUID = "disconnected"
        XCTAssertFalse(display(true).showsMeter)
        app.outputDeviceUID = nil
        app.tapped = false
        XCTAssertFalse(display(true).showsMeter)
        XCTAssertTrue(display(true, simulated: true).showsMeter)
        app.bundleID = "pid-42"
        XCTAssertFalse(display(true).canEdit)
    }

    func testMuteAllAbsorbsOnlyItsTimedMutesAndPreservesExistingMutes() {
        func sample(_ key: String, muted: Bool) -> AppAudioState {
            AppAudioState(pid: 42, name: key, bundleID: key, gain: 1, muted: muted, tapped: false)
        }
        let rows = [sample("timed", muted: true), sample("manual", muted: true),
                    sample("open", muted: false), sample("manual", muted: false),
                    sample("pid-4", muted: false), sample("", muted: false)]
        let saved = AppAudioMixerService.muteAllSnapshot(rows, timed: ["timed", "not-listed"])
        XCTAssertEqual(saved, ["timed": false, "manual": true, "open": false])
    }

    func testMicrophoneAndBalanceGestureRejectsReusedIDsAndRestoredDevicesUntilRelease() {
        let headphones = AudioOutputDevice(id: 33, uid: "A", name: "Device")
        let replacement = AudioOutputDevice(id: 33, uid: "B", name: "Device")
        var gesture = AudioDeviceGesture()
        XCTAssertTrue(gesture.allows(headphones))
        gesture.begin(headphones)
        XCTAssertFalse(gesture.allows(replacement))
        gesture.deviceChanged()
        gesture.begin(replacement)
        XCTAssertFalse(gesture.allows(replacement))
        XCTAssertFalse(gesture.allows(headphones))
        gesture.end()
        XCTAssertTrue(gesture.allows(replacement))
        XCTAssertFalse(gesture.allows(AudioOutputDevice(id: 33, uid: "", name: "Device")))
    }
}
