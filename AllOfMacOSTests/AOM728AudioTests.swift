import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.28: the audio review's fixes (docs/design-7.28.md § 5).
final class AOM728AudioTests: XCTestCase {
    func testFlatCountersKeepTheirSemantics() {
        let counter = AudioAtomicCounter(5)
        XCTAssertEqual(counter.load(), 5)
        XCTAssertEqual(counter.add(), 6)
        XCTAssertEqual(counter.add(4), 10)
        counter.raise(to: 3)
        XCTAssertEqual(counter.load(), 10, "raise never lowers")
        counter.raise(to: 42)
        XCTAssertEqual(counter.load(), 42)
        XCTAssertFalse(counter.compareExchange(expected: 1, desired: 2))
        XCTAssertTrue(counter.compareExchange(expected: 42, desired: 7))
        XCTAssertEqual(counter.take(), 7)
        XCTAssertEqual(counter.load(), 0)
        counter.store(UInt64.max)
        XCTAssertEqual(counter.add(1), 0, "wraps like the old counters")
    }

    func testCounterWordsComeBackToTheArena() {
        let before = AudioCounterArena.shared.usage.live
        var counters: [AudioAtomicCounter] = (0..<5000).map { AudioAtomicCounter(UInt64($0)) }
        XCTAssertEqual(AudioCounterArena.shared.usage.live, before + 5000)
        XCTAssertEqual(counters[4999].load(), 4999, "words don't overlap")
        XCTAssertGreaterThanOrEqual(AudioCounterArena.shared.usage.pages, 3, "16 KB pages of 2,048 words")
        counters.removeAll()
        XCTAssertEqual(AudioCounterArena.shared.usage.live, before)
        XCTAssertEqual(AudioAtomicCounter().load(), 0, "a reused word starts from its initial value")
    }

    func testCountersWorkFromManyThreads() {
        let counter = AudioAtomicCounter()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in for _ in 0..<10_000 { counter.add() } }
        XCTAssertEqual(counter.load(), 80_000)
    }

    func testEventRingInOneBlockReadsBackAndCountsLosses() {
        let ring = AudioEventRing(capacity: 4)
        var cursor: UInt64 = 0
        for value in 1...6 { ring.push(.cycleGap, value: UInt64(value), extra: UInt64(value * 10), host: UInt64(value)) }
        XCTAssertEqual(ring.count, 6)
        let (records, lost) = ring.read(from: &cursor)
        XCTAssertEqual(lost, 2, "two were overwritten before they were read")
        XCTAssertEqual(records.map(\.value), [3, 4, 5, 6])
        XCTAssertEqual(records.first?.extra, 30)
        XCTAssertEqual(records.first?.kind, AudioEventKind.cycleGap.rawValue)
        XCTAssertEqual(cursor, 6)
        XCTAssertTrue(ring.read(from: &cursor).records.isEmpty)
    }

    func testGapFadeHoldsForTheDelayLinesThenRisesOnAnSCurve() {
        var fade = AudioDirectFade(sampleRate: 48_000)
        for _ in 0..<300 { _ = fade.nextGain() }
        XCTAssertTrue(fade.isSteady)
        fade.restart(holdFrames: 96)
        XCTAssertFalse(fade.isSteady)
        var gains: [Float] = []
        for _ in 0..<(96 + 240) { gains.append(fade.nextGain()) }
        XCTAssertEqual(gains.prefix(96).max(), 0, "the limiter's 96 frames of pre-gap audio stay silent")
        XCTAssertGreaterThan(gains[96], 0)
        XCTAssertLessThan(gains[96], 0.001, "an S-curve starts flat")
        XCTAssertEqual(gains[96 + 119], 0.5, accuracy: 1e-6)
        XCTAssertEqual(gains.last, 1)
        XCTAssertTrue(fade.isSteady)
        XCTAssertEqual(AudioDirectFade.smoothstep(0), 0)
        XCTAssertEqual(AudioDirectFade.smoothstep(1), 1)
        XCTAssertEqual(AudioDirectFade.smoothstep(2), 1)
        // A stop ends any hold: the fade-out starts at once.
        var stopping = AudioDirectFade(sampleRate: 48_000)
        for _ in 0..<300 { _ = stopping.nextGain() }
        stopping.restart(holdFrames: 500)
        stopping.stop()
        XCTAssertEqual(stopping.hold, 0)
    }

    @available(macOS 14.2, *)
    func testDirectNativeWhenTheChainChangesNothing() {
        XCTAssertFalse(AppAudioEngine.directChainChanges(appSpecific: false, masterEQ: false, deviceEQ: false))
        XCTAssertTrue(AppAudioEngine.directChainChanges(appSpecific: true, masterEQ: false, deviceEQ: false))
        XCTAssertTrue(AppAudioEngine.directChainChanges(appSpecific: false, masterEQ: true, deviceEQ: false))
        XCTAssertTrue(AppAudioEngine.directChainChanges(appSpecific: false, masterEQ: false, deviceEQ: true))
    }

    func testDSPBuffersWireAndUnwire() {
        let wiredBefore = AudioRealtimeMemory.wiredBytes
        do {
            let limiter = AudioLookaheadLimiter(sampleRate: 48_000, ceiling: 0.89, truePeak: true, releaseSeconds: 0.05)
            let mixer = MixerBox(gain: 1, muted: false, sampleRate: 48_000)
            limiter.wireBuffers(); limiter.wireBuffers()
            mixer.wireBuffers(); mixer.wireBuffers()
            // Processing still works with wired buffers.
            let left = UnsafeMutablePointer<Float>.allocate(capacity: 128), right = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            defer { left.deallocate(); right.deallocate() }
            left.initialize(repeating: 2, count: 128); right.initialize(repeating: -2, count: 128)
            limiter.process(left: left, right: right, frames: 128)
            XCTAssertTrue((0..<128).allSatisfy { left[$0].isFinite && abs(left[$0]) <= 1 })
            mixer.publishPeak(0.25)
            XCTAssertEqual(mixer.peakLevel, 0.25, "the peak needs no lock")
        }
        XCTAssertEqual(AudioRealtimeMemory.wiredBytes, wiredBefore, "everything wired was unwired")
    }

    func testNapGuardIsHeldOnlyBetweenAcquireAndRelease() {
        var begun = 0, ended = 0
        let guardian = AirPlayNapGuard(reason: "test", begin: { _ in begun += 1; return NSObject() }, end: { _ in ended += 1 })
        guardian.acquire(); guardian.acquire()
        XCTAssertTrue(guardian.isHeld)
        XCTAssertEqual(begun, 1)
        guardian.release(); guardian.release()
        XCTAssertFalse(guardian.isHeld)
        XCTAssertEqual(ended, 1)
    }

    // MARK: 7.28.1 checks

    func testChainLatencyIsZeroUnlessBoostOrOverdriveDelays() {
        let mixer = MixerBox(gain: 1, muted: false, sampleRate: 48_000)
        XCTAssertEqual(mixer.boostLatencyFrames, 0, "Magic Boost off adds no hold")
        XCTAssertEqual(mixer.chainLatencyFrames, 0)
        let overdrive = AudioVolumeOverdrive(sampleRate: 48_000, chunk: MixerBox.chunk)
        XCTAssertEqual(overdrive.latencyFrames, 0, "untouched audio isn't delayed")
        let left = UnsafeMutablePointer<Float>.allocate(capacity: 128), right = UnsafeMutablePointer<Float>.allocate(capacity: 128)
        defer { left.deallocate(); right.deallocate() }
        left.initialize(repeating: 0.1, count: 128); right.initialize(repeating: 0.1, count: 128)
        overdrive.process(left: left, right: right, frames: 128, multiplier: 2)
        XCTAssertGreaterThan(overdrive.latencyFrames, 0, "engaged Overdrive delays by its limiter's lookahead")
    }

    func testEffectsWireWithTheMixerAndUnwireWhenItGoes() {
        let before = AudioRealtimeMemory.wiredBytes
        do {
            let mixer = MixerBox(gain: 1, muted: false, eq: AudioEQ(gains: [3, 0, 0, 0, 0, 0, 0, 0, 0, 0]), sampleRate: 48_000)
            mixer.wireBuffers()
            // A curve set afterwards is wired as it is made.
            mixer.setEffects(app: AudioEQ(gains: [0, 3, 0, 0, 0, 0, 0, 0, 0, 0]), master: AudioEQ(), appBoost: 1)
            XCTAssertGreaterThan(AudioRealtimeMemory.wiredBytes, before)
        }
        XCTAssertEqual(AudioRealtimeMemory.wiredBytes, before)
    }

    func testMicrophonePinRestsAfterThreeRestoresIn20Seconds() {
        var throttle = MicrophonePinThrottle()
        XCTAssertTrue(throttle.allows(now: 0))
        XCTAssertFalse(throttle.record(now: 0))
        XCTAssertFalse(throttle.record(now: 5))
        XCTAssertTrue(throttle.record(now: 10), "the third in 20 s starts a rest")
        XCTAssertFalse(throttle.allows(now: 30))
        XCTAssertTrue(throttle.allows(now: 70))
        var spaced = MicrophonePinThrottle()
        XCTAssertFalse(spaced.record(now: 0))
        XCTAssertFalse(spaced.record(now: 25))
        XCTAssertFalse(spaced.record(now: 50), "restores 25 s apart never rest")
    }
}
