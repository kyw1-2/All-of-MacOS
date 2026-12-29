import CoreAudio
import XCTest
@testable import AllOfMacOS

/// Deterministic control-plane races. No live HAL, devices or preferences.
final class AudioEngineLifecycleTests: XCTestCase {
    func testFailedOutputDoesNotBlockAnotherAlreadyConnectedDefault() {
        var snapshot = AudioControlSnapshot()
        snapshot.devices = [AudioOutputDevice(id: 1, uid: "pod", name: "HomePod"),
                            AudioOutputDevice(id: 2, uid: "wired", name: "Headphones")]
        let app = "test.audio.\(UUID().uuidString)"
        snapshot.defaultOutputUID = "pod"
        let failure = AudioAttachFailure(ids: [8, 7], outputUID: snapshot.targetOutputUID(for: app))
        XCTAssertTrue(failure.blocks(ids: [7, 8], outputUID: snapshot.targetOutputUID(for: app)))
        XCTAssertFalse(failure.blocks(ids: [7], outputUID: "pod"))
        snapshot.defaultOutputUID = nil
        XCTAssertTrue(failure.blocks(ids: [7, 8], outputUID: snapshot.targetOutputUID(for: app)))
        snapshot.defaultOutputUID = "wired"
        XCTAssertFalse(failure.blocks(ids: [7, 8], outputUID: snapshot.targetOutputUID(for: app)))
        XCTAssertTrue(failure.blocks(ids: [7, 8], outputUID: "pod"), "an explicit route hasn't changed")
    }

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
        XCTAssertTrue(snapshot.matchesDefaultOutput(id: 70, uid: "headphones"), "missing transport is not a mismatch")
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

    func testUnknownVirtualDefaultKeepsVerifiedSweepAndIndependentRoute() throws {
        let virtual = AudioOutputDevice(id: 70, uid: "virtual", name: "Virtual device")
        let speakers = AudioOutputDevice(id: 71, uid: "local", name: "Speakers")
        let origin = AudioOutputOrigin.selected(try XCTUnwrap(AudioOutputTarget(id: virtual.id, uid: virtual.uid)))
        var snapshot = AudioControlSnapshot()
        snapshot.swept = true
        snapshot.identityGeneration = 4
        snapshot.processObjects = []
        snapshot.defaultOutputID = virtual.id
        snapshot.defaultOutputUID = virtual.uid
        snapshot.defaultOutputTransport = kAudioDeviceTransportTypeUnknown
        snapshot.devices = [virtual, speakers]
        snapshot.transport = [virtual.id: kAudioDeviceTransportTypeUnknown, speakers.id: kAudioDeviceTransportTypeBuiltIn]

        snapshot.verifyDefaultOutput(start: origin, end: origin, generation: 9, currentGeneration: 9)
        XCTAssertTrue(snapshot.isCurrent(identity: 4, devices: 9))
        XCTAssertNil(snapshot.knownDefaultTransport)
        XCTAssertNil(snapshot.knownTransport(of: virtual))
        XCTAssertFalse(virtual.canStart(isAirPlay: false, lookup: { _ in virtual.uid },
                                       transport: { _ in kAudioDeviceTransportTypeUnknown }))
        let explicit = try XCTUnwrap(snapshot.device(uid: speakers.uid))
        XCTAssertEqual(snapshot.knownTransport(of: explicit), kAudioDeviceTransportTypeBuiltIn)
        XCTAssertTrue(explicit.canStart(isAirPlay: false, lookup: { _ in speakers.uid },
                                      transport: { _ in kAudioDeviceTransportTypeBuiltIn }))

        snapshot.defaultOutputTransport = kAudioDeviceTransportTypeVirtual
        snapshot.transport[virtual.id] = kAudioDeviceTransportTypeAirPlay
        snapshot.verifyDefaultOutput(start: origin, end: origin, generation: 9, currentGeneration: 9)
        XCTAssertFalse(snapshot.isCurrent(identity: 4, devices: 9), "two conflicting known types cannot reuse verification")
    }

    func testMixedKnownAndUnknownDefaultTransportPreservesKnownAirPlayPolicy() {
        let receiver = AudioOutputDevice(id: 70, uid: "receiver", name: "Remote")
        var snapshot = AudioControlSnapshot()
        snapshot.defaultOutputID = receiver.id
        snapshot.defaultOutputUID = receiver.uid
        snapshot.devices = [receiver]
        snapshot.transport[receiver.id] = kAudioDeviceTransportTypeAirPlay
        snapshot.defaultOutputTransport = nil
        XCTAssertTrue(snapshot.matchesDefaultOutput(id: receiver.id, uid: receiver.uid))
        XCTAssertEqual(snapshot.knownDefaultTransport, kAudioDeviceTransportTypeAirPlay)
        XCTAssertTrue(snapshot.isAirPlay(receiver))

        snapshot.defaultOutputTransport = kAudioDeviceTransportTypeAirPlay
        snapshot.transport[receiver.id] = kAudioDeviceTransportTypeUnknown
        XCTAssertTrue(snapshot.matchesDefaultOutput(id: receiver.id, uid: receiver.uid))
        XCTAssertEqual(snapshot.knownDefaultTransport, kAudioDeviceTransportTypeAirPlay)
        XCTAssertNil(snapshot.knownTransport(of: receiver), "default policy is not per-route graph-start evidence")
    }

    func testUnknownTransportNeverRepairsStaleUIDObjectIDOrGeneration() throws {
        func selected(_ id: AudioDeviceID, _ uid: String) throws -> AudioOutputOrigin {
            .selected(try XCTUnwrap(AudioOutputTarget(id: id, uid: uid)))
        }
        let start = try selected(70, "device")
        let different: [AudioOutputOrigin?] = [try selected(70, "reused"), try selected(71, "device"), .noneSelected, nil]
        var snapshot = AudioControlSnapshot()
        snapshot.swept = true
        snapshot.processObjects = []
        snapshot.defaultOutputID = 70
        snapshot.defaultOutputUID = "device"
        snapshot.devices = [AudioOutputDevice(id: 70, uid: "device", name: "Output")]
        snapshot.verifyDefaultOutput(start: start, end: start, generation: 10, currentGeneration: 10)
        XCTAssertTrue(snapshot.isCurrent(identity: 0, devices: 10))
        XCTAssertFalse(snapshot.isCurrent(identity: 0, devices: 11))
        for end in different {
            snapshot.verifyDefaultOutput(start: start, end: end, generation: 10, currentGeneration: 10)
            XCTAssertNil(snapshot.verifiedDeviceGeneration)
        }
        snapshot.verifyDefaultOutput(start: start, end: start, generation: 10, currentGeneration: 11)
        XCTAssertNil(snapshot.verifiedDeviceGeneration)
        snapshot.devices = [AudioOutputDevice(id: 70, uid: "reused", name: "Output")]
        snapshot.verifyDefaultOutput(start: start, end: start, generation: 10, currentGeneration: 10)
        XCTAssertNil(snapshot.verifiedDeviceGeneration)
    }

    func testConfirmedNoneSelectedIsNotFailedDefaultRead() {
        var snapshot = AudioControlSnapshot()
        snapshot.swept = true
        snapshot.processObjects = []
        snapshot.verifyDefaultOutput(start: .noneSelected, end: .noneSelected, generation: 2, currentGeneration: 2)
        XCTAssertTrue(snapshot.isCurrent(identity: 0, devices: 2))
        snapshot.verifyDefaultOutput(start: nil, end: .noneSelected, generation: 2, currentGeneration: 2)
        XCTAssertFalse(snapshot.isCurrent(identity: 0, devices: 2))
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

    /// 9.2: a process object is asked for its PID once, for as long as it is listed.
    @available(macOS 14.2, *)
    func testAProcessObjectIsAskedOnceForItsPID() {
        var asked: [AudioObjectID] = []
        func pids(_ objects: [AudioObjectID]) -> [AudioObjectID: pid_t] {
            AppAudioEngine.processIDs(of: objects) { asked.append($0); return $0 == 903 ? nil : pid_t($0 + 1) }
        }
        XCTAssertEqual(pids([901, 902, 903]), [901: 902, 902: 903])
        XCTAssertEqual(pids([901, 902, 903]), [901: 902, 902: 903])
        XCTAssertEqual(asked, [901, 902, 903, 903], "one that didn't answer is asked again")
        XCTAssertEqual(pids([902]), [902: 903])
        XCTAssertEqual(pids([901, 902]), [901: 902, 902: 903])
        XCTAssertEqual(asked.last, 901, "it left the list and came back")
        _ = pids([])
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
