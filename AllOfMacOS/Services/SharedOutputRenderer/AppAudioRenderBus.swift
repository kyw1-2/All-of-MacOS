import AppKit
import AVFoundation
import Synchronization

// 7.27: split out of SharedOutputRenderer.swift (one type per file).

/// Preallocated stereo summing bus. Control operations wait for an in-flight
/// render to finish; the realtime callback never allocates or edits an
/// AVAudioEngine graph. Removing a source fades it out over 5 ms and a sweep
/// on main releases its closure later; `removeAll` is the teardown barrier.
/// After summing, the output's Magic Boost and a transparent lookahead
/// limiter process the mix, so boosted or summed apps never hard clip. A
/// network (AirPlay) bus levels the mix between the two (3.3.4, `network()`).
final class AppAudioRenderBus {
    typealias Render = (Int, UnsafeMutablePointer<AudioBufferList>) -> Void
    static let ceiling: Float = 0.977 // -0.2 dBFS
    /// Network receivers (AirPlay) decode a lossy stream whose overshoot
    /// clips a mix at −0.2 dB sample peak: −1 dB true peak (4× oversampled
    /// detection), the usual headroom for lossy delivery.
    static let networkCeiling: Float = 0.891 // -1 dBFS
    /// The network bus releases over 150 ms instead of 25 ms (HomePod crackle
    /// audit, follow-up): at −1 dBTP the limiter works on most loud masters,
    /// and a 25 ms release rose and fell with every bass cycle.
    static let networkRelease: Double = 0.15

    /// 3.3.4 (N334): the bus an AirPlay output renders. Magic Boost, then the
    /// leveler (`AudioLookaheadLeveler`: 10 ms lookahead, 0.5–1.5 s release),
    /// then the −1 dBTP limiter, which the leveler leaves to guard the
    /// ceiling. Local outputs keep `init()`'s chain: Magic Boost and the limiter.
    static let stableDynamicsKey = "AOMAudioAirPlayStableDynamics"
    static func stableDynamicsEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: stableDynamicsKey) as? Bool ?? true
    }

    static func network() -> AppAudioRenderBus {
        let bus = AppAudioRenderBus(ceiling: networkCeiling, truePeak: true,
                                   releaseSeconds: networkRelease, leveling: true)
        bus.setNetworkSafeDynamics(stableDynamicsEnabled())
        return bus
    }

    /// Master Magic Boost on AirPlay has a large sustained gain range
    /// (Movie: 40×) and caused repeated 1–6 dB leveler reductions while the
    /// capture and resampler were healthy. Stable mode preserves EQ and limiter
    /// but avoids the additional output-wide compression stage on AirPlay.
    static func shouldApplyOutputBoost(requested: Bool, network: Bool, stable: Bool) -> Bool {
        requested && !(network && stable)
    }
    /// The leveler holds true peaks 0.1 dB under where the limiter starts,
    /// so the limiter's own reduction stays at 0 unless the leveler misses.
    static let levelerTargetBelowLimiter: Float = 0.98855
    private let lock = AudioUnfairLock()
    /// 3.3.2: a removed source fades out over 5 ms before it goes; cutting an
    /// app off mid-waveform (a session stopping, an output moving) clicked.
    /// The render thread only writes this box (never the array, which could
    /// copy); a control-thread sweep drops faded sources so their closures,
    /// and the transports those hold, are released off the render thread.
    private final class SourceFade {
        /// Frames already faded; -1 while the source is live.
        var faded = -1
        /// When `remove` started the fade (control thread).
        var removedAt: TimeInterval = 0
        var finished: Bool { faded >= AppAudioRenderBus.removalFadeFrames }
    }
    static let removalFadeFrames = 240
    private var sources: [(id: UUID, render: Render, fade: SourceFade)] = []
    private let capacity = 32768
    private let chunk = 512
    private let scratch: UnsafeMutablePointer<Float>
    private let sum: UnsafeMutablePointer<Float>
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private let limiter: AudioLookaheadLimiter
    /// 3.3.4 (N334): network buses only (`network()`); nil on a local output.
    private let leveler: AudioLookaheadLeveler?
    private let boost = AudioMagicBoost(sampleRate: SharedOutputRenderer.sampleRate)
    private let boostLevel = AudioAtomicCounter()
    private let networkStableDynamics = AudioAtomicCounter()
    func setNetworkSafeDynamics(_ enabled: Bool) {
        guard leveler != nil else { return }
        networkStableDynamics.store(enabled ? 1 : 0)
    }
    /// 3.3.3 (A03): the render thread's ring (limiter engagement; on an
    /// AirPlay bus also the mix clock's late wake-ups and, 3.3.4, the
    /// leveler's episodes) and the engagements so far.
    let events = AudioEventRing(capacity: 32)
    let limiterEngagements = AudioAtomicCounter()
    let levelerEngagements = AudioAtomicCounter()
    /// Below this gain (−0.1 dB) the limiter counts as engaged; it counts as
    /// released after `limiterReleaseHoldSeconds` without any reduction, so a
    /// loud passage is one engagement, not one per peak.
    static let limiterEngageGain: Float = 0.98855
    static let limiterReleaseHoldSeconds = 2.0
    /// The leveler counts as engaged below −1 dB (it rides small overs all
    /// the time on a hot mix), released after the same hold.
    static let levelerEngageGain: Float = 0.891251

    /// Render-thread bookkeeping of one stage's episodes: engaged below
    /// `threshold`, released after the hold without, with the readings of
    /// its deepest moment for the release event.
    private struct Episode {
        let threshold: Float
        var engaged = false
        var quietFrames = 0
        var frames = 0
        var deepest: Float = 1
        var worst = AudioDynamicsReading()
        enum Change { case none, engaged, released }
        init(threshold: Float) { self.threshold = threshold }
        mutating func note(gain: Float, frames count: Int, reading: AudioDynamicsReading, holdFrames: Int) -> Change {
            var change = Change.none
            if gain < threshold {
                if !engaged {
                    engaged = true; frames = 0; deepest = gain; worst = reading
                    change = .engaged
                }
                if gain < deepest { deepest = gain; worst = reading }
                quietFrames = 0
            } else if engaged {
                quietFrames += count
                if quietFrames >= holdFrames { engaged = false; change = .released }
            }
            if engaged { frames += count }
            return change
        }
        var milliseconds: UInt64 { UInt64(Double(frames) * 1000 / SharedOutputRenderer.sampleRate) }
    }
    // Render thread only.
    private var limiterEpisode = Episode(threshold: AppAudioRenderBus.limiterEngageGain)
    private var levelerEpisode = Episode(threshold: AppAudioRenderBus.levelerEngageGain)
    /// The last chunks' peaks: the apps' sum, the leveler's input, the
    /// limiter's input (`recentChunks` × 3). One peak reaches the stages at
    /// different times (Magic Boost and the leveler delay it by about 1000
    /// frames), so an event takes the largest of the last few chunks.
    static let recentChunks = 4
    private let recentPeaks: UnsafeMutablePointer<Float>
    private var recentSlot = 0

    /// 3.3.4: the last chunk's stages (render thread; tests read it between renders).
    struct ChunkDynamics: Equatable {
        var sumPeak: Float = 0
        var levelerInputPeak: Float = 0
        var limiterInputPeak: Float = 0
        var levelerGain: Float = 1
        var limiterGain: Float = 1
    }
    private(set) var lastChunk = ChunkDynamics()

    /// Centi-dB of gain reduction (render thread; no allocation).
    private static func centiDecibels(_ gain: Float) -> UInt64 {
        guard gain > 0, gain < 1 else { return gain >= 1 ? 0 : 99_999 }
        return UInt64((-20 * log10(Double(gain)) * 100).rounded())
    }

    // MARK: 3.3.3 (S03): a hosted Audio Unit on this output's master chain

    /// The effect the control thread published (a +1 retained
    /// `AudioUnitEffectHost` as pointer bits; 0: none). It runs after the
    /// apps are summed and before Magic Boost and the limiter, which still
    /// guard the output. A change crossfades over 10 ms from the previous
    /// effect (or dry); a replaced host is released by the control thread
    /// once the render thread has stopped using it, never on the render thread.
    ///
    /// N333-02 (3.3.3 re-audit): the hand-off is a hazard-pointer protocol.
    /// The render thread names a host in `effectCandidate` and adopts it only
    /// if the slot still holds it afterwards (`adoptEffect`); a control
    /// thread reads every hazard after it took a host out of the slot and
    /// keeps the hosts they name (`releaseRetiredEffects`). Each side stores
    /// and then loads, an order acquire/release alone does not keep, so the
    /// slot and the hazards are sequentially consistent (`AudioSeqCstWord`).
    private let effectSlot = AudioSeqCstWord()
    /// The render thread's hazards: the host it checks before adopting it,
    /// the one it runs and the one it fades out. A host moves between them
    /// destination first (candidate → current → previous), and a scan reads
    /// them in that order, so it never misses a host on the move.
    private let effectCandidate = AudioSeqCstWord()
    private let effectInUse = AudioSeqCstWord()
    private let effectPreviousInUse = AudioSeqCstWord()
    // Render thread only.
    private var effectBits: UInt64 = 0
    private var previousEffectBits: UInt64 = 0
    private var effectFadeRemaining = 0
    static let effectFadeFrames = 480
    /// Hazard checks per render cycle (N333-02). A control thread replacing
    /// the effect between every hazard and its check leaves the cycle with
    /// the effect (and crossfade) it had; the next cycle looks again.
    static let effectAdoptionAttempts = 4
    private let effectOldLeft: UnsafeMutablePointer<Float>
    private let effectOldRight: UnsafeMutablePointer<Float>
    /// Control threads only: hosts replaced but perhaps still in use.
    private let retiredLock = NSLock()
    private var retiredEffects: [UInt64] = []

    /// N333-02: where the render thread calls `effectAdoptionHook`.
    enum EffectAdoptionPoint {
        /// Right after the slot was read; no hazard names that host yet.
        case loaded
        /// Right after that host was published as the candidate hazard,
        /// before the slot is read again.
        case hazardPublished
    }

    /// Test only (N333-02): called on the render thread at each
    /// `EffectAdoptionPoint` with the host's bits, so a test can run a
    /// control thread's swap and reclamation exactly there. nil in the app:
    /// one read and nil check per render cycle. Set it before rendering
    /// starts; clear it after the render thread stopped.
    var effectAdoptionHook: ((EffectAdoptionPoint, UInt64) -> Void)?

    /// Control thread: hosts `effect` on this output (nil: none).
    /// Retains: `passRetained` here is the slot's one retain; the exchange
    /// hands the replaced host's retain to `retiredEffects`, and only
    /// `releaseRetiredEffects` (a control thread) gives it back.
    func setEffect(_ effect: AudioUnitEffectHost?) {
        let bits = effect.map { UInt64(UInt(bitPattern: Unmanaged.passRetained($0).toOpaque())) } ?? 0
        // 7.27: under the control lock the `effect` getter also takes, so a
        // getter between its load and its retain cannot see this host
        // retired and released by a concurrent swap.
        controlEffectLock.lock()
        let old = effectSlot.exchange(bits)
        controlEffectLock.unlock()
        if old != 0 {
            retiredLock.lock(); retiredEffects.append(old); retiredLock.unlock()
        }
        releaseRetiredEffects()
    }

    /// The hosted effect now published (control thread). The caller gets
    /// its own strong reference (`takeUnretainedValue`); the slot keeps its retain.
    var effect: AudioUnitEffectHost? {
        controlEffectLock.lock(); defer { controlEffectLock.unlock() }
        let bits = effectSlot.load()
        guard bits != 0, let pointer = UnsafeRawPointer(bitPattern: UInt(bits)) else { return nil }
        // Retained (the strong return value) before the lock is released.
        return Unmanaged<AudioUnitEffectHost>.fromOpaque(pointer).takeUnretainedValue()
    }
    /// Control threads only (never the render thread).
    private let controlEffectLock = NSLock()

    /// Releases replaced hosts the render thread no longer uses; checks
    /// again later while one is still in use (an idle output keeps it until
    /// it renders again or goes away).
    ///
    /// N333-02: every host listed here left the slot before this scan (the
    /// exchange in `setEffect` comes first in its thread, and `retiredLock`
    /// orders it before any other scan). The hazards are read after that,
    /// sequentially consistent, in the order the render thread hands a host
    /// on; a host one of them names stays for a later scan.
    func releaseRetiredEffects(attempt: Int = 0) {
        retiredLock.lock()
        let candidate = effectCandidate.load()
        let current = effectInUse.load()
        let previous = effectPreviousInUse.load()
        let published = effectSlot.load()
        let free = retiredEffects.filter { $0 != candidate && $0 != current && $0 != previous && $0 != published }
        retiredEffects.removeAll { free.contains($0) }
        let waiting = !retiredEffects.isEmpty
        retiredLock.unlock()
        for bits in free {
            // The retain `setEffect` took; when it is the last, deinit runs
            // here, on this control thread.
            if let pointer = UnsafeRawPointer(bitPattern: UInt(bits)) {
                Unmanaged<AudioUnitEffectHost>.fromOpaque(pointer).release()
            }
        }
        if waiting && attempt < 40 {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.releaseRetiredEffects(attempt: attempt + 1)
            }
        }
    }

    /// Render thread, once per buffer: takes up a newly published effect.
    ///
    /// N333-02 (3.3.3 re-audit): the slot used to be read and only then
    /// marked in use, so a control thread swapping in between released a
    /// host this thread went on to adopt and run. Now (a) the slot is read,
    /// (b) that host is published in `effectCandidate`, (c) the slot is read
    /// again, and only a host still published at (c) is adopted. A scan
    /// that could release it reads the hazards after the exchange that
    /// retired it, which follows (c), which follows (b): it sees (b) or the
    /// hazard the host moved to. A host replaced before (c) is let go and
    /// the newer value checked, at most `effectAdoptionAttempts` times.
    /// With the hook nil (the app): atomic loads and stores only, no wait,
    /// lock, allocation, retain or release.
    @inline(__always)
    private func adoptEffect() {
        let hook = effectAdoptionHook
        var candidate = effectSlot.load()                               // (a)
        hook?(.loaded, candidate)
        // The adopted host: named by `effectInUse` ever since, so the same
        // bits are that same live host.
        guard candidate != effectBits else { return }
        var attempt = 0
        while candidate != 0 {
            effectCandidate.store(candidate)                            // (b)
            hook?(.hazardPublished, candidate)
            let published = effectSlot.load()                           // (c)
            if published == candidate { break }
            attempt += 1
            guard published != effectBits, attempt < Self.effectAdoptionAttempts else {
                // Back to the adopted host, or replaced at every check:
                // this cycle keeps what it has.
                effectCandidate.store(0)
                return
            }
            candidate = published
        }
        // `candidate` is none or named by `effectCandidate`. Each host stays
        // named as it moves, destination first: the outgoing one into the
        // previous hazard before the current one changes, the incoming one
        // into the current hazard before the candidate clears.
        effectPreviousInUse.store(effectBits)
        previousEffectBits = effectBits
        effectInUse.store(candidate)
        effectCandidate.store(0)
        effectBits = candidate
        effectFadeRemaining = Self.effectFadeFrames
    }

    /// Render thread. `bits` is named by a hazard (`adoptEffect`), so the
    /// host is alive: borrowed without a retain or release.
    @inline(__always)
    private static func runEffect(_ bits: UInt64, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                                  frames: Int) {
        guard bits != 0, let pointer = UnsafeRawPointer(bitPattern: UInt(bits)) else { return }
        Unmanaged<AudioUnitEffectHost>.fromOpaque(pointer)._withUnsafeGuaranteedRef {
            _ = $0.process(left: left, right: right, frames: frames)
        }
    }

    /// Render thread: the hosted effect over one chunk, in place.
    private func processEffect(frames: Int) {
        guard effectBits != 0 || previousEffectBits != 0 || effectFadeRemaining > 0 else { return }
        guard effectFadeRemaining > 0 else {
            Self.runEffect(effectBits, left: left, right: right, frames: frames)
            return
        }
        // Crossfade: the previous effect (or dry) out, the new one (or dry) in.
        memcpy(effectOldLeft, left, frames * 4); memcpy(effectOldRight, right, frames * 4)
        Self.runEffect(previousEffectBits, left: effectOldLeft, right: effectOldRight, frames: frames)
        Self.runEffect(effectBits, left: left, right: right, frames: frames)
        let length = Float(Self.effectFadeFrames)
        for index in 0..<frames {
            let done = Self.effectFadeFrames - effectFadeRemaining + index + 1
            let x = min(1, Float(done) / length)
            let gain = x * x * (3 - 2 * x)
            left[index] = effectOldLeft[index] + (left[index] - effectOldLeft[index]) * gain
            right[index] = effectOldRight[index] + (right[index] - effectOldRight[index]) * gain
        }
        effectFadeRemaining = max(0, effectFadeRemaining - frames)
        if effectFadeRemaining == 0 {
            previousEffectBits = 0
            effectPreviousInUse.store(0)
        }
    }

    /// Render thread: one chunk's limiter and leveler activity into episodes.
    /// 3.3.4 (N334): each event also carries the stage's input peak, the
    /// apps' summed peak and the other stage's reduction
    /// (`AudioDynamicsReading`), so the next episode can be classified.
    private func noteDynamics(frames: Int, sumPeak: Float) {
        var chunk = ChunkDynamics(sumPeak: sumPeak, limiterInputPeak: limiter.takeLargestPeak(),
                                  limiterGain: limiter.takeDeepestReduction())
        if let leveler {
            chunk.levelerInputPeak = leveler.takeLargestPeak()
            chunk.levelerGain = leveler.takeDeepestReduction()
        }
        lastChunk = chunk
        let row = recentPeaks + recentSlot * 3
        row[0] = chunk.sumPeak; row[1] = chunk.levelerInputPeak; row[2] = chunk.limiterInputPeak
        recentSlot = (recentSlot + 1) % Self.recentChunks
        var recentSum: Float = 0, recentLeveler: Float = 0, recentLimiter: Float = 0
        for slot in 0..<Self.recentChunks {
            recentSum = max(recentSum, recentPeaks[slot * 3])
            recentLeveler = max(recentLeveler, recentPeaks[slot * 3 + 1])
            recentLimiter = max(recentLimiter, recentPeaks[slot * 3 + 2])
        }
        let hold = Int(Self.limiterReleaseHoldSeconds * SharedOutputRenderer.sampleRate)
        let limiterReading = AudioDynamicsReading(inputPeak: recentLimiter, sumPeak: recentSum, otherGain: chunk.levelerGain)
        switch limiterEpisode.note(gain: chunk.limiterGain, frames: frames, reading: limiterReading, holdFrames: hold) {
        case .engaged:
            limiterEngagements.add()
            events.push(.limiterEngaged, value: Self.centiDecibels(chunk.limiterGain), extra: limiterReading.packed())
        case .released:
            events.push(.limiterReleased, value: Self.centiDecibels(limiterEpisode.deepest),
                        extra: limiterEpisode.worst.packed(durationMS: limiterEpisode.milliseconds))
        case .none: break
        }
        guard leveler != nil else { return }
        let levelerReading = AudioDynamicsReading(inputPeak: recentLeveler, sumPeak: recentSum, otherGain: chunk.limiterGain)
        switch levelerEpisode.note(gain: chunk.levelerGain, frames: frames, reading: levelerReading, holdFrames: hold) {
        case .engaged:
            levelerEngagements.add()
            events.push(.levelerEngaged, value: Self.centiDecibels(chunk.levelerGain), extra: levelerReading.packed())
        case .released:
            events.push(.levelerReleased, value: Self.centiDecibels(levelerEpisode.deepest),
                        extra: levelerEpisode.worst.packed(durationMS: levelerEpisode.milliseconds))
        case .none: break
        }
    }
    /// Output Magic Boost switch; any level above zero is on.
    func setBoostLevel(_ level: Int) {
        boostLevel.store(level > 0 ? 1 : 0)
    }
    /// 3.3.3 (S06): the output's Magic Boost preset, with its limiter
    /// release. A network bus never releases faster than it was built to
    /// (150 ms: a faster release modulates bass on AirPlay).
    func setBoostPreset(_ index: Int) {
        let preset = AudioBoostPreset.all[min(max(0, index), AudioBoostPreset.all.count - 1)]
        boost.setPreset(index: index)
        let seconds = Self.limiterRelease(base: baseRelease, preset: preset)
        let coefficient = AudioLookaheadLimiter.releaseCoefficient(sampleRate: SharedOutputRenderer.sampleRate, seconds: seconds)
        limiterReleaseBits.store(UInt64(coefficient.bitPattern))
    }
    /// The limiter release a preset gives a bus built with `base` (never faster).
    static func limiterRelease(base: Double, preset: AudioBoostPreset) -> Double {
        max(base, preset.limiterRelease ?? base)
    }
    private let baseRelease: Double
    /// The limiter release coefficient wanted (Float bits; 0: unchanged) and,
    /// render thread only, the one in use.
    private let limiterReleaseBits = AudioAtomicCounter()
    private var appliedReleaseBits: UInt64 = 0
    /// 3.3.4: whether this bus levels before its limiter (a network bus).
    var levels: Bool { leveler != nil }
    init(ceiling: Float = AppAudioRenderBus.ceiling, truePeak: Bool = false, releaseSeconds: Double = 0.025,
         leveling: Bool = false) {
        baseRelease = releaseSeconds.isFinite ? min(2, max(0.005, releaseSeconds)) : 0.025
        let limiter = AudioLookaheadLimiter(sampleRate: SharedOutputRenderer.sampleRate, ceiling: ceiling, truePeak: truePeak,
                                            releaseSeconds: releaseSeconds)
        self.limiter = limiter
        leveler = leveling ? AudioLookaheadLeveler(sampleRate: SharedOutputRenderer.sampleRate,
                                                   target: limiter.detectionThreshold * Self.levelerTargetBelowLimiter) : nil
        recentPeaks = .allocate(capacity: Self.recentChunks * 3)
        recentPeaks.initialize(repeating: 0, count: Self.recentChunks * 3)
        scratch = .allocate(capacity: capacity * 2)
        scratch.initialize(repeating: 0, count: capacity * 2)
        sum = .allocate(capacity: capacity * 2)
        sum.initialize(repeating: 0, count: capacity * 2)
        left = .allocate(capacity: chunk); left.initialize(repeating: 0, count: chunk)
        right = .allocate(capacity: chunk); right.initialize(repeating: 0, count: chunk)
        effectOldLeft = .allocate(capacity: chunk); effectOldLeft.initialize(repeating: 0, count: chunk)
        effectOldRight = .allocate(capacity: chunk); effectOldRight.initialize(repeating: 0, count: chunk)
    }
    deinit {
        scratch.deallocate(); sum.deallocate(); left.deallocate(); right.deallocate()
        effectOldLeft.deallocate(); effectOldRight.deallocate(); recentPeaks.deallocate()
        // Nothing renders any more: the published host and every replaced
        // one are released here (each holds exactly one retain).
        for bits in retiredEffects + [effectSlot.load()] where bits != 0 {
            if let pointer = UnsafeRawPointer(bitPattern: UInt(bits)) {
                Unmanaged<AudioUnitEffectHost>.fromOpaque(pointer).release()
            }
        }
    }
    /// No source that can still be heard: none live, and every removed one
    /// has finished its 5 ms fade (or was removed more than 0.5 s ago from an
    /// output that stopped rendering). 3.3.2 review: fading sources counted
    /// as gone, so releasing an unused AirPlay output could stop it inside a
    /// fade, a click at the end of the last app's audio.
    var isEmpty: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        return sources.allSatisfy { Self.isGone($0.fade, now: now) }
    }
    /// No live source; fading ones may still be heard. For an output whose
    /// device is gone or failed, where a fade has nothing left to play to.
    var hasNoLiveSources: Bool { lock.lock(); defer { lock.unlock() }; return sources.allSatisfy { $0.fade.faded >= 0 } }
    private static func isGone(_ fade: SourceFade, now: TimeInterval) -> Bool {
        fade.finished || (fade.faded >= 0 && now - fade.removedAt > 0.5)
    }
    /// Bumped under the lock whenever `sources` changes, so `add` can build
    /// the longer list outside the lock and swap it in.
    private var generation = 0
    /// 3.3.2 review: the AirPlay mix thread waits for this lock, so the new
    /// entry (its `SourceFade`) and the grown list are made before taking it;
    /// under the lock the two lists are only swapped, and the old one is
    /// released after it. A list changed in between (a sweep) is rebuilt.
    func add(id: UUID, render: @escaping Render) {
        let entry = (id: id, render: render, fade: SourceFade())
        while true {
            lock.lock()
            let snapshot = sources
            let seen = generation
            lock.unlock()
            var grown = snapshot
            grown.reserveCapacity(snapshot.count + 1)
            grown.append(entry)
            lock.lock()
            guard seen == generation else { lock.unlock(); continue }
            swap(&sources, &grown)
            generation &+= 1
            lock.unlock()
            return
        }
    }
    /// The source stops contributing after a 5 ms fade; its closure is
    /// released by a sweep shortly after (it keeps what it captured alive).
    func remove(id: UUID) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        for source in sources where source.id == id && source.fade.faded < 0 {
            source.fade.removedAt = now
            source.fade.faded = 0
        }
        lock.unlock()
        for delay in [0.1, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.sweep() }
        }
    }
    /// Teardown: every source goes at once (the output itself is stopping).
    func removeAll() {
        lock.lock()
        let released = sources
        sources.removeAll()
        generation &+= 1
        lock.unlock()
        _ = released
    }
    /// Drops finished fades, and fades an idle output never rendered (after
    /// 0.5 s); the closures are released after the lock.
    private func sweep() {
        let now = ProcessInfo.processInfo.systemUptime
        func done(_ fade: SourceFade) -> Bool { Self.isGone(fade, now: now) }
        // The AirPlay mix thread waits for this lock (allowWaiting), so no
        // heap allocation happens while it is held: the list of finished
        // sources is reserved before, and the removal works in place. The
        // closures are still released after the lock, from `finished`.
        lock.lock()
        let count = sources.count
        lock.unlock()
        var finished: [(id: UUID, render: Render, fade: SourceFade)] = []
        finished.reserveCapacity(count)
        lock.lock()
        for source in sources where done(source.fade) && finished.count < finished.capacity {
            finished.append(source)
        }
        if !finished.isEmpty {
            sources.removeAll { source in done(source.fade) && finished.contains { $0.fade === source.fade } }
            generation &+= 1
        }
        lock.unlock()
        _ = finished
    }

    func render(frames: Int, output: UnsafeMutablePointer<AudioBufferList>, allowWaiting: Bool = false) {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        for buffer in buffers {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard frames > 0, frames <= capacity else { return }
        if allowWaiting { lock.lock() } else if !lock.tryLock() { return }
        defer { lock.unlock() }
        memset(sum, 0, frames * 2 * MemoryLayout<Float>.size)
        let fadeLength = Self.removalFadeFrames
        for source in sources {
            let fade = source.fade
            if fade.finished { continue }
            memset(scratch, 0, frames * 2 * MemoryLayout<Float>.size)
            var temporary = AudioBufferList(mNumberBuffers: 1, mBuffers:
                AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: scratch))
            withUnsafeMutablePointer(to: &temporary) { source.render(frames, $0) }
            if fade.faded >= 0 {
                for frame in 0..<frames {
                    let done = fade.faded + frame + 1
                    let x = Float(min(done, fadeLength)) / Float(fadeLength)
                    let gain = 1 - x * x * (3 - 2 * x)
                    scratch[frame * 2] *= gain; scratch[frame * 2 + 1] *= gain
                }
                fade.faded = min(fadeLength, fade.faded + frames)
            }
            for index in 0..<(frames * 2) {
                sum[index] += scratch[index].isFinite ? scratch[index] : 0
            }
        }
        // Snapshot once per buffer; a settings change never takes the render lock.
        let boostEnabled = Self.shouldApplyOutputBoost(
            requested: boostLevel.load() != 0,
            network: leveler != nil,
            stable: networkStableDynamics.load() == 1)
        let releaseBits = limiterReleaseBits.load()
        if releaseBits != 0 && releaseBits != appliedReleaseBits {
            appliedReleaseBits = releaseBits
            limiter.setReleaseCoefficient(Float(bitPattern: UInt32(truncatingIfNeeded: releaseBits)))
        }
        adoptEffect()
        var offset = 0
        while offset < frames {
            let count = min(chunk, frames - offset)
            // 3.3.4: the apps' summed peak, before the effect and Magic Boost (diagnostics).
            var sumPeak: Float = 0
            for index in 0..<count {
                let l = sum[(offset + index) * 2], r = sum[(offset + index) * 2 + 1]
                left[index] = l; right[index] = r
                sumPeak = max(sumPeak, max(abs(l), abs(r)))
            }
            processEffect(frames: count)
            boost.process(left: left, right: right, frames: count, enabled: boostEnabled)
            leveler?.process(left: left, right: right, frames: count)
            limiter.process(left: left, right: right, frames: count)
            noteDynamics(frames: count, sumPeak: sumPeak)
            for index in 0..<count {
                sum[(offset + index) * 2] = left[index]; sum[(offset + index) * 2 + 1] = right[index]
            }
            offset += count
        }
        let channels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        var channel = 0
        for buffer in buffers {
            let width = Int(buffer.mNumberChannels)
            guard width > 0 else { continue }
            defer { channel += width }
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (4 * width))
            for frame in 0..<count {
                for offset in 0..<width {
                    let index = channel + offset
                    data[frame * width + offset] = channels == 1 ? (sum[frame * 2] + sum[frame * 2 + 1]) * 0.5
                        : (index < 2 ? sum[frame * 2 + index] : 0)
                }
            }
        }
    }
}
