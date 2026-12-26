import CoreAudio
import XCTest
@testable import AllOfMacOS

/// Value-only proofs: no audio engine, HAL, stored routes or wall-clock waits.
final class AudioWorkspacePresentationTests: XCTestCase {
    private let a = AudioOutputDevice(id: 1, uid: "one", name: "Studio Display")
    private let b = AudioOutputDevice(id: 2, uid: "two", name: "Studio Display")

    func testSavedRouteIsNotALiveConfirmationAndNamesAreNotKeys() {
        let directory = AudioWorkspaceDirectory(devices: [b, a], currentID: a.id, airPlay: [b.uid])
        XCTAssertEqual(directory.name(a), "1. Studio Display")
        XCTAssertEqual(directory.name(b), "2. Studio Display")
        XCTAssertEqual(directory.route(for: nil).label, "System")
        XCTAssertEqual(directory.route(for: "").detail, "System Default")
        XCTAssertEqual(directory.route(for: b.uid).detail, "Saved: 2. Studio Display")
        XCTAssertEqual(directory.current, a)
        XCTAssertFalse(directory.currentIsAirPlay)
        let after = AudioWorkspaceDirectory(devices: [a], currentID: a.id)
        let saved = after.route(for: b.uid)
        XCTAssertTrue(saved.missing)
        XCTAssertEqual(saved.displayName, "Saved Output")
        XCTAssertTrue(saved.detail.contains("unconfirmed"))
        XCTAssertEqual(directory.route(for: b.uid).displayName, "2. Studio Display")
        XCTAssertEqual(saved.uid, b.uid, "Keep the preference, never transfer to a same-name device")
        XCTAssertTrue(saved.detail.contains("System Default"))
        XCTAssertEqual(AudioWorkspaceDirectory().route(for: b.uid).label, "Unknown")
        XCTAssertNil(AudioWorkspaceDirectory(devices: [a], currentID: b.id).current)
    }

    func testDuplicateOutputLabelsUseConnectionsBeforeStableOrdinals() {
        let c = AudioOutputDevice(id: 3, uid: "three", name: a.name)
        let types: [String: UInt32] = [a.uid: kAudioDeviceTransportTypeHDMI, b.uid: kAudioDeviceTransportTypeUSB,
                                       c.uid: kAudioDeviceTransportTypeHDMI]
        let pair = AudioWorkspaceDirectory(devices: [b, a], currentID: a.id, transports: types)
        XCTAssertEqual(pair.name(a), "Studio Display (HDMI)")
        XCTAssertEqual(pair.name(b), "Studio Display (USB)")
        XCTAssertEqual(pair.route(for: b.uid).uid, b.uid)
        for devices in [[a, b, c], [c, a, b]] {
            let group = AudioWorkspaceDirectory(devices: devices, currentID: a.id, transports: types)
            XCTAssertEqual(group.name(a), "1. Studio Display (HDMI)")
            XCTAssertEqual(group.name(b), "Studio Display (USB)")
            XCTAssertEqual(group.name(c), "2. Studio Display (HDMI)")
        }
        let remaining = AudioWorkspaceDirectory(devices: [a], currentID: a.id, transports: types)
        XCTAssertEqual(remaining.name(a), "Studio Display")
        XCTAssertTrue(remaining.route(for: b.uid).missing)
    }

    func testAppMenuRejectsStaleOrUnsupportedOutputs() {
        let directory = AudioWorkspaceDirectory(devices: [a, b], currentID: a.id)
        XCTAssertEqual(directory.choice(for: a, observedUID: b.uid, transport: kAudioDeviceTransportTypeBuiltIn,
                                        effectsEnabled: true), .disconnected)
        XCTAssertEqual(directory.choice(for: b, observedUID: b.uid, transport: kAudioDeviceTransportTypeAirPlay,
                                        effectsEnabled: false), .needsEffects)
        XCTAssertEqual(directory.choice(for: b, observedUID: b.uid, transport: 0,
                                        effectsEnabled: false), .unknownTransport)
        XCTAssertEqual(directory.choice(for: b, observedUID: b.uid, transport: kAudioDeviceTransportTypeAirPlay,
                                        effectsEnabled: true), .available)
        XCTAssertEqual(directory.choice(for: a, observedUID: a.uid, transport: kAudioDeviceTransportTypeBuiltIn,
                                        effectsEnabled: false), .available)
    }

    func testUnsupportedAndUnreadableLevelsAreNeverZeroOrMute() {
        let fixed = AudioOutputReadback()
        XCTAssertNil(fixed.percent)
        XCTAssertNil(fixed.muted)
        XCTAssertFalse(fixed.adjustable)
        XCTAssertEqual(fixed.label, "Device volume")
        let unreadable = AudioOutputReadback(level: .nan, writable: true)
        XCTAssertNil(unreadable.percent)
        XCTAssertFalse(unreadable.adjustable)
        XCTAssertEqual(unreadable.label, "Level unavailable")
        XCTAssertEqual(AudioOutputReadback(level: 0, mute: false, writable: true).label, "0%")
        XCTAssertEqual(AudioOutputReadback(level: 0, writable: true).label, "Muted")
        XCTAssertEqual(AudioOutputReadback(level: 0.55, mute: true, writable: true).label, "Muted")
        XCTAssertEqual(AudioOutputReadback(level: 0.55, mute: false, writable: true).label, "55%")
    }

    func testMuteClickChecksTheVisibleActionOnceAndDeclinesAChangedDeviceOrExternalMute() throws {
        let playing = AudioOutputReadback(level: 0.55, mute: false, writable: true)
        let muted = AudioOutputReadback(level: 0.55, mute: true, writable: true)
        let shown = try XCTUnwrap(AudioMuteIntent(a, reading: playing))
        var probes = 0
        XCTAssertFalse(shown.accepts(b, reading: playing) { _ in probes += 1; return playing })
        XCTAssertFalse(shown.accepts(a, reading: muted) { _ in probes += 1; return playing })
        XCTAssertEqual(probes, 0, "An already outdated action does not probe any hardware.")
        XCTAssertFalse(shown.accepts(a, reading: playing) { device in
            XCTAssertEqual(device, a)
            probes += 1
            return muted
        })
        XCTAssertEqual(probes, 1)
        XCTAssertFalse(shown.accepts(a, reading: playing) { _ in nil })
        XCTAssertFalse(shown.accepts(a, reading: playing) { _ in AudioOutputReadback() })
        XCTAssertTrue(shown.accepts(a, reading: playing) { _ in playing })
    }

    func testMuteAdmissionKeepsScalarFallbackAndIndependentMuteSwitches() throws {
        let unknown = AudioOutputReadback()
        XCTAssertNil(AudioMuteIntent(a, reading: unknown))
        XCTAssertNil(AudioMuteIntent(nil, reading: AudioOutputReadback(mute: true)))
        let zero = AudioOutputReadback(level: 0, writable: true)
        let unmute = try XCTUnwrap(AudioMuteIntent(a, reading: zero))
        XCTAssertTrue(unmute.accepts(a, reading: zero) { _ in zero })
        XCTAssertFalse(unmute.accepts(a, reading: zero) { _ in AudioOutputReadback(level: 0, mute: false) })
        let independent = AudioOutputReadback(mute: false)
        let mute = try XCTUnwrap(AudioMuteIntent(a, reading: independent))
        XCTAssertTrue(mute.accepts(a, reading: independent) { _ in independent })
    }

    func testOnlyNewestVolumeCompletionClearsADraftAndDragsCannotFollowASwitch() throws {
        var interaction = AudioVolumeInteraction()
        interaction.beginDrag(a)
        let old = try XCTUnwrap(interaction.request(10, on: a))
        let new = try XCTUnwrap(interaction.request(40, on: a))
        XCTAssertFalse(interaction.finish(old))
        XCTAssertEqual(interaction.draft, 40)
        XCTAssertTrue(interaction.finish(new))
        XCTAssertEqual(interaction.draft, 40, "A callback must not move a thumb during a drag")
        let pending = try XCTUnwrap(interaction.request(80, on: a))
        interaction.deviceChanged()
        XCTAssertFalse(interaction.finish(pending))
        XCTAssertNil(interaction.draft)
        XCTAssertNil(interaction.request(80, on: b))
        XCTAssertNil(interaction.request(80, on: a), "Even switching back requires a new drag")
        interaction.endDrag()
        let keyboard = try XCTUnwrap(interaction.request(35, on: b))
        XCTAssertTrue(interaction.finish(keyboard))
        XCTAssertNil(interaction.draft)
        XCTAssertFalse(interaction.busy)
        XCTAssertNil(interaction.request(.infinity, on: a))
    }

    func testPeakHoldIsSharedByRowsAndStripsAndDoesNotExtendOnLowerSamples() throws {
        var marker = AudioPeakHold()
        marker.accept(0.9, at: 0)
        marker.accept(0.4, at: 1)
        let first = try XCTUnwrap(marker.deadline)
        XCTAssertEqual(first, 2.2, accuracy: 0.0001)
        marker.accept(0.6, at: 1.3)
        XCTAssertEqual(marker.deadline, first)
        XCTAssertEqual(marker.peak, 0.9)
        marker.accept(1.1, at: 1.4)
        XCTAssertEqual(marker.peak, 1)
        marker.accept(0.25, at: 1.5)
        let second = try XCTUnwrap(marker.deadline)
        marker.release(first)
        XCTAssertEqual(marker.peak, 1, "Old timer must not clear a newer marker")
        marker.release(second)
        XCTAssertEqual(marker.peak, 0.25)
        XCTAssertNil(marker.deadline)
        marker.accept(.nan, at: 3)
        marker.accept(0, at: 5)
        XCTAssertEqual(marker.peak, 0)
    }
}
