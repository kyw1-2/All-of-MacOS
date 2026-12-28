import XCTest
@testable import AllOfMacOS

final class DeviceGain910Tests: XCTestCase {
    @available(macOS 14.2, *)
    func testPendingCaptureAndOlderSweepCannotUndoSoftwareMute() throws {
        var snapshot = AudioControlSnapshot()
        snapshot.softwareGains = ["desk": 0.7, "other": 0.4]
        var gate = AudioControlSyncGate()
        let pending = try XCTUnwrap(gate.beginBackground())
        let earlier = snapshot
        let box = MixerBox(gain: 1, muted: false)
        let session = AppAudioEngine.Session(pid: 12, bundleID: "test", tapID: 0, aggregateID: 0,
                                             procID: nil, box: .passRetained(box), gain: 1, muted: false)
        defer { session.box.release() }
        session.outputUID = "desk"
        AppAudioEngine.publishDeviceGain(0, uid: "desk", sessions: [12: session], snapshot: &snapshot, gate: &gate)
        XCTAssertEqual(box.deviceGain, 0)
        XCTAssertEqual(snapshot.softwareGain(uid: "desk"), 0, "A capture completing now reads this snapshot")
        XCTAssertEqual(snapshot.softwareGain(uid: "other"), 0.4)
        _ = gate.finishBackground()
        if gate.disposition(sequence: pending, current: true) == .apply {
            box.deviceGain = earlier.softwareGain(uid: "desk")
        }
        XCTAssertEqual(box.deviceGain, 0, "An older sweep must not turn the output up")
        let fresh = try XCTUnwrap(gate.beginBackground())
        XCTAssertEqual(gate.disposition(sequence: fresh, current: true), .apply)
    }
}
