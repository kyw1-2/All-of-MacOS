import CoreAudio
import CoreGraphics
import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Synthetic HAL observations and an isolated defaults domain. No physical
/// audio device, real monitor, engine, saved app state or system output.
final class AudioOutputSafetyTests: XCTestCase {
    private let speakers = AudioOutputTarget(id: 7, uid: "speakers")!
    private let headphones = AudioOutputTarget(id: 9, uid: "headphones")!

    func testUnknownAndTornObservationsAreNotAnEmptyDefault() {
        XCTAssertNil(AudioOutputOrigin.read(defaultID: { nil }, uid: { _ in "speakers" }))
        XCTAssertNil(AudioOutputOrigin.read(defaultID: { 7 }, uid: { _ in nil }))
        XCTAssertNil(AudioOutputOrigin.read(defaultID: { 7 }, uid: { _ in "" }))
        XCTAssertNil(AudioOutputOrigin.read(defaultID: { 7 }, uid: { _ in AOMApp.tapAggregatePrefix + "private" }))
        XCTAssertEqual(AudioOutputOrigin.read(defaultID: { 0 }, uid: { _ in nil }), .noneSelected)
        var id: AudioDeviceID = 7
        XCTAssertNil(AudioOutputOrigin.read(defaultID: { id }, uid: { _ in id = 9; return "speakers" }))
        XCTAssertEqual(AudioOutputOrigin.read(defaultID: { 7 }, uid: { _ in "speakers" }), .selected(speakers))
    }

    func testRestoreAndSwitchNeverWriteAfterSourceOrTargetChanged() {
        var writes: [AudioDeviceID] = []
        func attempt(_ source: AudioOutputOrigin?, _ targetUID: String?) -> Bool {
            headphones.apply(from: .selected(speakers), current: { source }, lookup: { _ in targetUID },
                             write: { writes.append($0); return true })
        }
        XCTAssertFalse(attempt(nil, headphones.uid))
        XCTAssertFalse(attempt(.noneSelected, headphones.uid))
        XCTAssertFalse(attempt(.selected(AudioOutputTarget(id: 7, uid: "user-selected")!), headphones.uid))
        XCTAssertFalse(attempt(.selected(speakers), "reused-ID"))
        XCTAssertFalse(attempt(.selected(speakers), nil))
        var origin = AudioOutputOrigin.selected(speakers)
        XCTAssertFalse(headphones.apply(from: origin, current: { origin }, lookup: { _ in
            origin = .noneSelected
            return self.headphones.uid
        }, write: { writes.append($0); return true }))
        XCTAssertTrue(writes.isEmpty)
        XCTAssertTrue(attempt(.selected(speakers), headphones.uid))
        XCTAssertEqual(writes, [9])
    }

    func testSameNameDoesNotAuthorizeAnotherDeviceOrAnOldGesture() {
        let a = AudioOutputDevice(id: 7, uid: "speakers", name: "Studio")
        let b = AudioOutputDevice(id: 9, uid: "headphones", name: "Studio")
        XCTAssertNil(AudioOutputSelection.resolve(name: "Studio", uid: nil, devices: [a, b]))
        XCTAssertNil(AudioOutputSelection.resolve(name: "Studio", uid: b.uid, devices: [a]))
        XCTAssertEqual(AudioOutputSelection.resolve(name: "Studio", uid: b.uid, devices: [a, b]), b)
        XCTAssertTrue(speakers.matches(a))
        XCTAssertNotEqual(ContinuousTargetRef.systemVolume(speakers), .systemVolume(headphones))
        XCTAssertFalse(speakers.matches(.init(id: a.id, uid: b.uid, name: a.name)))
        XCTAssertFalse(speakers.matches(.init(id: b.id, uid: a.uid, name: a.name)))
    }

    func testDragReplacesOnlyWaitingAbsoluteValueForIdenticalTarget() {
        var results: [Bool] = []
        var queue = AudioVolumeQueue()
        func push(_ target: AudioOutputTarget, _ change: AudioVolumeRequest.Change) {
            let request = AudioVolumeRequest(target: target, change: change, routeGeneration: 1) { results.append($0) }
            queue.enqueue(request)?(false)
        }
        push(speakers, .set(10))
        XCTAssertEqual(queue.beginNext()?.request.change, .set(10))
        push(speakers, .set(20))
        push(speakers, .set(30))
        push(AudioOutputTarget(id: speakers.id, uid: "reused")!, .set(40))
        push(speakers, .toggleMute)
        push(speakers, .set(50))
        push(speakers, .step(-5))
        push(speakers, .set(60))
        XCTAssertEqual(results, [false])
        XCTAssertEqual(queue.waiting.map(\.change), [.set(30), .set(40), .toggleMute, .set(50), .step(-5), .set(60)])
    }

    func testExplicitUnmuteUsesEstablishedDefaultsOnlyForMissingHistory() {
        XCTAssertEqual(AudioNativeVolumeChange.unmutePercent(nil, fallback: .output), 50)
        XCTAssertEqual(AudioNativeVolumeChange.unmutePercent(nil, fallback: .input), 80)
        for value: Any in [-1.0, 0, 1.1, Double.infinity, Double.nan, true, "0.8"] {
            XCTAssertNil(AudioNativeVolumeChange.unmutePercent(value, fallback: .output))
        }
        XCTAssertEqual(AudioNativeVolumeChange.unmutePercent(0.002, fallback: .input), 0.2)
        XCTAssertEqual(AudioNativeVolumeChange.unmutePercent(0.25, fallback: .output), 25)
    }

    func testRestoreTrackingEndsAtOriginAndNeverSurvivesOptOut() throws {
        let domain = "AOM.RouteTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        func switchTo(_ previous: String?, _ next: String) {
            AudioOutputRestore.record(previousUID: previous, appliedUID: next, defaults: defaults)
        }
        let previousKey = "aom.audio.previousOutputUID"
        let enabledKey = "aom.audio.restoreOutputOnExit"
        let appliedKey = "aom.audio.appliedOutputUID"
        switchTo("A", "B")
        XCTAssertNil(defaults.string(forKey: appliedKey))
        defaults.set(true, forKey: enabledKey)
        switchTo("A", "B")
        switchTo("B", "C")
        XCTAssertEqual(defaults.string(forKey: previousKey), "A")
        XCTAssertEqual(defaults.string(forKey: appliedKey), "C")
        switchTo("C", "A")
        XCTAssertNil(defaults.string(forKey: appliedKey))
        switchTo("A", "B")
        switchTo("manual", "C")
        XCTAssertEqual(defaults.string(forKey: previousKey), "manual")
        defaults.set(false, forKey: enabledKey)
        switchTo("C", "D")
        XCTAssertNil(defaults.string(forKey: previousKey))
        XCTAssertNil(defaults.string(forKey: appliedKey))
        defaults.set(true, forKey: enabledKey)
        switchTo(nil, "B")
        XCTAssertNil(defaults.string(forKey: appliedKey))
    }

    func testMonitorNeedsAnUnambiguousMatchEvenWhenThereIsOnlyOneDisplay() {
        let a = DisplayTarget(id: "UUID-A", displayID: 1, name: "Studio", isBuiltIn: false)
        let b = DisplayTarget(id: "UUID-B", displayID: 2, name: "Studio", isBuiltIn: false)
        XCTAssertNil(DisplayMediaKeys.monitor(for: "HDMI", name: "Receiver", displays: [a]))
        XCTAssertNil(DisplayMediaKeys.monitor(for: "HDMI", name: "Studio", displays: [a, b]))
        XCTAssertEqual(DisplayMediaKeys.monitor(for: "HDMI:UUID-B", name: "Studio", displays: [a, b]), b)
        XCTAssertEqual(DisplayMediaKeys.monitor(for: "HDMI", name: "studio", displays: [a]), a)
    }

    private final class ReadOnlyBus: MonitorBus {
        func ports(for ids: [CGDirectDisplayID]) -> [CGDirectDisplayID: CFTypeRef] { [1: NSNumber(value: 1)] }
        func probe(_ feature: MonitorVCP, on port: CFTypeRef) -> MonitorVCP.Reading? {
            feature == .volume ? .init(current: 25, maximum: 100) : nil
        }
        func send(_ packet: [UInt8], to port: CFTypeRef) -> Bool {
            XCTFail("A stale route must be cancelled before touching the bus")
            return false
        }
    }

    func testMonitorRevalidatesAfterDebounceWithoutHoldingItsLock() {
        let controls = MonitorControls(bus: ReadOnlyBus())
        let ready = expectation(description: "Fake display")
        controls.reset(displays: [1]) { ready.fulfill() }
        wait(for: [ready], timeout: 3)
        controls.bindOutput(device: 7, uid: "old", display: 1)
        XCTAssertNil(controls.outputLevel(device: 7, uid: "reused"))
        for before in [false, true] {
            let cancelled = expectation(description: "No DDC write")
            XCTAssertTrue(controls.request(1, .volume, 0.9, verifyOutput: {
                XCTAssertFalse(Thread.isMainThread)
                let pending = controls.outputLevel(device: 7, uid: "old", softwareGain: 0.5)
                XCTAssertEqual(pending, Float(0.9), "Never apply software attenuation twice")
                if before {
                    controls.bindOutput(device: 7, uid: "new", display: 1)
                    controls.bindOutput(device: 7, uid: "old", display: 1)
                }
                return before
            }) { result in
                XCTAssertEqual(result, .cancelled)
                cancelled.fulfill()
            })
            wait(for: [cancelled], timeout: 3)
            XCTAssertEqual(controls.outputLevel(device: 7, uid: "old"), 0.25)
            XCTAssertEqual(controls.outputLevel(device: 7, uid: "old", softwareGain: 0.5), 0.125)
        }
    }
}
