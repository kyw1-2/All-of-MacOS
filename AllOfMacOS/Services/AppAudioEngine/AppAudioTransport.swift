import AOMCore
import AVFoundation
import CoreAudio
import Darwin
import Accelerate

/// Separate tap and output clocks connected by a single-producer/consumer
/// queue. Capture and sample transport never acquire a mutex. DSP rendering is
/// serialized only for the brief interval when two output routes overlap.
final class AppAudioTransport {
    private let renderLock = AudioUnfairLock()
    /// 65 536 frames (1.4 s at 48 kHz): room for the AirPlay trim floor below
    /// (until 3.3.2 32 768, half of it).
    private let capacity = 65536
    /// The consumer's event ring (3.3.3, A03): the queue's trims, underruns
    /// and clears and the output hand-overs. Its producer is whoever holds
    /// `renderLock`, one thread at a time.
    let events = AudioEventRing(capacity: 64)
    private let queue: StereoPCMQueue
    /// 9.3.1: the longest slice the queue renders; more than that was silence
    /// already. It was as long as the queue, 0.5 MB kept for each app.
    private static let scratchFrames = StereoPCMQueue.maximumFrames
    private let scratch: UnsafeMutablePointer<Float>
    /// 3.4.0 (HomePod crackle): capture-thread state that turns a dropout in
    /// the app's own audio into a short dip (see `AudioDropoutSoftener`), its
    /// stereo scratch (wired) and how many it shaped.
    private let softener = AudioDropoutSoftener()
    private var captureTimeline = AudioCaptureTimeline()
    // A separate SPSC ring: the capture and output callbacks run concurrently.
    let captureEvents = AudioEventRing(capacity: 64)
    private let captureGaps = AudioAtomicCounter()
    private let captureGapFrames = AudioAtomicCounter()
    private let captureClockResets = AudioAtomicCounter()
    /// A longer packet goes through in slices (9.3.1: 16 384 until then, 128 KB
    /// wired for each app, on local outputs too, which never use it).
    private static let softenerFrames = 2048
    private let softenerScratch: UnsafeMutablePointer<Float>
    private let softenerScratchWired: Bool
    private let softenedDropouts = AudioAtomicCounter()
    private let captureGeneration = AudioAtomicCounter()
    private var softenerGeneration: UInt64 = 0
    private let rateBits: AudioAtomicCounter
    private let expectsStereo: AudioAtomicCounter
    private let remote: AudioAtomicCounter
    // A packet count is expressed in frames of the capture clock/configuration
    // that produced it. The sole capture producer publishes the matching epoch.
    private let largestPacket = AudioAtomicCounter()
    private let packetGeneration = AudioAtomicCounter()
    private let peakBits = AudioAtomicCounter()
    private let captureTick = AudioAtomicCounter()
    private let renderTick = AudioAtomicCounter()
    private let renderContentions = AudioAtomicCounter()
    private let secondsPerTick: Double
    /// Render-thread only: frames of silence still to run through the app's
    /// DSP after its audio stopped (see `render`).
    private var flushRemaining = 0
    /// Longer than the app chain's delay lines: Magic Boost looks 512 frames
    /// ahead and Volume Overdrive's limiter 64, and an EQ rings down.
    static let flushFrames = 2048

    /// 3.3.3 (A02): one consumer at a time. Every output's render closure
    /// carries a consumer number; only the owner pulls from the queue and
    /// runs the app's DSP. Until 3.3.2 an output move let the old and the new
    /// output both pull during the old one's 5 ms fade: each heard every
    /// other piece of the stream (about 10 ms skipped) through one DSP state
    /// advanced by both. Now the owner renders up to the end of a 5 ms
    /// fade-out and stops pulling; the new consumer then continues with the
    /// next frame of the same stream, fading in. No frame is pulled twice or
    /// skipped, and the DSP state passes from one output to the other. An
    /// owner that has stopped rendering (its device went away) is not waited
    /// for longer than `handoverTimeout`. The two outputs run on different
    /// clocks (AirPlay about 2 s behind a local one), so the hand-over is a
    /// fade-out then a fade-in of one contiguous stream, not an overlap.
    static let handoverFadeFrames = 240
    static let handoverTimeout: TimeInterval = 0.05
    private let owner = AudioAtomicCounter(0)
    private let pending = AudioAtomicCounter(0)
    private let consumers = AudioAtomicCounter(0)
    private let ownerRenderTick = AudioAtomicCounter()
    private let handovers = AudioAtomicCounter()
    private let handoverTakeovers = AudioAtomicCounter()
    /// Render-thread state (under `renderLock`): frames of the owner's
    /// fade-out still to render (-1: none), and of the new owner's fade-in.
    private var fadeOutRemaining = -1
    private var fadeInRemaining = 0

    /// A new consumer number for an output's render closure (control thread).
    func makeConsumer() -> UInt64 { consumers.add() }

    /// The stream moves to `consumer` once the current owner has faded out
    /// (control thread; a later call supersedes an unfinished one).
    func beginHandover(to consumer: UInt64) {
        guard consumer != owner.load() else { pending.store(0); return }
        pending.store(consumer)
    }

    init(sampleRate: Double, bufferedForAirPlay: Bool = false, requiresStereo: Bool = false) {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        secondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        let rate = sampleRate.isFinite && (8000...384000).contains(sampleRate) ? sampleRate : 48000
        rateBits = AudioAtomicCounter(rate.bitPattern)
        expectsStereo = AudioAtomicCounter(requiresStereo ? 1 : 0)
        remote = AudioAtomicCounter(bufferedForAirPlay ? 1 : 0)
        queue = StereoPCMQueue(capacity: 65536, events: events)
        scratch = .allocate(capacity: Self.scratchFrames * 2)
        scratch.initialize(repeating: 0, count: Self.scratchFrames * 2)
        softenerScratch = .allocate(capacity: Self.softenerFrames * 2)
        softenerScratch.initialize(repeating: 0, count: Self.softenerFrames * 2)
        softenerScratchWired = AudioRealtimeMemory.wire(softenerScratch, count: Self.softenerFrames * 2)
    }
    deinit {
        scratch.deallocate()
        AudioRealtimeMemory.unwire(softenerScratch, count: Self.softenerFrames * 2, wired: softenerScratchWired)
        softenerScratch.deallocate()
    }

    func updateSampleRate(_ rate: Double, requiresStereo: Bool) {
        let stereo: UInt64 = requiresStereo ? 1 : 0
        guard rate.isFinite, (8000...384000).contains(rate),
              rate.bitPattern != rateBits.load() || stereo != expectsStereo.load() else { return }
        rateBits.store(rate.bitPattern)
        expectsStereo.store(stereo)
        captureGeneration.add()
        queue.requestClear()
    }
    func setBufferedForAirPlay(_ enabled: Bool) {
        let value: UInt64 = enabled ? 1 : 0
        guard value != remote.load() else { return }
        remote.store(value)
        captureGeneration.add()
        queue.requestClear()
    }

    // MARK: Resting (9.2)

    /// No output plays this stream for now. Silence is not kept, so the app's
    /// next sound is the first thing in the queue.
    private let waitsForSound = AudioAtomicCounter()
    /// The output came back a moment after the sound: what was captured
    /// meanwhile is played late, not skipped, until the queue is at its level.
    private let keepsBacklog = AudioAtomicCounter()
    /// How late, at most.
    static let backlogSeconds = 0.3

    func rest() { waitsForSound.store(1) }

    func wake() {
        waitsForSound.store(0)
        keepsBacklog.store(1)
    }

    /// The level the queue steers to.
    ///
    /// AirPlay: 80 ms, or two capture packets and a margin when the tap
    /// delivers larger ones. 3.3.2 had cut it to 40 ms to shorten the gap
    /// before a newly tapped app is heard; with the 1024-frame capture
    /// packets AirPlay routes now use, that left about 27 ms of tolerance for
    /// capture jitter, and every underrun is a fade to silence and back
    /// (HomePod crackle audit, follow-up). 3.3.1 ran 80 ms with no underrun
    /// in 5.5 hours of HomePod playback; AirPlay itself adds about 2 s.
    static func targetFrames(rate: Double, airPlay: Bool, largestPacket: Int, capacity: Int) -> Int {
        if airPlay {
            return min(capacity / 4, max(Int(rate * 0.08), largestPacket * 2 + 512))
        }
        return max(256, min(4096, Int(rate * 0.025)))
    }

    /// Where an AirPlay stream starts: at its target (3.3.2 review). It used
    /// to start at 40 ms so a newly tapped app was heard sooner, and the
    /// ±0.2 % drift loop then needed about 20 s to grow it to 80 ms; every
    /// resume after a pause started again at the margin the follow-up audit
    /// found too thin. Local outputs start at their target too (nil).
    static func startFrames(rate: Double, airPlay: Bool, largestPacket: Int, capacity: Int) -> Int? {
        guard airPlay else { return nil }
        return targetFrames(rate: rate, airPlay: true, largestPacket: largestPacket, capacity: capacity)
    }

    /// The backlog an AirPlay queue skips: half a second. The AirPlay mix
    /// clock renders in bursts after a late wake-up, and before a burst the
    /// level is the target plus the lateness, which is not a backlog; with
    /// the floor at three targets a wake-up 110 ms late made the queue skip
    /// the burst's audio and then run dry in it. The drift controller and the
    /// capture-gap clear handle everything slower. Local outputs keep three
    /// targets (their consumer is the device clock itself).
    static func trimFloorFrames(rate: Double, airPlay: Bool) -> Int {
        airPlay ? Int(rate * 0.5) : 0
    }

    private var currentLargestPacket: Int {
        let generation = captureGeneration.load()
        guard packetGeneration.load() == generation else { return 0 }
        let frames = largestPacket.load()
        // A concurrent control change or publisher reset must not carry an
        // old packet count into a new clock's buffering calculation.
        guard packetGeneration.load() == generation, captureGeneration.load() == generation else { return 0 }
        return Int(frames)
    }

    /// Also used by diagnostics and synthetic tests of a format/route change.
    var targetFrames: Int {
        Self.targetFrames(rate: Double(bitPattern: rateBits.load()), airPlay: remote.load() == 1,
                          largestPacket: currentLargestPacket, capacity: capacity)
    }
    var activity: (captured: UInt64, rendered: UInt64, peak: Float, recent: Bool, rendering: Bool) {
        let stats = queue.statistics
        let rate = Double(bitPattern: rateBits.load())
        let recentWindow = remote.load() == 1 ? max(1, Double(targetFrames) / rate * 4) : 0.25
        let now = Double(mach_absolute_time()) * secondsPerTick
        let capture = captureTick.load(), render = renderTick.load()
        return (stats["capturedFrames"] ?? 0, stats["renderedFrames"] ?? 0,
                Float(bitPattern: UInt32(truncatingIfNeeded: peakBits.load())),
                capture > 0 && now - Double(capture) * secondsPerTick < recentWindow,
                render > 0 && now - Double(render) * secondsPerTick < recentWindow)
    }

    /// Monotonic counters for the event log's totals (any non-realtime thread).
    var eventCounters: [String: UInt64] {
        let stats = queue.statistics
        var result: [String: UInt64] = [:]
        for key in ["underruns", "trims", "clears", "discardedFrames", "droppedFrames"] {
            result["app.\(key)"] = stats[key] ?? 0
        }
        result["app.renderContentions"] = renderContentions.load()
        result["app.handovers"] = handovers.load()
        result["app.handoverTakeovers"] = handoverTakeovers.load()
        result["app.softenedDropouts"] = softenedDropouts.load()
        result["app.captureGaps"] = captureGaps.load()
        result["app.captureGapFrames"] = captureGapFrames.load()
        result["app.captureClockResets"] = captureClockResets.load()
        return result
    }
    func capture(_ input: UnsafePointer<AudioBufferList>, sampleTime: Double = -1) {
        // Empty or incomplete packets are not evidence of a healthy tap.
        let generation = captureGeneration.load()
        guard let tap = AudioTapInput(input, requiresPlanarPair: expectsStereo.load() == 1) else { return }
        if waitsForSound.load() == 1, !tap.hasSound { return }
        let frames = tap.frames
        let rate = Double(bitPattern: rateBits.load())
        let airPlay = remote.load() == 1
        if generation != softenerGeneration {
            softener.reset()
            captureTimeline.reset()
            softenerGeneration = generation
            largestPacket.store(0)
            packetGeneration.store(generation)
        }
        let gapLimit = airPlay ? max(1, Double(frames) / rate * 4) : 0.25
        let now = mach_absolute_time(), previous = captureTick.load()
        // 7.27: the capture thread may store a tick newer than `now` between
        // the two reads; `now - previous` then trapped (unsigned underflow).
        if previous > 0 && now > previous && Double(now &- previous) * secondsPerTick > gapLimit {
            queue.requestClear()
            softener.reset()
            captureTimeline.reset()
        }
        let softenedBefore = softener.softened
        if airPlay {
            switch captureTimeline.observe(sampleTime: sampleTime, frames: frames, sampleRate: rate) {
            case .continuous:
                break
            case .gap(let missing):
                captureGaps.add()
                captureGapFrames.add(UInt64(missing))
                captureEvents.push(.captureGap, value: UInt64(missing), host: now)
                // Missing callbacks used to concatenate unrelated waveforms:
                // no zeros reached the softener and no underrun was counted.
                // Keep the short missing interval on the source timeline, with
                // both boundaries shaped before publishing to the SPSC queue.
                softener.fadeOutPendingAudio()
                var remaining = missing
                while remaining > 0 {
                    let count = min(remaining, Self.softenerFrames)
                    softener.process(frames: count, sampleRate: rate, output: softenerScratch) { _ in (0, 0) }
                    queue.write(frames: count) { (softenerScratch[$0 * 2], softenerScratch[$0 * 2 + 1]) }
                    remaining -= count
                }
                softener.fadeInNextAudio()
            case .reset:
                captureClockResets.add()
                captureEvents.push(.captureClockReset, host: now)
                queue.requestClear()
                softener.reset()
            }
        } else {
            captureTimeline.reset()
        }
        largestPacket.raise(to: UInt64(frames))
        var peak: Float = 0
        // Slice arbitrarily large callbacks without skipping softener state.
        // The bounded lookahead belongs to the producer, never to queue memory
        // that the realtime consumer may already be reading.
        var offset = 0
        while offset < frames {
            let count = min(frames - offset, Self.softenerFrames)
            if airPlay {
                softener.process(frames: count, sampleRate: rate, output: softenerScratch) { index in
                    tap.sample(offset + index)
                }
            }
            queue.write(frames: count) { index in
                let (l, r) = airPlay ? (softenerScratch[index * 2], softenerScratch[index * 2 + 1])
                                     : tap.sample(offset + index)
                peak = max(peak, max(l.isFinite ? abs(l) : 0, r.isFinite ? abs(r) : 0))
                return (l, r)
            }
            offset += count
        }
        if softener.softened != softenedBefore { softenedDropouts.add(softener.softened - softenedBefore) }
        peakBits.store(UInt64(peak.bitPattern)); captureTick.store(now)
    }
    func render(frames: Int, output: UnsafeMutablePointer<AudioBufferList>, mixer: MixerBox, allowWaiting: Bool = false,
                consumer: UInt64 = 0) {
        for buffer in UnsafeMutableAudioBufferListPointer(output) {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard frames > 0, frames <= Self.scratchFrames else { return }
        // Neither the owner nor the consumer taking over (an old output
        // after a move): silence, without touching the lock.
        // Zero means "no pending handover", not permission for a stale
        // consumer zero to reclaim the stream after an output switch.
        if consumer != owner.load() {
            let requested = pending.load()
            guard requested != 0, consumer == requested else { return }
        }
        if allowWaiting { renderLock.lock() }
        else if !renderLock.tryLock() { renderContentions.add(); return }
        defer { renderLock.unlock() }
        let now = mach_absolute_time()
        if consumer != owner.load() {
            // Taking over happens when the owner hands the stream over at the
            // end of its fade-out, or here once it has stopped rendering.
            guard consumer != 0, consumer == pending.load() else { return }
            let last = ownerRenderTick.load()
            guard last == 0 || Double(now &- last) * secondsPerTick > Self.handoverTimeout else { return }
            owner.store(consumer)
            pending.compareExchange(expected: consumer, desired: 0)
            fadeOutRemaining = -1
            fadeInRemaining = Self.handoverFadeFrames
            handoverTakeovers.add()
            events.push(.handover, value: 1, extra: 1)
        }
        ownerRenderTick.store(now)
        let next = pending.load()
        let handingOver = next != 0 && next != consumer
        if handingOver {
            if fadeOutRemaining < 0 { fadeOutRemaining = Self.handoverFadeFrames }
        } else if fadeOutRemaining >= 0 {
            // The move was called off mid-fade: back in from where it was.
            fadeInRemaining = Self.handoverFadeFrames - fadeOutRemaining
            fadeOutRemaining = -1
        }
        let count = handingOver ? min(frames, fadeOutRemaining) : frames
        renderStream(frames: count, output: output, mixer: mixer)
        if handingOver {
            Self.fade(output, frames: count, from: Self.handoverFadeFrames - fadeOutRemaining, out: true)
            fadeOutRemaining -= count
            guard fadeOutRemaining <= 0 else { return }
            fadeOutRemaining = -1
            let target = pending.load()
            if target != 0, target != consumer, pending.compareExchange(expected: target, desired: 0) {
                owner.store(target)
                handovers.add()
                events.push(.handover)
            }
            // The new owner (or this one, if the move was called off) starts
            // from silence.
            fadeInRemaining = Self.handoverFadeFrames
        } else if fadeInRemaining > 0 {
            let faded = min(count, fadeInRemaining)
            Self.fade(output, frames: faded, from: Self.handoverFadeFrames - fadeInRemaining, out: false)
            fadeInRemaining -= faded
        }
    }

    /// The owner's pull: queue, then the app's DSP, `frames` frames.
    private func renderStream(frames: Int, output: UnsafeMutablePointer<AudioBufferList>, mixer: MixerBox) {
        guard frames > 0 else { return }
        let rate = Double(bitPattern: rateBits.load())
        let airPlay = remote.load() == 1
        let packet = currentLargestPacket
        let target = Self.targetFrames(rate: rate, airPlay: airPlay, largestPacket: packet, capacity: capacity)
        var trimFloor = Self.trimFloorFrames(rate: rate, airPlay: airPlay)
        if keepsBacklog.load() == 1 {
            if queue.queuedFrames <= target * 2 { keepsBacklog.store(0) } else { trimFloor = max(trimFloor, Int(rate * Self.backlogSeconds)) }
        }
        let filled = queue.render(into: scratch, frames: frames,
                                  ratio: rate / SharedOutputRenderer.sampleRate, targetFrames: target,
                                  trimFloorFrames: trimFloor, startFrames: airPlay ? target : nil)
        if filled > 0 {
            renderTick.store(mach_absolute_time())
            flushRemaining = Self.flushFrames
        } else {
            // The queue's fade-out reached the app's DSP, but Magic Boost and
            // Volume Overdrive output it up to 512 frames later. Until 3.3.2
            // the chain stopped with that audio still in their delay lines:
            // the output jumped to silence there, and the stale audio started
            // abruptly when the app played again — two clicks per underrun,
            // clear or pause. The chain now runs on silence until it is empty.
            guard flushRemaining > 0 else { mixer.publishPeak(0); return }
            flushRemaining = max(0, flushRemaining - frames)
        }
        // `queue.render` cleared what it did not fill.
        let input = AudioTapInput(interleavedStereo: scratch, frames: frames)
        Mixer.mix(input: input, frames: frames, output: output, box: mixer)
    }

    /// In place over every buffer: the hand-over's smoothstep fade, frames
    /// `from + 1 …` of `handoverFadeFrames` (out: 1 → 0, in: 0 → 1).
    private static func fade(_ output: UnsafeMutablePointer<AudioBufferList>, frames: Int, from done: Int, out: Bool) {
        guard frames > 0 else { return }
        let length = Float(handoverFadeFrames)
        for buffer in UnsafeMutableAudioBufferListPointer(output) {
            let width = Int(buffer.mNumberChannels)
            guard width > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (4 * width))
            for frame in 0..<count {
                let x = min(1, Float(done + frame + 1) / length)
                let s = x * x * (3 - 2 * x)
                let gain = out ? 1 - s : s
                for channel in 0..<width { data[frame * width + channel] *= gain }
            }
        }
    }
}

/// A stopped app is idle, not broken. Only sustained missing callbacks from
/// a playing producer or a live capture require releasing its muting tap.
struct AudioActivityWatchdog {
    enum Failure: Equatable { case capture, output }
    private var missingCaptureSince: TimeInterval?
    private var missingOutputSince: TimeInterval?

    mutating func failure(playing: Bool, capturing: Bool, rendering: Bool, now: TimeInterval) -> Failure? {
        if playing && !capturing {
            let since = missingCaptureSince ?? now
            missingCaptureSince = since
            if now - since > 5 { return .capture }
        } else { missingCaptureSince = nil }
        // Paused producers can still emit empty/silent callbacks. Never
        // infer a broken output clock unless the producer is playing.
        if playing && capturing && !rendering {
            let since = missingOutputSince ?? now
            missingOutputSince = since
            if now - since > 5 { return .output }
        } else { missingOutputSince = nil }
        return nil
    }
}
