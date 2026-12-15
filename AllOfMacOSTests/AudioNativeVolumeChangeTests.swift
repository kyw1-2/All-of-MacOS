import XCTest
@testable import AllOfMacOS

/// The production transaction with an isolated fake HAL. No device writes,
/// audio threads, UserDefaults or real scheduler.
final class AudioNativeVolumeChangeTests: XCTestCase {
    private final class Device {
        var level: Float = 0.4
        var mute: AudioNativeVolumeChange.Mute? = .muted
        var current = true
        var applyLevelImmediately = true
        var levelAllowed = true
        var levelResetOnUnmute: Float?
        var writes: [String] = []
        var pending: [() -> Void] = []
        var outcomes: [AudioNativeVolumeChange.Outcome] = []

        func apply(_ requested: Float, attempts: Int = 2) {
            let io = AudioNativeVolumeChange.IO(isCurrent: { self.current }, level: { self.level }, mute: { self.mute },
                writeLevel: { value in
                    self.writes.append("scalar")
                    if self.applyLevelImmediately && self.levelAllowed { self.level = value }
                    return self.levelAllowed
                }, writeMute: { muted in
                    self.writes.append(muted ? "mute" : "unmute")
                    self.mute = muted ? .muted : .unmuted
                    if !muted, let reset = self.levelResetOnUnmute { self.level = reset }
                    return true
                })
            AudioNativeVolumeChange.apply(initial: level, requested: requested, io: io, attempts: attempts,
                                          wait: { self.pending.append($0) }, completion: { self.outcomes.append($0) })
        }

        func nextRead() { pending.removeFirst()() }
    }

    func testIncreaseWaitsForScalarBeforeUnmuteThenConfirmsBoth() {
        let device = Device()
        device.applyLevelImmediately = false
        device.apply(0.5)
        XCTAssertEqual(device.writes, ["scalar"])
        XCTAssertEqual(device.mute, .muted)
        XCTAssertTrue(device.outcomes.isEmpty)

        device.level = 0.5
        device.nextRead()
        XCTAssertEqual(device.writes, ["scalar", "unmute"])
        XCTAssertEqual(device.outcomes, [.applied(0.5)])
    }

    func testRouteGenerationChangingWhileWaitingNeverUnmutesEitherRoute() {
        let device = Device()
        device.applyLevelImmediately = false
        device.apply(0.5)
        device.level = 0.5
        device.current = false
        device.nextRead()
        XCTAssertEqual(device.writes, ["scalar"])
        XCTAssertEqual(device.outcomes, [.routeChanged])
    }

    func testLoweringEqualInvalidAndRefusedWritesNeverUnmute() {
        for target: Float in [0.3, 0.4] {
            let device = Device()
            device.apply(target)
            XCTAssertEqual(device.writes, target == 0.4 ? [] : ["scalar"])
            XCTAssertEqual(device.mute, .muted)
        }
        for target: Float in [-1, 1.2, .nan, .infinity] {
            let device = Device()
            device.apply(target)
            XCTAssertTrue(device.writes.isEmpty)
            XCTAssertEqual(device.outcomes, [.unreadable])
        }
        let refused = Device()
        refused.levelAllowed = false
        refused.apply(0.5)
        XCTAssertEqual(refused.writes, ["scalar"])
        XCTAssertEqual(refused.outcomes, [.refused])
    }

    func testUnmuteThatResetsScalarRestoresMuteAndDoesNotReportSuccess() {
        let device = Device()
        device.levelResetOnUnmute = 1
        device.apply(0.5)
        XCTAssertEqual(device.writes, ["scalar", "unmute", "mute"])
        XCTAssertEqual(device.mute, .muted)
        XCTAssertEqual(device.outcomes, [.notConfirmed])
    }

    func testAReadWithinToleranceButNotAnActualIncreaseCannotUnmute() {
        let device = Device()
        device.applyLevelImmediately = false
        device.apply(0.4005)
        device.nextRead()
        device.nextRead()
        XCTAssertEqual(device.writes, ["scalar"])
        XCTAssertEqual(device.outcomes, [.notConfirmed])
    }
    func testQueuedContinuousWriteCannotEnterWhileDiscreteVolumeAwaitsConfirmation() throws {
        let route = try XCTUnwrap(AudioOutputTarget(id: 7, uid: "speakers"))
        var queue = AudioVolumeQueue()
        let discrete = AudioVolumeRequest(target: route, change: .step(5), routeGeneration: 8, completion: { _ in })
        let continuous = AudioVolumeRequest(target: route, change: .set(80), routeGeneration: 8,
                                            nativeOnly: true, completion: { _ in })
        XCTAssertNil(queue.enqueue(discrete))
        XCTAssertEqual(queue.beginNext()?.request.id, discrete.id)
        XCTAssertNil(queue.enqueue(continuous))
        XCTAssertNil(queue.beginNext(), "The scalar-readback/unmute window owns the active slot")
        XCTAssertTrue(queue.complete(discrete.id))
        XCTAssertEqual(queue.beginNext()?.request.id, continuous.id)
    }

    func testContinuousInputHoldsOnlyLatestPendingValueUntilHardwareCompletes() throws {
        let route = try XCTUnwrap(AudioOutputTarget(id: 7, uid: "speakers"))
        let target = ContinuousTargetRef.systemVolume(route, generation: 8)
        var jobs: [() -> Void] = []
        var submitted: [Double] = []
        var receipt: ((Bool) -> Void)?
        let sink = ContinuousValueSink(minimumInterval: 0, schedule: { _, job in jobs.append(job) },
                                       device: { _ in 7 }, apply: { _, value, done in
            submitted.append(value)
            receipt = done
        })
        sink.submit(0.25, to: target)
        jobs.removeFirst()()
        sink.submit(0.35, to: target)
        sink.submit(0.45, to: target)
        XCTAssertEqual(submitted, [0.25])
        XCTAssertTrue(jobs.isEmpty, "Don't submit more writes while the service verifies")
        receipt?(true)
        jobs.removeFirst()()
        jobs.removeFirst()()
        XCTAssertEqual(submitted, [0.25, 0.45])
    }

}
