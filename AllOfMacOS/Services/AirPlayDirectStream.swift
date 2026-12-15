import AOMCore
import CoreAudio
import Darwin
import Foundation

/// What `status(pid:)`, the activity watchdog, diagnostics and the event log
/// read from a session's audio path, whichever kind it is: the queued
/// `AppAudioTransport` or an AirPlay direct stream.
protocol AppAudioActivitySource: AnyObject {
    var activity: (captured: UInt64, rendered: UInt64, peak: Float, recent: Bool, rendering: Bool) { get }
    var statistics: [String: Any] { get }
    var eventCounters: [String: UInt64] { get }
}

extension AppAudioTransport: AppAudioActivitySource {}

/// Output sample-time discontinuities of an IOProc: the frames the HAL
/// skipped between two cycles. The first cycle, an invalid timestamp and a
/// clock that moved backwards re-anchor without counting a gap; sub-frame
/// jitter is not a gap. Pure; render thread state.
struct AudioIOGapDetector: Equatable {
    private(set) var expected: Double?

    /// Missing frames before this cycle (0: continuous).
    mutating func observe(sampleTime: Double, valid: Bool, frames: Int) -> Int {
        guard valid, sampleTime.isFinite, frames > 0 else { expected = nil; return 0 }
        defer { expected = sampleTime + Double(frames) }
        guard let expected else { return 0 }
        let delta = sampleTime - expected
        // 7.3.1 (audit AUD-02, checked): a slip of a frame or a few is clock
        // jitter, not lost audio, and restarting the fade-in on it dipped
        // continuous playback. A gap is at least half a cycle missing; the
        // fade-in after a real gap (silence → signal) stays as it is.
        guard delta >= max(1, Double(frames) / 2) else { return 0 }
        return Int(min(delta, 1_000_000_000).rounded())
    }
}

/// The direct path's 5 ms fades: in at start and after an IO gap, out when
/// the session is stopped deliberately (a mute is a gain change, not a
/// stop). 7.28 (audio review P1-2): an S-curve (smoothstep, as every other
/// fade in AOM) instead of a straight line, and after a gap a hold of silence
/// first: the limiter (and Magic Boost) delay lines still hold audio from
/// before the gap, so the fade starts where the new audio comes out of them.
/// Sample k of a fade-in has gain s((k + 1) / length); a fade-out from full
/// reaches 0 on its `length`th sample. Pure; render thread state.
struct AudioDirectFade: Equatable {
    static func frames(sampleRate: Double) -> Int {
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 48000
        return max(1, Int((rate * 0.005).rounded()))
    }

    /// 0 at 0, 1 at 1, flat at both ends.
    @inline(__always) static func smoothstep(_ x: Float) -> Float {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    let length: Int
    /// 0: silent … `length`: full level.
    private(set) var position = 0
    private(set) var stopping = false
    /// Silent frames left before the fade-in starts.
    private(set) var hold = 0

    init(sampleRate: Double) { length = Self.frames(sampleRate: sampleRate) }

    /// Fade in from silence (start, or the cycle after an IO gap), after
    /// `holdFrames` of silence.
    mutating func restart(holdFrames: Int = 0) {
        guard !stopping else { return }
        position = 0
        hold = max(0, min(holdFrames, 1 << 20))
    }
    /// Fade out from the current level; there is no way back in.
    mutating func stop() { stopping = true; hold = 0 }
    /// Faded out completely after a stop.
    var finished: Bool { stopping && position == 0 }
    var isSteady: Bool { !stopping && hold == 0 && position == length }

    mutating func nextGain() -> Float {
        if stopping { if position > 0 { position -= 1 } }
        else if hold > 0 { hold -= 1; return 0 }
        else if position < length { position += 1 }
        return Self.smoothstep(Float(position) / Float(length))
    }

    mutating func apply(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        guard !isSteady else { return }
        for index in 0..<frames {
            let gain = nextGain()
            left[index] *= gain
            right[index] *= gain
        }
    }
}

/// Which sessions the AirPlay direct path keeps: each one is a 128-frame IO
/// thread on the receiver's clock, so only apps that play hold one. 7.28
/// (audio review P0-2): a muted app holds only its tap. The tap is created
/// `.muted` (not `.mutedWhenTapped`), which silences the app whether or not
/// anything reads it, so a muted app needs no aggregate and no IOProc: it
/// used to keep one running at 375 Hz on the receiver for silence. Unmuting
/// while it plays builds the stream on the same tap, so nothing leaks. Pure.
enum AirPlayDirectPolicy {
    enum Kind: Equatable { case direct, queued, muteOnly }
    enum Decision: Equatable {
        /// No session: eligible to attach (a queued destination: the
        /// existing `needsProcessing` / retry rules still decide).
        case attach
        /// No session and the app is muted: a tap alone.
        case attachMuteOnly
        /// No session and nothing to attach for yet.
        case wait
        case keep
        /// Release a direct session that has been idle too long, or a
        /// mute-only tap the user unmuted while the app is silent.
        case detach
        /// No effect or distinct route remains; hand playback back to macOS.
        case releaseNeutral
        /// The session's kind or device no longer matches its destination.
        case recreate
        /// Mute-only → direct on the same tap (unmuted while playing).
        case upgrade
        /// The user unmuted but the receiver cannot play. Restore native
        /// playback now rather than stranding audio behind a .muted tap.
        case releaseAndWait
        /// Direct → mute-only on the same tap (muted).
        case downgrade
    }

    /// 300 s since 6.3.3 (30 s before). Each reattach builds a new aggregate
    /// on the receiver, and its first half second overloaded (three ~6 ms
    /// gaps at 20:26:23 on 2026-11-18): the crackle heard when pressing play
    /// again after a short pause. A paused app now keeps its stream for five
    /// minutes; a silent one costs one idle IO thread meanwhile.
    static let idleDetachSeconds: TimeInterval = 300

    /// `wantsDirect`: the destination is AirPlay and the direct path is on.
    /// `sameDevice`: a direct session still targets that device's UID and ID.
    static func decide(session: Kind?, wantsDirect: Bool, sameDevice: Bool, playing: Bool, muted: Bool,
                       hasProcessObjects: Bool, idleSeconds: TimeInterval, receiverReady: Bool = true,
                       needsProcessing: Bool = true, neutralReleaseReady: Bool = false) -> Decision {
        if let session {
            switch session {
            case .queued:
                return wantsDirect ? .recreate : .keep
            case .muteOnly:
                // A tap mutes on any device; only leaving the direct path
                // or being unmuted changes it.
                guard wantsDirect else { return .recreate }
                if muted { return .keep }
                guard playing && hasProcessObjects else { return .detach }
                return receiverReady ? .upgrade : .releaseAndWait
            case .direct:
                guard wantsDirect, sameDevice else { return .recreate }
                if muted { return .downgrade }
                if !needsProcessing, neutralReleaseReady { return .releaseNeutral }
                if playing { return .keep }
                return idleSeconds >= idleDetachSeconds ? .detach : .keep
            }
        }
        guard wantsDirect else { return .attach }
        guard hasProcessObjects else { return .wait }
        if muted { return .attachMuteOnly }
        return playing && needsProcessing ? .attach : .wait
    }

    /// 7.38 (HomePod report, phase 1): why a session's path changes, for the
    /// event log (`.pathChange`), so a gap beside it is read as the change's.
    static func reason(for decision: Decision, session: Kind?, wantsDirect: Bool, sameDevice: Bool,
                       needsRebuild: Bool, idleSeconds: TimeInterval) -> String? {
        switch decision {
        case .recreate:
            switch session {
            case .queued?: return "the queued path became direct"
            case .muteOnly?: return "a muted app's tap left the direct path"
            case .direct?:
                if !wantsDirect { return "left the direct path (not an AirPlay destination, or HomePod effects off)" }
                if needsRebuild { return "rebuilt: the receiver's rate, layout or availability changed" }
                return sameDevice ? "rebuilt" : "rebuilt: the app's receiver changed"
            case nil: return nil
            }
        case .detach:
            if session == .muteOnly { return "unmuted while silent: the tap is released" }
            return String(format: "released after %.0f s without playing", max(0, idleSeconds))
        case .releaseNeutral: return "no effects or distinct output: native playback handles this app"
        case .downgrade: return "muted: the stream is released, the tap kept"
        case .upgrade: return "unmuted while playing: the stream is built on the tap"
        case .releaseAndWait: return "unmuted while reconnecting: release the tap for native playback"
        case .attach, .attachMuteOnly, .wait, .keep: return nil
        }
    }
}

/// Control-queue timing only. Neither the schedule nor the clock runs in an IOProc.
struct AirPlayLifecycleTiming {
    let now: () -> TimeInterval
    let after: (TimeInterval, @escaping () -> Void) -> Void

    static let live = Self(now: { ProcessInfo.processInfo.systemUptime },
                           after: { delay, work in DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) })
}

/// Keep the existing Direct path on. Returning a neutral Direct stream to
/// native playback is a separate experiment, absent/off by default.
final class AirPlayDirectNeutralRelease {
    static let enabledKey = "AOMAudioAirPlayNeutralRelease"
    static let settle: TimeInterval = 1

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool == true
    }

    struct Check: Equatable {
        let ticket = UUID()
        let route: AudioOutputTarget
        let generation: UInt64
        let since: TimeInterval
    }

    private let timing: AirPlayLifecycleTiming
    private(set) var pending: Check?
    private var scheduled: UUID?

    init(timing: AirPlayLifecycleTiming = .live) { self.timing = timing }

    func cancel() { pending = nil; scheduled = nil }

    // The actual volume, mute, balance, route and effects setters share this
    // cancellation boundary, even when an effect is turned on and off between sweeps.
    func gainDidChange(_ gain: Float, muted: Bool) {
        if gain != 1 || muted { cancel() }
    }
    func balanceDidChange(_ balance: Float) {
        if balance != 0 { cancel() }
    }
    func processingDidChange() { cancel() }

    /// Return true only after the same verified target stayed neutral for a
    /// full hold. An early wake retains its original deadline.
    func observe(route: AudioOutputTarget?, generation: UInt64?, recheck: @escaping () -> Void) -> Bool {
        guard let route, let generation else { cancel(); return false }
        let now = timing.now()
        if let check = pending, check.route == route, check.generation == generation {
            if now >= check.since + Self.settle { cancel(); return true }
            schedule(check, recheck: recheck)
            return false
        }
        let check = Check(route: route, generation: generation, since: now)
        pending = check
        schedule(check, recheck: recheck)
        return false
    }

    private func schedule(_ check: Check, recheck: @escaping () -> Void) {
        guard pending == check, scheduled != check.ticket else { return }
        scheduled = check.ticket
        timing.after(max(0, check.since + Self.settle - timing.now())) { [weak self] in
            guard let self, self.pending == check, self.scheduled == check.ticket else { return }
            self.scheduled = nil
            guard self.timing.now() >= check.since + Self.settle else {
                self.schedule(check, recheck: recheck)
                return
            }
            recheck()
        }
    }
}

struct AirPlayRetiringTap: Equatable {
    let objectID: AudioObjectID
    let uid: UUID

    enum Identity: Equatable { case exact, gone, unknown }
    enum Result: Equatable { case gone, unconfirmed(OSStatus?) }

    /// Unknown is not absence. Only a positive lookup for our exact UUID can
    /// authorize a destructive retry, even if the numeric ID was recycled.
    func retire(identify: (Self) -> Identity, destroy: (AudioObjectID) -> OSStatus) -> Result {
        switch identify(self) {
        case .gone: return .gone
        case .unknown: return .unconfirmed(nil)
        case .exact:
            let status = destroy(objectID)
            return status == noErr || status == kAudioHardwareBadObjectError ? .gone : .unconfirmed(status)
        }
    }
}

/// Main-control ownership of an experimental handoff. The tap stays fenced
/// after timeout/failed retries; only evidence for the current ticket releases it.
final class AirPlayNeutralTeardowns {
    static let timeout: TimeInterval = 5

    struct Ticket: Equatable {
        let nonce = UUID()
        let pid: pid_t
        let bundleID: String
        let launchedAt: Date?
        let tap: AirPlayRetiringTap
    }
    enum State: Equatable { case pending, timedOut, failed }
    private final class Entry {
        let ticket: Ticket
        let retry: (Ticket, @escaping (AirPlayRetiringTap.Result) -> Void) -> Void
        let changed: (State?) -> Void
        var state = State.pending
        var initialOutstanding = true
        var automaticRetryUsed = false
        var retryID: UUID?
        init(ticket: Ticket, retry: @escaping (Ticket, @escaping (AirPlayRetiringTap.Result) -> Void) -> Void,
             changed: @escaping (State?) -> Void) {
            self.ticket = ticket; self.retry = retry; self.changed = changed
        }
    }
    private let timing: AirPlayLifecycleTiming
    private var entries: [pid_t: Entry] = [:]
    var pids: Set<pid_t> { Set(entries.keys) }

    init(timing: AirPlayLifecycleTiming = .live) { self.timing = timing }

    func begin(pid: pid_t, bundleID: String, launchedAt: Date?, tap: AirPlayRetiringTap,
               retry: @escaping (Ticket, @escaping (AirPlayRetiringTap.Result) -> Void) -> Void,
               changed: @escaping (State?) -> Void) -> Ticket? {
        guard entries[pid] == nil else { return nil }
        let ticket = Ticket(pid: pid, bundleID: bundleID, launchedAt: launchedAt, tap: tap)
        let entry = Entry(ticket: ticket, retry: retry, changed: changed)
        entries[pid] = entry
        atTimeout(deadline: timing.now() + Self.timeout, ticket: ticket) { [weak self] entry in
            guard let self, !entry.automaticRetryUsed else { return }
            if entry.initialOutstanding { self.update(entry, .timedOut) }
            self.startRetry(entry)
        }
        return ticket
    }

    func state(pid: pid_t, bundleID: String) -> State? {
        guard let entry = entries[pid], entry.ticket.bundleID == bundleID else { return nil }
        return entry.state
    }

    func blocks(pid: pid_t) -> Bool { entries[pid] != nil }

    @discardableResult
    func finish(_ ticket: Ticket, result: AirPlayRetiringTap.Result) -> Bool {
        guard let entry = entries[ticket.pid], entry.ticket == ticket, entry.initialOutstanding else { return false }
        entry.initialOutstanding = false
        apply(result, to: entry)
        return true
    }

    /// Reconnect only retries the same old tap. It never bypasses the fence.
    @discardableResult
    func reconnect(pid: pid_t, bundleID: String) -> Bool {
        guard let entry = entries[pid], entry.ticket.bundleID == bundleID else { return false }
        // Once retirement has reported a timeout or failure, a retry can be
        // queued even if the original completion was never delivered. The
        // teardown worker is serial and revalidates the old tap's UID.
        if !entry.initialOutstanding || entry.state != .pending { startRetry(entry) }
        return true
    }

    func remove(terminated pids: Set<pid_t>) {
        for pid in pids { entries[pid] = nil }
    }

    func removeTerminated(pid: pid_t, bundleID: String, launchedAt: Date?) {
        guard let ticket = entries[pid]?.ticket, ticket.bundleID == bundleID,
              let launchedAt, ticket.launchedAt == launchedAt else { return }
        entries[pid] = nil
    }

    private func startRetry(_ entry: Entry) {
        guard entries[entry.ticket.pid] === entry, entry.retryID == nil else { return }
        let ticket = entry.ticket, retryID = UUID()
        entry.automaticRetryUsed = true
        entry.retryID = retryID
        atTimeout(deadline: timing.now() + Self.timeout, ticket: ticket) { [weak self] entry in
            guard entry.retryID == retryID else { return }
            self?.update(entry, .timedOut)
        }
        entry.retry(ticket) { [weak self] result in
            guard let self, let entry = self.entries[ticket.pid], entry.ticket == ticket,
                  entry.retryID == retryID else { return }
            entry.retryID = nil
            self.apply(result, to: entry)
        }
    }

    private func apply(_ result: AirPlayRetiringTap.Result, to entry: Entry) {
        if result == .gone {
            entries[entry.ticket.pid] = nil
            entry.changed(nil)
        } else {
            update(entry, .failed)
        }
    }

    private func update(_ entry: Entry, _ state: State) {
        guard entries[entry.ticket.pid] === entry, entry.state != state else { return }
        entry.state = state
        entry.changed(state)
    }

    private func atTimeout(deadline: TimeInterval, ticket: Ticket, action: @escaping (Entry) -> Void) {
        timing.after(max(0, deadline - timing.now())) { [weak self] in
            guard let self, let entry = self.entries[ticket.pid], entry.ticket == ticket else { return }
            guard self.timing.now() >= deadline else {
                self.atTimeout(deadline: deadline, ticket: ticket, action: action)
                return
            }
            action(entry)
        }
    }
}

/// A direct stream's counters as read once by the control path, and their
/// diagnostics JSON (`captures.<pid>` in audio-health.json). Pure.
/// 7.6 (Codex AUD-01): what a direct output gap looked like from the
/// IOProc, so the next crackle report can be told apart. Measured, not
/// guessed: the callback's entry time against the one before, and whether
/// the tap delivered a whole cycle.
enum AirPlayGapCause: UInt64, Equatable {
    /// The callback came over 1.5 cycles after the previous one: the thread
    /// woke late (scheduling, load) before AOM did any work.
    case lateEntry = 1
    /// On time, but the app's tap delivered less than a cycle.
    case inputShort = 2
    /// On time with a whole input: the output clock itself jumped.
    case clockJump = 3

    var label: String {
        switch self {
        case .lateEntry: return "late callback"
        case .inputShort: return "app's audio came short"
        case .clockJump: return "output clock jumped"
        }
    }

    /// Pure: the cause from the entry interval (0: no previous callback) and the tap's frames.
    static func classify(intervalTicks: UInt64, periodTicks: UInt64, inputFrames: Int, frames: Int) -> AirPlayGapCause {
        if intervalTicks > 0, periodTicks > 0, intervalTicks * 2 > periodTicks * 3 { return .lateEntry }
        if inputFrames < frames { return .inputShort }
        return .clockJump
    }

    /// Pure: which of the eight entry-interval bins (× the cycle: ≤1.1, ≤1.25,
    /// ≤1.5, ≤2, ≤3, ≤5, ≤10, more) an interval falls in.
    /// Literal comparisons: no static array touched on the IO thread (its
    /// first read would take a lock and allocate; Gemini 7.6 review).
    static func bin(intervalTicks: UInt64, periodTicks: UInt64) -> Int {
        guard periodTicks > 0 else { return 0 }
        let ratio = Double(intervalTicks) / Double(periodTicks)
        if ratio <= 1.1 { return 0 }
        if ratio <= 1.25 { return 1 }
        if ratio <= 1.5 { return 2 }
        if ratio <= 2 { return 3 }
        if ratio <= 3 { return 4 }
        if ratio <= 5 { return 5 }
        if ratio <= 10 { return 6 }
        return 7
    }

    static let binLabels = ["≤1.1", "≤1.25", "≤1.5", "≤2", "≤3", "≤5", "≤10", ">10"]
}

struct AirPlayDirectCounters: Equatable {
    var callbacks: UInt64 = 0
    var frames: UInt64 = 0
    var capturedFrames: UInt64 = 0
    var ioGaps: UInt64 = 0
    var ioGapFrames: UInt64 = 0
    var overloads: UInt64 = 0
    var costTicks: UInt64 = 0
    var costCycles: UInt64 = 0
    var costMaxTicks: UInt64 = 0
    var secondsPerTick: Double = 1e-9
    var bufferFrames: UInt64 = 0
    var configuredIOFrames = 0
    var oversizedCycles: UInt64 = 0
    var sampleRate: Double = 48000
    var peak: Float = 0
    var wired = false
    /// 7.28: the mixer's and the limiter's buffers are wired too.
    var dspWired = false
    /// 7.6 (Codex AUD-01).
    var lateEntries: UInt64 = 0
    var slowCycles: UInt64 = 0
    var inputShortCycles: UInt64 = 0
    var inputMissingCycles: UInt64 = 0
    var gapsLateEntry: UInt64 = 0
    var gapsInputShort: UInt64 = 0
    var gapsClockJump: UInt64 = 0
    var entryBins: [UInt64] = []
    var entryMaxTicks: UInt64 = 0

    private func micros(_ ticks: Double) -> Double { (ticks * secondsPerTick * 10_000_000).rounded() / 10 }

    var json: [String: Any] {
        ["direct": true,
         "callbacks": callbacks,
         "frames": frames,
         "capturedFrames": capturedFrames,
         "ioGaps": ioGaps,
         "ioGapFrames": ioGapFrames,
         "overloads": overloads,
         "renderCostMeanMicros": costCycles == 0 ? 0.0 : micros(Double(costTicks) / Double(costCycles)),
         "renderCostMaxMicros": micros(Double(costMaxTicks)),
         "bufferFrames": bufferFrames,
         "configuredIOFrames": configuredIOFrames,
         "oversizedCycles": oversizedCycles,
         "sampleRate": sampleRate,
         "peak": peak.isFinite ? Double(peak) : 0,
         "wired": wired,
         "dspWired": dspWired,
         "lateCallbacks": lateEntries,
         "slowCycles": slowCycles,
         "inputShortCycles": inputShortCycles,
         "inputMissingCycles": inputMissingCycles,
         "gapCauses": ["lateCallback": gapsLateEntry, "inputShort": gapsInputShort, "clockJump": gapsClockJump],
         "callbackIntervalCycles": Dictionary(uniqueKeysWithValues: zip(AirPlayGapCause.binLabels, entryBins.count == 8 ? entryBins : Array(repeating: 0, count: 8))),
         "callbackIntervalMaxMicros": micros(Double(entryMaxTicks))]
    }
}

/// One app on an AirPlay receiver through a single clock: its muted process
/// tap and the AirPlay device in one private aggregate (the device is the
/// clock, the tap is drift-compensated to it), and one IOProc that runs the
/// app's chain from the tap's input straight into the device's output, then
/// the network bus's −1 dBTP limiter. No queue, resampler, mix thread or
/// shared sender. The aggregate and the tap belong to the engine's session;
/// this object owns the IOProc, its buffers and its counters.
final class AirPlayDirectStream: AppAudioActivitySource {
    static let enabledKey = "AOMAudioAirPlayDirect"
    /// Absent: on. False keeps the queued bridge path (A/B measurement).
    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Frames one cycle may carry (the AirPlay device runs 128).
    static let capacity = 16384
    /// How long a deliberate stop waits for the fade-out before stopping IO.
    static let stopFadeTimeout: TimeInterval = 0.03

    enum SetupError: Error { case format, start(OSStatus) }

    let aggregateID: AudioObjectID
    let deviceID: AudioDeviceID
    let deviceUID: String
    let sampleRate: Double
    let ioFrames: Int
    /// The tap's first buffer in the aggregate's input buffer list.
    let inputBufferOffset: Int
    private let requiresPlanarPair: Bool
    let eventName: String
    /// The IOProc's ring (producer: the IO thread only).
    let events = AudioEventRing(capacity: 64)
    /// 7.38 (HomePod report, phase 1): the receiver (a hash of its UID, no
    /// name), this stream's session number, and how long after a cycle its
    /// audio leaves the receiver as the device reports it (0: no report).
    let receiverKey: String
    let session: UInt64
    let outputLatency: TimeInterval
    private static let sessionNumbers = AudioAtomicCounter()

    private let mixer: MixerBox
    private let limiter: AudioLookaheadLimiter
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private let wired: (left: Bool, right: Bool)
    private let scratch: UnsafeMutableAudioBufferListPointer
    // IO thread only.
    private var gapDetector = AudioIOGapDetector()
    private var fade: AudioDirectFade
    // 7.38 (HomePod report, phase 1), IO thread only: a gap found this cycle,
    // pushed as one `.gapContext` record when the cycle ends (with its own
    // render time), and the cycle before's render time. Numbers only.
    private var gapPending = false
    private var gapWord: UInt64 = 0
    private var gapInputFrames = 0
    private var gapFrames = 0
    private var gapRenderBeforeMicros: UInt64 = 0
    private var previousCostTicks: UInt64 = 0

    private let callbacks = AudioAtomicCounter()
    private let framesRendered = AudioAtomicCounter()
    private let framesCaptured = AudioAtomicCounter()
    private let lastCallbackTick = AudioAtomicCounter()
    /// 7.1 (Codex audio review): the last cycle whose tap buffer was there,
    /// silent or not. Output callbacks alone used to count as capturing, so a
    /// tap that stopped delivering (no buffer, zero bytes) while the IOProc
    /// ran looked healthy — and the muted tap kept the app silent.
    private let lastInputTick = AudioAtomicCounter()
    private let ioGaps = AudioAtomicCounter()
    private let ioGapFrames = AudioAtomicCounter()
    private let overloadCapture: AudioHALOverloadCapture
    private var overloadSubscription: AudioHALOverloadSubscription?
    private var overloads: AudioAtomicCounter { overloadCapture.count }
    private let costTicks = AudioAtomicCounter()
    private let costMaxTicks = AudioAtomicCounter()
    private let costCycles = AudioAtomicCounter()
    private let bufferFrames: AudioAtomicCounter
    private let oversizedCycles = AudioAtomicCounter()
    private let peakBits = AudioAtomicCounter()
    private let stopRequested = AudioAtomicCounter()
    private let fadedOut = AudioAtomicCounter()
    private let reconfigured = AudioAtomicCounter()
    /// 7.6 (Codex AUD-01): entry timing and input completeness, atomics only.
    private let lastEntryTick = AudioAtomicCounter()
    private let lateEntries = AudioAtomicCounter()
    private let slowCycles = AudioAtomicCounter()
    private let inputShortCycles = AudioAtomicCounter()
    private let inputMissingCycles = AudioAtomicCounter()
    private let gapsLateEntry = AudioAtomicCounter()
    private let gapsInputShort = AudioAtomicCounter()
    private let gapsClockJump = AudioAtomicCounter()
    private let entryMaxTicks = AudioAtomicCounter()
    private let entryBins: [AudioAtomicCounter] = (0..<8).map { _ in AudioAtomicCounter() }
    /// Ticks per output frame (set at init; the cycle length is frames × this).
    private let ticksPerFrame: Double
    private let secondsPerTick: Double

    private var procID: AudioDeviceIOProcID?
    private var retainsCode = false
    /// 7.28 (audio review P0-1): the bridge held a latency-critical activity
    /// while it ran; the direct path held none, so App Nap and timer
    /// coalescing could slow AOM (a menu bar app with no window open) while
    /// a HomePod played through it.
    private let napGuard = AirPlayNapGuard(reason: "AirPlay direct stream (realtime audio)")
    private let queue: DispatchQueue
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    /// On the AirPlay device itself, not the aggregate (its availability).
    private var deviceListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    /// The nominal rate or stream layout changed: the engine rebuilds the session.
    var needsRebuild: Bool { reconfigured.load() != 0 }

    /// Validates the aggregate's streams and creates (does not start) the
    /// IOProc. `onReconfigure` runs on a private queue.
    init(aggregateID: AudioObjectID, device: AudioOutputDevice, mixer: MixerBox, eventName: String,
         onReconfigure: @escaping () -> Void) throws {
        self.aggregateID = aggregateID
        deviceID = device.id
        deviceUID = device.uid
        receiverKey = AudioReceiverKey.make(uid: device.uid)
        let callbackFrames = AudioAtomicCounter()
        bufferFrames = callbackFrames
        overloadCapture = AudioHALOverloadCapture(ioFrames: callbackFrames)
        session = Self.sessionNumbers.add()
        self.eventName = eventName
        self.mixer = mixer
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        secondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        let rate = Self.float64(aggregateID, kAudioDevicePropertyNominalSampleRate) ?? 0
        ticksPerFrame = rate > 0 ? 1 / rate / secondsPerTick : 0
        let inputs = Self.channelsPerBuffer(aggregateID, scope: kAudioObjectPropertyScopeInput)
        let deviceInputs = Self.channelsPerBuffer(device.id, scope: kAudioObjectPropertyScopeInput)
        let outputs = Self.channelsPerBuffer(aggregateID, scope: kAudioObjectPropertyScopeOutput)
        // The aggregate lists its sub-device's input streams first, then the
        // tap's. A stereo mixdown tap is one interleaved buffer or two mono.
        let offset = deviceInputs.count
        guard rate.isFinite, (8000...384000).contains(rate), inputs.count > offset,
              (1...2).contains(inputs[offset]), outputs.reduce(0, +) > 0,
              Self.outputsAreFloat32(aggregateID) else { throw SetupError.format }
        sampleRate = rate
        outputLatency = Self.reportedLatency(device: device.id, rate: rate)
        inputBufferOffset = offset
        requiresPlanarPair = inputs[offset] == 1 && inputs.count > offset + 1
        ioFrames = Int(Self.uint32(aggregateID, kAudioDevicePropertyBufferFrameSize) ?? 0)
        fade = AudioDirectFade(sampleRate: rate)
        limiter = AudioLookaheadLimiter(sampleRate: rate, ceiling: AppAudioRenderBus.networkCeiling, truePeak: true,
                                        releaseSeconds: AppAudioRenderBus.networkRelease)
        left = .allocate(capacity: Self.capacity); left.initialize(repeating: 0, count: Self.capacity)
        right = .allocate(capacity: Self.capacity); right.initialize(repeating: 0, count: Self.capacity)
        wired = (AudioRealtimeMemory.wire(left, count: Self.capacity), AudioRealtimeMemory.wire(right, count: Self.capacity))
        scratch = AudioBufferList.allocate(maximumBuffers: 2)
        scratch[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: UnsafeMutableRawPointer(left))
        scratch[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: UnsafeMutableRawPointer(right))
        queue = DispatchQueue(label: "com.kyw.allofmacos.audio.direct.\(aggregateID)", qos: .userInitiated)
        mixer.leftOutputChannel = 0
        mixer.rightOutputChannel = 1
        mixer.usesNetworkDynamics = true
        var created: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&created, aggregateID, nil) { [self] _, input, _, output, outputTime in
            render(input: input, output: output, outputTime: outputTime)
        }
        // A throw from here on still runs deinit, which frees the buffers.
        guard status == noErr, let created else { throw SetupError.start(status) }
        procID = created
        addListeners(onReconfigure: onReconfigure)
        // 7.12: the code the IO thread runs stays resident while a HomePod plays.
        retainsCode = AudioRealtimeMemory.retainCode()
        // 7.28 (audio review P0-3): and so do the buffers it works in.
        mixer.wireBuffers()
        limiter.wireBuffers()
    }

    deinit {
        releaseBuffers()
    }

    private func releaseBuffers() {
        if retainsCode { AudioRealtimeMemory.releaseCode() }
        AudioRealtimeMemory.unwire(left, count: Self.capacity, wired: wired.left)
        AudioRealtimeMemory.unwire(right, count: Self.capacity, wired: wired.right)
        left.deallocate(); right.deallocate()
        free(scratch.unsafeMutablePointer)
    }

    func start() -> OSStatus {
        guard let procID else { return kAudioHardwareNotRunningError }
        let status = AudioDeviceStart(aggregateID, procID)
        if status == noErr {
            napGuard.acquire()
        }
        return status
    }

    /// Deliberate stop (any thread but main): fade out over 5 ms, wait for it
    /// up to `stopFadeTimeout`, then stop IO and destroy the IOProc. The
    /// caller destroys the aggregate and the tap afterwards.
    func stop() {
        guard let procID else { return }
        stopRequested.store(1)
        overloadCapture.disarm()
        let deadline = Date().addingTimeInterval(Self.stopFadeTimeout)
        while fadedOut.load() == 0 && Date() < deadline { usleep(1000) }
        AudioDeviceStop(aggregateID, procID)
        AudioDeviceDestroyIOProcID(aggregateID, procID)
        self.procID = nil
        napGuard.release()
        for (address, block) in listeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(aggregateID, &address, queue, block)
        }
        listeners.removeAll()
        overloadSubscription?.remove()
        overloadSubscription = nil
        for (address, block) in deviceListeners {
            var address = address
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, queue, block)
        }
        deviceListeners.removeAll()
    }

    private func addListeners(onReconfigure: @escaping () -> Void) {
        let changes: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
            (kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal),
            (kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput),
            (kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)]
        for (selector, scope) in changes {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self, self.stopRequested.load() == 0 else { return }
                self.reconfigured.store(1)
                onReconfigure()
            }
            if AudioObjectAddPropertyListenerBlock(aggregateID, &address, queue, block) == noErr {
                listeners.append((address, block))
            }
        }
        // The HAL's report of an IO cycle that missed its deadline. Logged
        // and counted; an isolated overload is left alone (no fuse here).
        overloadSubscription = AudioHALOverloadSubscription(capture: overloadCapture, source: AudioHALOverloadSource(
            objectID: aggregateID, outputID: deviceID, outputUID: deviceUID, scope: .privateAggregate,
            objectUID: AudioHALOverloadDiagnostics.uid(aggregateID), streamSession: session, legacyReceiver: receiverKey))
        // 6.5: the receiver itself dropping (HomePod asleep, out of range,
        // reconnecting) rebuilds at once instead of after the 5 s watchdog,
        // so the app's own playback is not held muted meanwhile.
        var alive = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let name = eventName, receiver = receiverKey, session = self.session
        let aliveBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.stopRequested.load() == 0 else { return }
            AudioEventLog.shared.record(.outputStopped, source: name, receiver: receiver, session: session,
                                        detail: "AirPlay receiver availability changed")
            self.reconfigured.store(1)
            onReconfigure()
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &alive, queue, aliveBlock) == noErr {
            deviceListeners.append((alive, aliveBlock))
        }
    }

    // MARK: IO thread

    /// One cycle. No allocation, no lock it waits for (the mixer only
    /// try-locks), no logging: atomics and preallocated buffers.
    private func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>,
                        outputTime: UnsafePointer<AudioTimeStamp>) {
        let start = mach_absolute_time()
        callbacks.add()
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        var outputChannels = 0
        var frames = Int.max
        for buffer in outputs {
            let width = Int(buffer.mNumberChannels)
            guard width > 0, buffer.mData != nil else { continue }
            outputChannels += width
            frames = min(frames, Int(buffer.mDataByteSize) / (4 * width))
        }
        guard outputChannels > 0, frames != .max, frames > 0 else {
            Self.silence(outputs)
            peakBits.store(0)
            return
        }
        bufferFrames.store(UInt64(frames))
        // 7.6 (Codex AUD-01): when this callback came, against the one before.
        let previousEntry = lastEntryTick.load()
        lastEntryTick.store(start)
        let interval = previousEntry > 0 && start > previousEntry ? start - previousEntry : 0
        let periodTicks = UInt64(Double(frames) * ticksPerFrame)
        if interval > 0, periodTicks > 0 {
            entryBins[AirPlayGapCause.bin(intervalTicks: interval, periodTicks: periodTicks)].add()
            entryMaxTicks.raise(to: interval)
            if interval * 2 > periodTicks * 3 { lateEntries.add() }
        }
        let tap = AudioTapInput(input, offset: inputBufferOffset, requiresPlanarPair: requiresPlanarPair)
        let inputFrames = tap?.frames ?? 0
        if inputFrames == 0 { inputMissingCycles.add() } else if inputFrames < frames { inputShortCycles.add() }
        let stamp = outputTime.pointee
        let missing = gapDetector.observe(sampleTime: stamp.mSampleTime,
                                          valid: stamp.mFlags.contains(.sampleTimeValid), frames: frames)
        if missing > 0 {
            ioGaps.add()
            ioGapFrames.add(UInt64(missing))
            let cause = AirPlayGapCause.classify(intervalTicks: interval, periodTicks: periodTicks, inputFrames: inputFrames, frames: frames)
            switch cause {
            case .lateEntry: gapsLateEntry.add()
            case .inputShort: gapsInputShort.add()
            case .clockJump: gapsClockJump.add()
            }
            let intervalMicros = microseconds(interval)
            events.push(.gapCause, value: cause.rawValue, extra: intervalMicros, host: start)
            // The real output sample time, or "unknown" (the event used to
            // read "device sample time 0" for every direct gap).
            let valid = stamp.mFlags.contains(.sampleTimeValid) && stamp.mSampleTime.isFinite && stamp.mSampleTime >= 0
            events.push(.cycleGap, value: UInt64(missing),
                        extra: valid ? UInt64(min(stamp.mSampleTime, 9.0e15)) : AudioEventRing.unknownSampleTime, host: start)
            // 7.38 (HomePod report, phase 1): what surrounded it — the tap's
            // frames, the cycle before's render time and whether it was
            // silent — pushed with this cycle's render time when it ends.
            gapWord = AudioGapContext.packGap(missingFrames: missing, intervalMicros: intervalMicros, cause: cause.rawValue,
                                              silentBefore: peakBits.load() == 0, sampleTimeValid: valid)
            gapInputFrames = inputFrames
            gapFrames = frames
            gapRenderBeforeMicros = microseconds(previousCostTicks)
            gapPending = true
            // 7.28 (audio review P1-2): the limiter's delay line still holds
            // audio from before the gap; it is emptied, and the fade-in waits
            // until the new audio leaves it (and Magic Boost's, when on).
            limiter.reset()
            fade.restart(holdFrames: limiter.latencyFrames + mixer.chainLatencyFrames)
        }
        if stopRequested.load() != 0 { fade.stop() }
        guard frames <= Self.capacity, !fade.finished else {
            if frames > Self.capacity { oversizedCycles.add() }
            if fade.finished { fadedOut.store(1) }
            Self.silence(outputs)
            finishCycle(start: start, frames: 0)
            return
        }
        scratch[0].mDataByteSize = UInt32(frames * 4)
        scratch[1].mDataByteSize = UInt32(frames * 4)
        // Only complete frames count. A live left plane and an empty right
        // used to keep the watchdog satisfied while the mixer emitted silence.
        if inputFrames > 0 {
            framesCaptured.add(UInt64(inputFrames))
            lastInputTick.store(start)
        }
        Mixer.mix(input: tap, frames: frames, output: scratch.unsafeMutablePointer, box: mixer)
        limiter.process(left: left, right: right, frames: frames)
        fade.apply(left: left, right: right, frames: frames)
        if fade.finished { fadedOut.store(1) }
        var peak: Float = 0
        var channel = 0
        for buffer in outputs {
            let width = Int(buffer.mNumberChannels)
            guard width > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = min(frames, Int(buffer.mDataByteSize) / (4 * width))
            for frame in 0..<count {
                let l = left[frame].isFinite ? left[frame] : 0
                let r = right[frame].isFinite ? right[frame] : 0
                if channel == 0 { peak = max(peak, max(abs(l), abs(r))) }
                for slot in 0..<width {
                    let target = channel + slot
                    data[frame * width + slot] = outputChannels == 1 ? (l + r) * 0.5 : (target == 0 ? l : (target == 1 ? r : 0))
                }
            }
            // During a layout change planes can differ in length. Never
            // leave old output bytes beyond the common frame count.
            let used = count * width * MemoryLayout<Float>.stride
            if used < Int(buffer.mDataByteSize) {
                memset(UnsafeMutableRawPointer(data) + used, 0, Int(buffer.mDataByteSize) - used)
            }
            channel += width
        }
        peakBits.store(UInt64(peak.bitPattern))
        finishCycle(start: start, frames: frames)
    }

    @inline(__always)
    private func finishCycle(start: UInt64, frames: Int) {
        if frames > 0 { framesRendered.add(UInt64(frames)) }
        let end = mach_absolute_time()
        lastCallbackTick.store(end)
        let cost = end &- start
        costTicks.add(cost)
        costCycles.add()
        costMaxTicks.raise(to: cost)
        // The work itself took longer than the cycle (AUD-01: "after entry").
        if frames > 0, ticksPerFrame > 0, Double(cost) > Double(frames) * ticksPerFrame { slowCycles.add() }
        // 7.38 (HomePod report, phase 1): the gap this cycle found, with this
        // cycle's own render time: one record, numbers only.
        if gapPending {
            gapPending = false
            events.push(.gapContext, value: gapWord,
                        extra: AudioGapContext.packCycle(inputFrames: gapInputFrames, frames: gapFrames,
                                                         renderBeforeMicros: gapRenderBeforeMicros,
                                                         renderAfterMicros: microseconds(cost)),
                        host: start)
        }
        previousCostTicks = cost
    }

    /// Host ticks as whole microseconds (IO thread: arithmetic only).
    @inline(__always)
    private func microseconds(_ ticks: UInt64) -> UInt64 {
        UInt64(min(Double(ticks) * secondsPerTick * 1_000_000, 1e15))
    }

    private static func silence(_ outputs: UnsafeMutableAudioBufferListPointer) {
        for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
    }

    // MARK: Control side

    /// Capturing: a tap buffer in the last 0.25 s. Rendering: a callback in
    /// the last 0.25 s. 7.1: two facts — the IOProc can keep running on the
    /// device clock while the tap delivers nothing, which the watchdog must
    /// see as a capture failure (it restores native playback after 5 s).
    var activity: (captured: UInt64, rendered: UInt64, peak: Float, recent: Bool, rendering: Bool) {
        let now = mach_absolute_time()
        let rendering = Self.isRecent(lastCallbackTick.load(), now: now, secondsPerTick: secondsPerTick)
        let capturing = Self.isRecent(lastInputTick.load(), now: now, secondsPerTick: secondsPerTick)
        return (framesCaptured.load(), framesRendered.load(),
                Float(bitPattern: UInt32(truncatingIfNeeded: peakBits.load())), capturing, rendering)
    }

    /// Pure: a tick within the last 0.25 s.
    static func isRecent(_ tick: UInt64, now: UInt64, secondsPerTick: Double) -> Bool {
        tick > 0 && now >= tick && Double(now &- tick) * secondsPerTick < 0.25
    }

    var statistics: [String: Any] {
        AirPlayDirectCounters(
            callbacks: callbacks.load(), frames: framesRendered.load(), capturedFrames: framesCaptured.load(),
            ioGaps: ioGaps.load(), ioGapFrames: ioGapFrames.load(), overloads: overloads.load(),
            costTicks: costTicks.load(), costCycles: costCycles.load(), costMaxTicks: costMaxTicks.load(),
            secondsPerTick: secondsPerTick, bufferFrames: bufferFrames.load(), configuredIOFrames: ioFrames,
            oversizedCycles: oversizedCycles.load(), sampleRate: sampleRate,
            peak: Float(bitPattern: UInt32(truncatingIfNeeded: peakBits.load())), wired: wired.left && wired.right,
            dspWired: mixer.buffersWired && limiter.buffersWired && mixer.eqWired,
            lateEntries: lateEntries.load(), slowCycles: slowCycles.load(), inputShortCycles: inputShortCycles.load(),
            inputMissingCycles: inputMissingCycles.load(), gapsLateEntry: gapsLateEntry.load(), gapsInputShort: gapsInputShort.load(),
            gapsClockJump: gapsClockJump.load(), entryBins: entryBins.map { $0.load() }, entryMaxTicks: entryMaxTicks.load()).json
    }

    var eventCounters: [String: UInt64] {
        ["app.direct.callbacks": callbacks.load(), "app.direct.ioGaps": ioGaps.load(),
         "app.direct.ioGapFrames": ioGapFrames.load(), "app.direct.overloads": overloads.load()]
    }

    // MARK: HAL reads (control thread, at setup)

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func float64(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Double? {
        var property = address(selector); var value: Float64 = 0; var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var property = address(selector); var value: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// 7.38 (HomePod report, phase 1): how long after a cycle its audio
    /// leaves the device, as the device reports it — its latency, safety
    /// offset, first output stream's latency and one IO buffer — in seconds;
    /// 0 when it reports none. Control thread, at setup.
    static func reportedLatency(device: AudioDeviceID, rate: Double) -> TimeInterval {
        guard rate.isFinite, rate > 0 else { return 0 }
        func frames(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt64 {
            var property = address(selector, scope: scope)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr ? UInt64(value) : 0
        }
        let output = kAudioObjectPropertyScopeOutput
        var total = frames(device, kAudioDevicePropertyLatency, output)
        total += frames(device, kAudioDevicePropertySafetyOffset, output)
        total += frames(device, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal)
        var streamsAddress = address(kAudioDevicePropertyStreams, scope: output)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(device, &streamsAddress, 0, nil, &size) == noErr,
           size >= UInt32(MemoryLayout<AudioStreamID>.size) {
            var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
            if AudioObjectGetPropertyData(device, &streamsAddress, 0, nil, &size, &streams) == noErr, let first = streams.first {
                total += frames(first, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal)
            }
        }
        return Double(total) / rate
    }

    /// Channels of each buffer in an object's stream configuration (empty:
    /// none, or the read failed).
    static func channelsPerBuffer(_ object: AudioObjectID, scope: AudioObjectPropertyScope) -> [Int] {
        var property = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &property, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return [] }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, raw) == noErr else { return [] }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.map { Int($0.mNumberChannels) }
    }

    /// Every output stream's virtual format is native-endian Float32 PCM,
    /// what the IOProc writes.
    private static func outputsAreFloat32(_ object: AudioObjectID) -> Bool {
        var property = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &property, 0, nil, &size) == noErr, size > 0 else { return false }
        var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &streams) == noErr, !streams.isEmpty else { return false }
        return streams.allSatisfy { stream in
            var formatAddress = address(kAudioStreamPropertyVirtualFormat)
            var format = AudioStreamBasicDescription()
            var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            guard AudioObjectGetPropertyData(stream, &formatAddress, 0, nil, &formatSize, &format) == noErr else { return false }
            return format.mFormatID == kAudioFormatLinearPCM && format.mFormatFlags & kAudioFormatFlagIsFloat != 0 &&
                format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 && format.mBitsPerChannel == 32
        }
    }

}
