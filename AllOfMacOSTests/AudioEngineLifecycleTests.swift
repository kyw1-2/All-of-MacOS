import CoreAudio
import XCTest
@testable import AllOfMacOS

/// Deterministic control-plane races. No live HAL, devices or preferences.
final class AudioEngineLifecycleTests: XCTestCase {
    func testSleepAndWakeSettleBlockCallbacksBeforeFreshSweep() throws {
        var gate = AudioControlSyncGate()
        let beforeSleep = try XCTUnwrap(gate.beginBackground())
        XCTAssertNil(gate.beginBackground())
        gate.suspend()
        XCTAssertNil(gate.beginBackground())
        XCTAssertFalse(gate.dirty)
        gate.suspend() // second wake extends the settling window
        XCTAssertNil(gate.beginBackground())
        gate.resume()
        XCTAssertNil(gate.beginBackground(), "old gather still owns its slot")
        XCTAssertTrue(gate.finishBackground())
        XCTAssertEqual(gate.disposition(sequence: beforeSleep, current: true), .discard)
        let fresh = try XCTUnwrap(gate.beginBackground())
        XCTAssertFalse(gate.finishBackground())
        XCTAssertEqual(gate.disposition(sequence: fresh, current: true), .apply)
    }

    func testQuickReenableRejectsOldSweepAndDisabledPlaybackRefresh() throws {
        var gate = AudioControlSyncGate()
        let running = try XCTUnwrap(gate.beginBackground())
        gate.invalidate()
        let disabled = gate.beginInline()
        gate.invalidate()
        XCTAssertEqual(gate.disposition(sequence: disabled, current: true), .discard)
        XCTAssertFalse(gate.finishBackground())
        XCTAssertEqual(gate.disposition(sequence: running, current: true), .discard)
        let current = gate.beginInline()
        XCTAssertEqual(gate.disposition(sequence: current, current: true), .apply)
    }

    func testBadReadGetsOneRetryNotAnUnboundedLoop() {
        var gate = AudioControlSyncGate()
        func next(_ current: Bool) -> AudioControlSyncGate.Disposition {
            let sequence = gate.beginInline()
            return gate.disposition(sequence: sequence, current: current)
        }
        XCTAssertEqual(next(false), .retry)
        XCTAssertEqual(next(false), .discard)
        XCTAssertEqual(next(false), .discard)
        XCTAssertEqual(next(true), .apply)
        XCTAssertEqual(next(false), .retry)
    }

    func testRouteMustMatchBothEndsAndTheGatheredDeviceList() {
        var snapshot = AudioControlSnapshot()
        XCTAssertTrue(snapshot.matchesDefaultOutput(id: nil, uid: nil))
        snapshot.defaultOutputID = 70
        snapshot.defaultOutputUID = "headphones"
        snapshot.devices = [AudioOutputDevice(id: 70, uid: "headphones", name: "A")]
        snapshot.defaultOutputTransport = kAudioDeviceTransportTypeBuiltIn
        XCTAssertFalse(snapshot.matchesDefaultOutput(id: 70, uid: "headphones"))
        snapshot.transport[70] = kAudioDeviceTransportTypeAirPlay
        XCTAssertFalse(snapshot.matchesDefaultOutput(id: 70, uid: "headphones"))
        snapshot.transport[70] = kAudioDeviceTransportTypeBuiltIn
        XCTAssertTrue(snapshot.matchesDefaultOutput(id: 70, uid: "headphones"))
        XCTAssertFalse(snapshot.matchesDefaultOutput(id: 71, uid: "headphones"))
        XCTAssertFalse(snapshot.matchesDefaultOutput(id: 70, uid: "speakers"))
        snapshot.devices = [AudioOutputDevice(id: 70, uid: "speakers", name: "A")]
        XCTAssertFalse(snapshot.matchesDefaultOutput(id: 70, uid: "headphones"))
        snapshot.defaultOutputUID = nil
        XCTAssertFalse(snapshot.matchesDefaultOutput(id: 70, uid: nil))
    }

    func testRendererCannotOpenUnknownReusedOrWrongTransport() {
        let output = AudioOutputDevice(id: 70, uid: "device", name: "Output")
        func canStart(_ airPlay: Bool, _ type: UInt32, uid: String? = "device") -> Bool {
            output.canStart(isAirPlay: airPlay, lookup: { _ in uid }, transport: { _ in type })
        }
        XCTAssertFalse(canStart(false, 0))
        XCTAssertFalse(canStart(false, kAudioDeviceTransportTypeAirPlay))
        XCTAssertFalse(canStart(true, kAudioDeviceTransportTypeBuiltIn))
        XCTAssertFalse(canStart(true, kAudioDeviceTransportTypeAirPlay, uid: "reused"))
        XCTAssertFalse(canStart(false, kAudioDeviceTransportTypeBuiltIn, uid: nil))
        XCTAssertTrue(canStart(true, kAudioDeviceTransportTypeAirPlay))
        XCTAssertTrue(canStart(false, kAudioDeviceTransportTypeBuiltIn))
    }

    func testMissingProcessListOrChangedGenerationDoesNotClearFailures() {
        var snapshot = AudioControlSnapshot()
        snapshot.swept = true
        snapshot.identityGeneration = 4
        snapshot.verifiedDeviceGeneration = 9
        XCTAssertFalse(snapshot.isCurrent(identity: 4, devices: 9))
        snapshot.processObjects = []
        XCTAssertTrue(snapshot.isCurrent(identity: 4, devices: 9))
        XCTAssertFalse(snapshot.isCurrent(identity: 5, devices: 9))
        XCTAssertFalse(snapshot.isCurrent(identity: 4, devices: 10))
        snapshot.verifiedDeviceGeneration = nil
        XCTAssertFalse(snapshot.isCurrent(identity: 4, devices: 9))
    }

    @available(macOS 14.2, *)
    func testProcessReadRejectsMalformedSizesAndHonorsShrink() {
        let bytes = UInt32(MemoryLayout<AudioObjectID>.stride)
        let empty = AppAudioEngine.readProcessObjectList(byteCount: 0) { _, _ in XCTFail(); return false }
        XCTAssertEqual(empty, [])
        XCTAssertNil(AppAudioEngine.readProcessObjectList(byteCount: bytes + 1) { _, _ in XCTFail(); return true })
        XCTAssertNil(AppAudioEngine.readProcessObjectList(byteCount: bytes) { _, _ in false })
        XCTAssertNil(AppAudioEngine.readProcessObjectList(byteCount: bytes) { _, size in size -= 1; return true })
        XCTAssertNil(AppAudioEngine.readProcessObjectList(byteCount: bytes) { _, size in size += bytes; return true })
        let shrank = AppAudioEngine.readProcessObjectList(byteCount: 3 * bytes) { storage, size in
            storage.storeBytes(of: AudioObjectID(41), as: AudioObjectID.self)
            size = bytes
            return true
        }
        XCTAssertEqual(shrank, [41])
    }

    func testUnmuteReleasesMuteOnlyTapIfReceiverIsStillDown() {
        func action(muted: Bool, ready: Bool) -> AirPlayDirectPolicy.Decision {
            AirPlayDirectPolicy.decide(session: .muteOnly, wantsDirect: true, sameDevice: true,
                                      playing: true, muted: muted, hasProcessObjects: true, idleSeconds: 0,
                                      receiverReady: ready)
        }
        XCTAssertEqual(action(muted: false, ready: false), .releaseAndWait)
        XCTAssertEqual(action(muted: false, ready: true), .upgrade)
        XCTAssertEqual(action(muted: true, ready: false), .keep)
    }

    func testOldCallbackCannotConsumeReplacementForSameReceiver() throws {
        var queue = AirPlayRecoveryTickets()
        let old = try XCTUnwrap(queue.reserve(uid: "A", pid: 1, bundleID: "player", hasBudget: true))
        queue.cancelAll()
        let new = try XCTUnwrap(queue.reserve(uid: "A", pid: 1, bundleID: "player", hasBudget: true))
        XCTAssertNil(queue.take(uid: "A", ticket: old))
        XCTAssertTrue(queue.contains(uid: "A", pid: 1, bundleID: "player"))
        XCTAssertEqual(queue.take(uid: "A", ticket: new), [1: "player"])
        XCTAssertNil(queue.take(uid: "A", ticket: new))
    }

    func testOnlyFailedAppsJoinRecoveryAndManualRetryCancelsOnlyThatApp() throws {
        var queue = AirPlayRecoveryTickets()
        let ticket = try XCTUnwrap(queue.reserve(uid: "A", pid: 1, bundleID: "one", hasBudget: true))
        XCTAssertNil(queue.reserve(uid: "A", pid: 2, bundleID: "two", hasBudget: false))
        XCTAssertFalse(queue.contains(uid: "A", pid: 3, bundleID: "healthy"))
        XCTAssertFalse(queue.contains(uid: "A", pid: 1, bundleID: "reused"))
        XCTAssertNil(queue.reserveCrackle(uid: "A"))
        queue.cancel(pid: 1)
        XCTAssertEqual(queue.take(uid: "A", ticket: ticket), [2: "two"])
        XCTAssertNil(queue.reserve(uid: "A", pid: 3, bundleID: "three", hasBudget: false))
        XCTAssertTrue(queue.isEmpty)
    }

    func testCrackleRecoveryIsInvalidatedByStopAndReceiverRetry() throws {
        var queue = AirPlayRecoveryTickets()
        let old = try XCTUnwrap(queue.reserveCrackle(uid: "A"))
        queue.cancelAll()
        let new = try XCTUnwrap(queue.reserveCrackle(uid: "A"))
        XCTAssertFalse(queue.takeCrackle(old))
        XCTAssertTrue(queue.takeCrackle(new))
        let cancelled = try XCTUnwrap(queue.reserveCrackle(uid: "A"))
        queue.cancel(uid: "A")
        XCTAssertFalse(queue.takeCrackle(cancelled))
    }
}
