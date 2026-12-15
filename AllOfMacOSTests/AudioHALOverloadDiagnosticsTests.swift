import CoreAudio
import Foundation
import XCTest
@testable import AllOfMacOS

final class AudioHALOverloadDiagnosticsTests: XCTestCase {
    func testUnknownRouteRetainsLastVerifiedBaseline() throws {
        let a = AudioOutputOrigin.selected(try XCTUnwrap(AudioOutputTarget(id: 11, uid: "a")))
        let b = AudioOutputOrigin.selected(try XCTUnwrap(AudioOutputTarget(id: 12, uid: "b")))
        var route = AudioHALOverloadDefaultRoute()
        XCTAssertFalse(route.observe(nil))
        XCTAssertFalse(route.observe(a))
        XCTAssertFalse(route.observe(nil))
        XCTAssertTrue(route.observe(b))
        XCTAssertFalse(route.observe(nil))
        XCTAssertFalse(route.observe(b))
        XCTAssertTrue(route.observe(.noneSelected))
    }

    func testRemovalOnlyAttemptsOriginalObjectOnceAndPreservesStatus() {
        var attempts = 0
        let skipped = AudioHALOverloadRemoval.attempt(holdsOriginalObject: { false }) {
            attempts += 1
            return noErr
        }
        XCTAssertEqual(skipped, .unverifiedObject)
        XCTAssertNil(skipped.code)
        XCTAssertEqual(attempts, 0)
        let cases: [(OSStatus, AudioHALOverloadRemoval)] = [
            (noErr, .removed), (kAudioHardwareBadObjectError, .badObject), (-50, .failed(-50)),
        ]
        for (code, expected) in cases {
            let result = AudioHALOverloadRemoval.attempt(holdsOriginalObject: { true }) {
                attempts += 1
                return code
            }
            XCTAssertEqual(result, expected)
            XCTAssertEqual(result.code, code)
        }
        XCTAssertEqual(attempts, 3)
        let fields = AudioHALOverloadDiagnostics.removalFields(.failed(-50), scope: .physicalDevice, streamSession: nil,
                                                               drainComplete: false, at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(fields["osStatus"] as? OSStatus, -50)
        XCTAssertEqual(fields["status"] as? String, "failed")
        XCTAssertEqual(fields["drainComplete"] as? Bool, false)
        XCTAssertNil(fields["count"])
    }

    func testUnknownAndZeroEvidenceAreDifferent() {
        let empty = AudioHALOverloadContext(ioBufferFrames: 0, trackedAOMTaps: nil,
                                            recentDefaultChangeMS: 5_001, recentWakeMS: nil)
        let knownZero = AudioHALOverloadContext(ioBufferFrames: 128, trackedAOMTaps: 0,
                                                recentDefaultChangeMS: 0, recentWakeMS: 5_000)
        for context in [empty, knownZero] {
            let words = context.words
            XCTAssertEqual(AudioHALOverloadContext(value: words.0, extra: words.1), context)
        }
        XCTAssertNil(empty.ioBufferFrames)
        XCTAssertNil(empty.recentDefaultChangeMS)
        XCTAssertNil(AudioHALOverloadContext.recentAge(now: 10, previous: 11, msPerTick: 1))
        XCTAssertNil(AudioHALOverloadContext.recentAge(now: 10, previous: 0, msPerTick: 1))
        XCTAssertNil(AudioHALOverloadContext.recentAge(now: 5_002, previous: 1, msPerTick: 1))
        XCTAssertEqual(AudioHALOverloadContext.recentAge(now: 5_001, previous: 1, msPerTick: 1), 5_000)
    }

    func testContextUsesCaptureTimeNotDrainTimeAndCountsOverwrittenRecords() {
        let state = AudioHALOverloadState()
        let frames = AudioAtomicCounter(128)
        let capture = AudioHALOverloadCapture(ioFrames: frames, state: state, capacity: 2)
        capture.notice(at: 100)
        state.setTrackedTapCount(0)
        state.noteDefaultChange(at: 101)
        capture.notice(at: 101)
        state.noteWake(at: 102)
        state.setTrackedTapCount(2)
        frames.store(256)
        capture.notice(at: 102)
        capture.disarm()
        capture.notice(at: 103)
        state.setTrackedTapCount(9)
        frames.store(1024)

        let batch = capture.read()
        XCTAssertEqual(capture.count.load(), 3)
        XCTAssertEqual(batch.missing, 1)
        XCTAssertEqual(batch.records.map(\.host), [101, 102])
        XCTAssertEqual(batch.records.map { AudioHALOverloadContext(value: $0.value, extra: $0.extra) }, [
            AudioHALOverloadContext(ioBufferFrames: 128, trackedAOMTaps: 0, recentDefaultChangeMS: 0, recentWakeMS: nil),
            AudioHALOverloadContext(ioBufferFrames: 256, trackedAOMTaps: 2, recentDefaultChangeMS: 0, recentWakeMS: 0)
        ])
        XCTAssertEqual(capture.read().missing, 0)
        XCTAssertTrue(capture.read().records.isEmpty)
    }

    func testConcurrentProducersNeverInventOrDoubleCountSamples() {
        let capture = AudioHALOverloadCapture(state: AudioHALOverloadState(), capacity: 16)
        DispatchQueue.concurrentPerform(iterations: 512) { capture.notice(at: UInt64($0 + 1)) }
        capture.disarm()
        let batch = capture.read()
        XCTAssertEqual(capture.count.load(), 512)
        XCTAssertEqual(UInt64(batch.records.count) + batch.missing, 512)
        XCTAssertEqual(Set(batch.records.map(\.host)).count, batch.records.count)
    }

    func testOnlyExactHALOverloadAddressMatches() {
        let state = AOMTestAddress(kAudioDevicePropertyDeviceIsRunning)
        let overload = AOMTestAddress(kAudioDeviceProcessorOverload)
        let wrongScope = AOMTestAddress(kAudioDeviceProcessorOverload, kAudioObjectPropertyScopeInput)
        XCTAssertFalse(AudioHALOverloadCapture.containsNotice(0, nil))
        [state, wrongScope].withUnsafeBufferPointer {
            XCTAssertFalse(AudioHALOverloadCapture.containsNotice(UInt32($0.count), $0.baseAddress))
        }
        [state, wrongScope, overload].withUnsafeBufferPointer {
            XCTAssertTrue(AudioHALOverloadCapture.containsNotice(UInt32($0.count), $0.baseAddress))
        }
    }

    private func AOMTestAddress(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    func testPhysicalAndAggregateScopesRequireTheirOriginalExactIdentity() throws {
        let physical = AudioHALOverloadSource(objectID: 7, outputID: 7, outputUID: "private-physical", scope: .physicalDevice,
                                              objectUID: "private-physical")
        let aggregate = AudioHALOverloadSource(objectID: 9, outputID: 7, outputUID: "private-physical", scope: .privateAggregate,
                                               objectUID: "private-aggregate")
        var uids: [UInt32: String] = [7: "private-physical", 9: "private-aggregate"]
        let key = try XCTUnwrap(physical.confirmedOutput(uid: { uids[$0] ?? "" }, transport: { _ in kAudioDeviceTransportTypeAirPlay }))
        XCTAssertNotEqual(key, "private-physical")
        XCTAssertEqual(aggregate.confirmedOutput(uid: { uids[$0] ?? "" }, transport: { _ in kAudioDeviceTransportTypeAirPlay }), key)
        XCTAssertNil(aggregate.confirmedOutput(uid: { uids[$0] ?? "" }, transport: { _ in nil }))
        XCTAssertNil(aggregate.confirmedOutput(uid: { uids[$0] ?? "" }, transport: { _ in kAudioDeviceTransportTypeUSB }))
        uids[9] = "recycled"
        XCTAssertNil(aggregate.confirmedOutput(uid: { uids[$0] ?? "" }, transport: { _ in kAudioDeviceTransportTypeAirPlay }))
        uids[7] = nil
        XCTAssertNil(physical.confirmedOutput(uid: { uids[$0] ?? "" }, transport: { _ in kAudioDeviceTransportTypeAirPlay }))
    }

    func testDeviceIdentityChecksBracketTransportWithoutDuplicatePhysicalReads() {
        let physical = AudioHALOverloadSource(objectID: 7, outputID: 7, outputUID: "receiver", scope: .physicalDevice,
                                              objectUID: "receiver")
        let aggregate = AudioHALOverloadSource(objectID: 9, outputID: 7, outputUID: "receiver", scope: .privateAggregate,
                                               objectUID: "aggregate")
        var reads: [String] = []
        var uids: [AudioObjectID: String] = [7: "receiver", 9: "aggregate"]
        func uid(_ id: AudioObjectID) -> String {
            reads.append("uid-\(id)")
            return uids[id] ?? ""
        }

        XCTAssertNotNil(physical.confirmedOutput(uid: uid) { id in
            reads.append("transport-\(id)")
            return kAudioDeviceTransportTypeAirPlay
        })
        XCTAssertEqual(reads, ["uid-7", "transport-7", "uid-7"])

        reads.removeAll()
        XCTAssertNotNil(aggregate.confirmedOutput(uid: uid) { id in
            reads.append("transport-\(id)")
            return kAudioDeviceTransportTypeAirPlay
        })
        XCTAssertEqual(reads, ["uid-9", "uid-7", "transport-7", "uid-9", "uid-7"])

        XCTAssertNil(physical.confirmedOutput(uid: uid) { _ in
            uids[7] = "recycled"
            return kAudioDeviceTransportTypeAirPlay
        })
        uids[7] = "receiver"
        XCTAssertNil(aggregate.confirmedOutput(uid: uid) { _ in
            uids[9] = "recycled"
            return kAudioDeviceTransportTypeAirPlay
        })
    }

    func testLostContextHasCountButNotInventedAttribution() throws {
        let now = Date(timeIntervalSince1970: 1_797_325_277)
        let reading = AudioHALOverloadDiagnostics.Reading(context: nil, count: 18, output: nil,
                                                         scope: .privateAggregate, time: now)
        let eventLog = AudioEventLog()
        eventLog.recordHALOverload(reading)
        let snapshot = eventLog.snapshot()
        XCTAssertEqual(snapshot.sinceReset["events.overload"], 18)
        let event = try XCTUnwrap(snapshot.events.first)
        XCTAssertEqual(event.source, "HAL")
        let fields = try XCTUnwrap(event.json["halOverload"] as? [String: Any])
        XCTAssertEqual(fields["status"] as? String, "lost-context")
        XCTAssertEqual(fields["count"] as? UInt64, 18)
        for key in ["output", "transport", "ioBufferFrames", "trackedAOMTaps", "recentDefaultChangeMS", "recentWakeMS"] {
            XCTAssertTrue(fields[key] is NSNull, "Expected unknown \(key)")
        }
    }
}
