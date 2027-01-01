import CoreAudio
import XCTest
@testable import AllOfMacOS

final class RestingRoute910Tests: XCTestCase {
    @available(macOS 14.2, *)
    func testFirstWakeAfterOutputSwapHonoursSoftwareSilenceAndNewDeviceID() {
        let box = MixerBox(gain: 1, muted: false)
        let session = AppAudioEngine.Session(pid: 15, bundleID: "test", tapID: 0, aggregateID: 0,
                                             procID: nil, box: .passRetained(box), gain: 1, muted: false)
        defer { session.box.release() }
        session.outputUID = "old"
        box.beginRender()
        session.isResting = true
        let desk = AudioOutputDevice(id: 4, uid: "desk", name: "Monitor")
        let back = AudioOutputDevice(id: 6, uid: "desk", name: "Monitor")
        var snapshot = AudioControlSnapshot()
        snapshot.devices = [desk]
        snapshot.transport = [4: kAudioDeviceTransportTypeHDMI, 6: kAudioDeviceTransportTypeHDMI]
        snapshot.softwareGains = ["desk": 0]
        var format = AudioStreamBasicDescription()
        format.mFormatID = kAudioFormatLinearPCM
        format.mFormatFlags = kAudioFormatFlagIsFloat
        format.mBitsPerChannel = 32
        format.mChannelsPerFrame = 2
        format.mSampleRate = 44100
        snapshot.tapFormats[session.tapID] = format
        AppAudioEngine.routeResting(session, to: desk, snapshot: snapshot)
        XCTAssertEqual(session.sampleRate, 44100, "Adopt a rate change before the first wake packet")
        XCTAssertEqual(session.outputUID, "desk")
        XCTAssertEqual(box.deviceGain, 0, "The fast wake can start rendering before the next sweep")
        box.beginRender()
        XCTAssertEqual(box.gainRamp.next(), 0)
        XCTAssertTrue(AppAudioEngine.canResume(session, prepared: desk, snapshot: snapshot))
        snapshot.devices = [back]
        XCTAssertFalse(AppAudioEngine.canResume(session, prepared: desk, snapshot: snapshot))
        XCTAssertTrue(AppAudioEngine.canResume(session, prepared: back, snapshot: snapshot))
    }
}
