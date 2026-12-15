import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Pure snapshots only. No HAL access, default-device changes or live mixer.
final class AudioRouteAndVolumeTests: XCTestCase {
    func testEveryStoredTickStepsInBothDirectionsIncludingUnity() {
        let ticks = Array(0...100) + Array(stride(from: 105, through: 400, by: 5))
        for i in ticks.indices {
            let input = AOMVolumeScale.stored(Double(ticks[i]) / 100)
            for up in [false, true] {
                let next = AOMVolumeScale.stepped(input, up: up)
                let saved = AOMVolumeScale.stored(next)
                let target = ticks[min(ticks.count - 1, max(0, i + (up ? 1 : -1)))]
                XCTAssertEqual(Int((saved * 100).rounded()), target, "From \(ticks[i])%, up: \(up)")
            }
        }
        XCTAssertEqual(AOMVolumeScale.stepped(Double(Float(1).nextDown), up: true), 1.05)
        XCTAssertEqual(AOMVolumeScale.stepped(Double(Float(1).nextUp), up: false), 0.99)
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
        XCTAssertEqual(AudioRouteState.system(uid: "B", issue: false, switching: false, apps: apps), .applied)
        XCTAssertEqual(AudioRouteState.system(uid: "B", issue: false, switching: true, apps: apps), .connecting)
        XCTAssertEqual(AudioRouteState.system(uid: nil, issue: false, switching: false, apps: []), .reconnecting)
    }
}
