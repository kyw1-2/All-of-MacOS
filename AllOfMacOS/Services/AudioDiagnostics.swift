import AOMCore
import Foundation
import AOMMenuBarNative
import Darwin

/// Opt-in local counters only: never records sample audio. Encoding takes
/// place on control; bounded atomic file replacement happens off the UI queue.
enum AudioDiagnostics {
    private static let writer = DispatchQueue(label: "com.kyw.aom.audio.diagnostics", qos: .utility)
    /// `defaults write com.kyw.allofmacos AOMAudioDiagnosticsResetAt -float $(date +%s)`
    /// resets the "since last reset" counters (3.3.3, A03); read on each write.
    static let resetRequestKey = "AOMAudioDiagnosticsResetAt"
    private nonisolated(unsafe) static var appliedResetRequest: Double = 0

    /// The file's content (pure apart from the log it reads).
    static func payload(captures: [String: [String: Any]], outputs: [String: [String: Any]],
                        control: [String: Double] = [:],
                        log: AudioEventLog = .shared, now: Date = Date()) -> [String: Any] {
        let snapshot = log.snapshot()
        var object: [String: Any] = ["timestamp": now.timeIntervalSince1970,
                "sourceRevision": Bundle.main.object(forInfoDictionaryKey: "AOMSourceRevision") as? String ?? "test",
                "captures": captures, "outputs": outputs,
                // 3.3.3 (A03): the last 200 events with wall-clock times, and
                // counters that survive output and session restarts.
                "events": snapshot.events.map { $0.json },
                "eventsLost": snapshot.lost,
                "sinceReset": ["resetAt": AudioEventLog.Event.timeString(snapshot.resetAt),
                               "seconds": (now.timeIntervalSince(snapshot.resetAt) * 10).rounded() / 10,
                               "counters": snapshot.sinceReset],
                // 7.38 (HomePod report, phases 1–2): the direct gaps as incidents
                // per receiver, the gaps set aside (silence, not playing, route
                // changes, clock resets), and stable-mode proposals, never applied.
                "incidents": snapshot.grouping.incidents.map(\.json),
                "gapsSetAside": snapshot.grouping.setAsideJSON,
                "stableModeProposals": snapshot.proposals.map(\.json)]
        // Audio control timings since reset: gather mean, worst main-thread apply.
        for (key, value) in control { object[key] = value }
        return object
    }

    /// 3.4.43: the sync runs every second while audio is captured, and each
    /// write serialised up to 200 events and replaced the file with an fsync.
    /// A reset request still writes at once.
    static let minimumWriteInterval: TimeInterval = 5
    private nonisolated(unsafe) static var lastWriteAt: TimeInterval = -.infinity

    static func shouldWrite(now: TimeInterval, lastWrite: TimeInterval, resetRequested: Bool) -> Bool {
        resetRequested || now - lastWrite >= minimumWriteInterval
    }

    /// Lets the caller skip collecting statistics nobody will write.
    static var isWriteDue: Bool {
        shouldWrite(now: ProcessInfo.processInfo.systemUptime, lastWrite: lastWriteAt,
                    resetRequested: isResetRequested)
    }

    /// A reset request the next write will apply; callers reset their own
    /// "since reset" numbers before collecting them.
    static var isResetRequested: Bool {
        UserDefaults.standard.double(forKey: resetRequestKey) > appliedResetRequest
    }

    static func write(captures: [String: [String: Any]], outputs: [String: [String: Any]],
                      control: [String: Double] = [:]) {
        let request = UserDefaults.standard.double(forKey: resetRequestKey)
        let resetRequested = request > appliedResetRequest
        let now = ProcessInfo.processInfo.systemUptime
        guard shouldWrite(now: now, lastWrite: lastWriteAt, resetRequested: resetRequested) else { return }
        lastWriteAt = now
        if resetRequested {
            appliedResetRequest = request
            AudioEventLog.shared.resetCounters()
        }
        let object = payload(captures: captures, outputs: outputs, control: control)
        // 7.28 (audio review P1-1): serialized on the writer queue, not on
        // main inside the audio control apply.
        writer.async {
            guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
            let directory = AOMSupportDirectory.folder("Diagnostics")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                try data.write(to: directory.appendingPathComponent("audio-health.json"), options: .atomic)
            } catch { /* Optional diagnostics must never interrupt playback. */ }
        }
    }
}

/// What the event log records (3.3.3, A03). New kinds go at the end: the raw
/// values are what the realtime rings carry.
enum AudioEventKind: UInt64, CaseIterable {
    case cycleGap = 1, trim, underrun, clear, dropped, limiterEngaged, limiterReleased, overload,
         reconfiguration, bufferSize, formatNotice, outputStarted, outputStopped, outputFailed,
         defaultOutputChanged, deviceListChanged, tapAttached, tapDetached, tapRewrite, outputMoved,
         handover, mixLate, countersReset, effectChanged,
         // 3.3.4 (N334): a network bus's leveler took more than 1 dB, and let go.
         levelerEngaged, levelerReleased, outputAutoRecovery, outputAutoRecoverySuppressed, clockSkip, captureGap, captureClockReset, displayVolume,
         // 7.6 (Codex AUD-01): why a direct gap happened, and the user's "I heard it" mark.
         gapCause, userMark,
         // 7.38 (HomePod report, phase 1): a direct gap's surroundings (one
         // record per gap), why a session's path changed, and a stable-mode
         // proposal (recorded only).
         gapContext, pathChange, stableModeProposal

    var name: String { String(describing: self) }

}

/// 3.3.4 (N334): what a limiter or leveler event carries besides its
/// reduction, packed into the ring record's existing `extra` word (the ring
/// layout is unchanged), so the next crackle can be told apart: hot sources
/// (the apps' sum is already over), Magic Boost lifting transients (the sum
/// is low, the stage's input high), or the other stage at work.
///   bits  0–21  episode length, ms (release events; saturates at about 70 min)
///   bits 22–35  the stage's input peak (true peak on a network bus), centi-dB above −100 dBFS; 0: none
///   bits 36–49  the apps' summed peak before output Magic Boost, centi-dB above −100 dBFS; 0: none
///   bits 50–63  the other stage's reduction, centi-dB (a limiter event: the leveler's; a leveler event: the limiter's)
/// A release event carries the readings of the episode's deepest moment.
struct AudioDynamicsReading: Equatable {
    /// Linear peaks (0: silence or none) and the other stage's gain (1: none).
    var inputPeak: Float = 0
    var sumPeak: Float = 0
    var otherGain: Float = 1

    static let durationMask: UInt64 = (1 << 22) - 1
    static let fieldMask: UInt64 = (1 << 14) - 1

    /// Render thread safe: arithmetic and `log10` only.
    func packed(durationMS: UInt64 = 0) -> UInt64 {
        func peak(_ value: Float) -> UInt64 {
            guard value > 0, value.isFinite else { return 0 }
            let field = ((20 * log10(Double(value)) + 100) * 100).rounded()
            return UInt64(min(Double(Self.fieldMask), max(1, field)))
        }
        let reduction: UInt64
        if otherGain > 0, otherGain < 1 {
            reduction = UInt64(min(Double(Self.fieldMask), max(0, (-20 * log10(Double(otherGain)) * 100).rounded())))
        } else {
            reduction = otherGain >= 1 ? 0 : Self.fieldMask
        }
        return min(durationMS, Self.durationMask) | peak(inputPeak) << 22 | peak(sumPeak) << 36 | reduction << 50
    }

    /// Decoded (control thread): dB values; nil where there was no reading.
    struct Decoded: Equatable {
        var durationMS: Int
        var inputPeakDB: Double?
        var sumPeakDB: Double?
        var otherReductionDB: Double
    }

    static func decode(_ extra: UInt64) -> Decoded {
        func peak(_ field: UInt64) -> Double? { field == 0 ? nil : Double(field) / 100 - 100 }
        return Decoded(durationMS: Int(extra & durationMask), inputPeakDB: peak((extra >> 22) & fieldMask),
                       sumPeakDB: peak((extra >> 36) & fieldMask), otherReductionDB: Double((extra >> 50) & fieldMask) / 100)
    }
}

/// Lock-free single-producer ring for a realtime thread (3.3.3, A03): fixed
/// slots of atomics allocated up front, so a push is six atomic stores — no
/// allocation, lock, dispatch or logging. One reader (the event log's
/// poller) copies what is new; a slot rewritten while being read is
/// skipped, and records overwritten before they were read are counted as
/// lost. "One producer" means one thread at a time: a producer handed over
/// under a lock (an app's transport during an output move) is fine.
final class AudioEventRing {
    /// 7.1: `extra` of a cycle gap whose output sample time wasn't valid.
    static let unknownSampleTime = UInt64.max
    struct Record: Equatable {
        var host: UInt64
        var kind: UInt64
        var value: UInt64
        var extra: UInt64
    }

    let capacity: Int
    /// 7.28 (audio review P0-3): every slot in one page-aligned block, wired
    /// when allowed: [written][stamp, host, kind, value, extra] × capacity.
    /// It was 5 × capacity + 1 counter objects (321 for 64 slots) spread over
    /// the heap, untouched until an IO gap — when the IO thread then faulted
    /// them in, cycle after cycle.
    private let block: UnsafeMutableRawPointer
    private let words: UnsafeMutablePointer<UInt64>
    private let bytes: Int
    private let wired: Bool
    private static let fields = 5

    init(capacity: Int = 64) {
        self.capacity = max(2, capacity)
        let page = AudioCounterArena.pageBytes
        let needed = (1 + self.capacity * Self.fields) * MemoryLayout<UInt64>.stride
        bytes = (needed + page - 1) / page * page
        var raw: UnsafeMutableRawPointer?
        if posix_memalign(&raw, page, bytes) != 0 || raw == nil { raw = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16) }
        block = raw!
        memset(block, 0, bytes)
        wired = mlock(block, bytes) == 0
        words = block.bindMemory(to: UInt64.self, capacity: bytes / MemoryLayout<UInt64>.stride)
    }

    deinit {
        if wired { munlock(block, bytes) }
        free(block)
    }

    @inline(__always) private func word(_ slot: Int, _ field: Int) -> UnsafeMutablePointer<UInt64> {
        words + 1 + slot * Self.fields + field
    }

    /// Records pushed so far.
    var count: UInt64 { aom_atomic_load_u64(words) }

    /// Producer only. `host` is mach_absolute_time ticks.
    func push(_ kind: AudioEventKind, value: UInt64 = 0, extra: UInt64 = 0, host: UInt64 = mach_absolute_time()) {
        let index = aom_atomic_load_u64(words)
        let slot = Int(index % UInt64(capacity))
        aom_atomic_store_u64(word(slot, 0), 0)
        aom_atomic_store_u64(word(slot, 1), host)
        aom_atomic_store_u64(word(slot, 2), kind.rawValue)
        aom_atomic_store_u64(word(slot, 3), value)
        aom_atomic_store_u64(word(slot, 4), extra)
        aom_atomic_store_u64(word(slot, 0), index + 1)
        aom_atomic_store_u64(words, index + 1)
    }

    /// Reader only: the records after `cursor` (records read so far), oldest
    /// first, and how many were lost (overwritten or being rewritten).
    func read(from cursor: inout UInt64) -> (records: [Record], lost: UInt64) {
        let end = aom_atomic_load_u64(words)
        guard end > cursor else { return ([], 0) }
        var lost: UInt64 = 0
        if end - cursor > UInt64(capacity) {
            lost = end - cursor - UInt64(capacity)
            cursor = end - UInt64(capacity)
        }
        var records: [Record] = []
        records.reserveCapacity(Int(end - cursor))
        for index in cursor..<end {
            let slot = Int(index % UInt64(capacity))
            guard aom_atomic_load_u64(word(slot, 0)) == index + 1 else { lost += 1; continue }
            let record = Record(host: aom_atomic_load_u64(word(slot, 1)), kind: aom_atomic_load_u64(word(slot, 2)),
                                value: aom_atomic_load_u64(word(slot, 3)), extra: aom_atomic_load_u64(word(slot, 4)))
            guard aom_atomic_load_u64(word(slot, 0)) == index + 1 else { lost += 1; continue }
            records.append(record)
        }
        cursor = end
        return (records, lost)
    }
}

/// The audio event log (3.3.3, A03): the last 200 events with wall-clock
/// time — cycle gaps, trims, underruns, clears, limiter engagement (3.3.4:
/// and a network bus's leveler, each with its input peak, the apps' summed
/// peak and the other stage's reduction), overload
/// notices, reconfigurations, IO-size and route or device changes, tap
/// attach, detach and rewrites, output moves — for audio-health.json. Built
/// off the realtime threads: realtime code pushes into its own
/// `AudioEventRing` and bumps atomic counters; a poller on a utility queue
/// (every 250 ms while anything is registered) turns ring records into
/// events and counter increases into totals, so the "since last reset"
/// counters survive the outputs and sessions that produced them. Control
/// threads record their own events directly. Never called from a realtime
/// thread.
final class AudioEventLog {
    static let shared = AudioEventLog()
    static let capacity = 200
    static let pollInterval: TimeInterval = 0.25
    /// The opt-in that writes audio-health.json (docs/airplay-crackle-3.3.2.md).
    static let diagnosticsKey = AOMDefaultsKey.audioDiagnostics

    struct Event: Equatable {
        var time: Date
        var kind: AudioEventKind
        var source: String
        /// Frames for gaps, trims, clears and drops; centi-dB for the limiter
        /// and the leveler; microseconds for a late mix wake-up; else a count.
        var value: Int64 = 0
        var detail: String = ""
        /// 3.3.4: the limiter's and the leveler's `AudioDynamicsReading` (packed).
        var extra: UInt64 = 0
        /// 7.38 (HomePod report, phase 1): the receiver (a hash of its UID;
        /// "": unknown) and the direct stream's session number (0: none).
        var receiver: String = ""
        var session: UInt64 = 0

        private static let formatter = AOMFormatters.iso8601FractionalLocal

        static func timeString(_ date: Date) -> String { formatter.string(from: date) }

        var json: [String: Any] {
            var result: [String: Any] = ["time": Self.timeString(time), "kind": kind.name, "source": source]
            switch kind {
            case .cycleGap, .captureGap, .trim, .clear, .dropped, .bufferSize: result["frames"] = value
            case .limiterEngaged, .limiterReleased, .levelerEngaged, .levelerReleased:
                result["reductionDB"] = Double(value) / 100
                let reading = AudioDynamicsReading.decode(extra)
                if let peak = reading.inputPeakDB { result["inputPeakDBFS"] = peak }
                if let sum = reading.sumPeakDB { result["appsPeakDBFS"] = sum }
                if extra >> 22 != 0 {
                    result[kind == .limiterEngaged || kind == .limiterReleased ? "levelerDB" : "limiterDB"] = reading.otherReductionDB
                }
                if kind == .limiterReleased || kind == .levelerReleased { result["durationMS"] = reading.durationMS }
            case .displayVolume: result["percent"] = value
            case .mixLate: result["lateMS"] = Double(value) / 1000
            case .gapContext:
                let context = AudioGapContext(value: UInt64(bitPattern: value), extra: extra)
                result["missingFrames"] = context.missingFrames
                result["callbackMicros"] = context.intervalMicros
                result["inputFrames"] = context.inputFrames
                result["frames"] = context.frames
                result["renderBeforeMicros"] = context.renderBeforeMicros
                result["renderAfterMicros"] = context.renderAfterMicros
                if context.silentBefore { result["silentBefore"] = true }
                if !context.sampleTimeValid { result["sampleTimeValid"] = false }
            default: if value != 0 { result["value"] = value }
            }
            if !detail.isEmpty { result["detail"] = detail }
            if !receiver.isEmpty { result["receiver"] = receiver }
            if session != 0 { result["session"] = session }
            return result
        }
    }

    /// A registered producer: its rings, and its counters (read on the
    /// poller's queue; atomics only).
    final class Source {
        let name: String
        /// 7.38: the receiver and session its events carry, and its stream's rate.
        let receiver: String
        let session: UInt64
        let sampleRate: Double
        fileprivate let rings: [AudioEventRing]
        fileprivate var cursors: [UInt64]
        fileprivate let counters: () -> [String: UInt64]
        fileprivate var last: [String: UInt64] = [:]
        fileprivate init(name: String, receiver: String, session: UInt64, sampleRate: Double, rings: [AudioEventRing],
                         counters: @escaping () -> [String: UInt64]) {
            self.name = name; self.receiver = receiver; self.session = session; self.sampleRate = sampleRate
            self.rings = rings; self.counters = counters
            cursors = rings.map { _ in 0 }
        }
    }

    private let lock = NSLock()
    private var events: [Event] = []
    private var oldest = 0
    private var sources: [ObjectIdentifier: Source] = [:]
    private var totals: [String: UInt64] = [:]
    private var baseline: [String: UInt64] = [:]
    private var resetAt = Date()
    private var lost: UInt64 = 0
    /// 7.38 (HomePod report, phases 1–2): incidents and proposals.
    private var ledger = AudioIncidentLedger()
    /// 7.41: told, under the lock, when a direct gap, an overload or a
    /// proposal arrives (`AudioIncidentHistory` only schedules a write).
    private var incidentObserver: (() -> Void)?
    private let polls: Bool
    private let queue = DispatchQueue(label: "com.kyw.aom.audio.events", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let secondsPerTick: Double

    /// `polls: false` (tests) leaves polling to the caller.
    init(polls: Bool = true) {
        self.polls = polls
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        secondsPerTick = Double(timebase.numer) / Double(max(1, timebase.denom)) / 1e9
        events.reserveCapacity(Self.capacity)
    }

    /// A control-thread event, timestamped now.
    func record(_ kind: AudioEventKind, source: String, receiver: String = "", session: UInt64 = 0, value: Int64 = 0,
                detail: String = "", at time: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        append(Event(time: time, kind: kind, source: source, value: value, detail: detail, receiver: receiver, session: session))
    }

    /// 7.41: `handler` runs under the log's lock, so it must only schedule work.
    func observeIncidents(_ handler: @escaping () -> Void) {
        lock.lock(); defer { lock.unlock() }
        incidentObserver = handler
    }

    /// 7.38 (HomePod report, phase 2): what each AirPlay session's chain
    /// does now (the engine publishes it when it changes).
    func setRouteFacts(_ facts: [AudioRouteFacts]) {
        lock.lock(); defer { lock.unlock() }
        ledger.facts = facts
    }

    @discardableResult
    func register(name: String, receiver: String = "", session: UInt64 = 0, sampleRate: Double = 0,
                  rings: [AudioEventRing], counters: @escaping () -> [String: UInt64] = { [:] }) -> Source {
        let source = Source(name: name, receiver: receiver, session: session, sampleRate: sampleRate, rings: rings, counters: counters)
        lock.lock()
        sources[ObjectIdentifier(source)] = source
        // The poller wakes only while the diagnostics file is on (it is
        // read at an output's start); without it a source is still read
        // once when it goes, so the totals stay whole.
        let start = polls && timer == nil && UserDefaults.standard.bool(forKey: Self.diagnosticsKey)
        if start {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.pollInterval, repeating: Self.pollInterval, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.poll() }
            self.timer = timer
            timer.resume()
        }
        lock.unlock()
        return source
    }

    /// Reads the source one last time, then forgets it; its counts stay in the totals.
    func unregister(_ source: Source) {
        lock.lock(); defer { lock.unlock() }
        guard sources.removeValue(forKey: ObjectIdentifier(source)) != nil else { return }
        drain(source, now: Date(), host: mach_absolute_time())
        if sources.isEmpty, let timer {
            timer.cancel()
            self.timer = nil
        }
    }

    /// Turns new ring records into events and counter increases into totals.
    func poll() {
        lock.lock(); defer { lock.unlock() }
        let now = Date(), host = mach_absolute_time()
        for source in sources.values { drain(source, now: now, host: host) }
    }

    /// Under the lock.
    private func drain(_ source: Source, now: Date, host: UInt64) {
        var fresh: [Event] = []
        for index in source.rings.indices {
            let result = source.rings[index].read(from: &source.cursors[index])
            lost += result.lost
            if result.lost > 0 { totals["events.lost", default: 0] += result.lost }
            for record in result.records {
                guard let kind = AudioEventKind(rawValue: record.kind) else { continue }
                let age = record.host <= host ? Double(host - record.host) * secondsPerTick : 0
                var event = Self.event(kind: kind, source: source.name, value: record.value, extra: record.extra,
                                       at: now.addingTimeInterval(-age))
                event.receiver = source.receiver
                event.session = source.session
                fresh.append(event)
            }
        }
        let counters = source.counters()
        for (key, value) in counters {
            let previous = source.last[key] ?? 0
            guard value > previous else { source.last[key] = value; continue }
            totals[key, default: 0] += value - previous
            source.last[key] = value
            // Frames lost to a full queue have no ring record (the producer
            // is another thread): one event per poll that saw them.
            if key.hasSuffix(".droppedFrames") {
                fresh.append(Event(time: now, kind: .dropped, source: source.name, value: Int64(value - previous),
                                   receiver: source.receiver, session: source.session))
            }
        }
        fresh.sort { $0.time < $1.time }
        for event in fresh { append(event, sampleRate: source.sampleRate) }
    }

    private static func event(kind: AudioEventKind, source: String, value: UInt64, extra: UInt64, at time: Date) -> Event {
        var event = Event(time: time, kind: kind, source: source, value: Int64(clamping: value))
        switch kind {
        case .cycleGap:
            event.detail = extra == AudioEventRing.unknownSampleTime ? "device sample time unknown" : "device sample time \(extra)"
        case .limiterEngaged, .limiterReleased, .levelerEngaged, .levelerReleased:
            event.extra = extra
            event.detail = dynamicsDetail(kind: kind, extra: extra)
        case .handover: event.detail = extra == 1 ? "the old output had stopped (took over)" : "after the old output's fade-out"
        case .gapCause:
            event.extra = extra
            event.detail = AirPlayGapCause(rawValue: value).map { "\($0.label); callback came \(extra) µs after the one before" } ?? "unknown"
        case .gapContext:
            event.extra = extra
            event.detail = AudioGapContext(value: value, extra: extra).detail
        default: break
        }
        return event
    }

    /// "engaged for 2190 ms; at its deepest: input peak +4.6 dBFS, leveler 0.0 dB, apps' sum −5.4 dBFS".
    static func dynamicsDetail(kind: AudioEventKind, extra: UInt64) -> String {
        let reading = AudioDynamicsReading.decode(extra)
        let released = kind == .limiterReleased || kind == .levelerReleased
        var parts: [String] = []
        if let peak = reading.inputPeakDB { parts.append(String(format: "input peak %+.1f dBFS", peak)) }
        if extra >> 22 != 0 {
            let other = kind == .limiterEngaged || kind == .limiterReleased ? "leveler" : "limiter"
            parts.append(String(format: "%@ %.1f dB", other, reading.otherReductionDB))
        }
        if let sum = reading.sumPeakDB { parts.append(String(format: "apps' sum %+.1f dBFS", sum)) }
        let readings = parts.joined(separator: ", ")
        guard released else { return readings }
        let length = "engaged for \(reading.durationMS) ms"
        return readings.isEmpty ? length : "\(length); at its deepest: \(readings)"
    }

    /// Under the lock. 7.38: the ledger sees every event; a proposal it
    /// makes goes in the list too (recorded only).
    private func append(_ event: Event, sampleRate: Double = 0) {
        store(event)
        let proposals = ledger.ingest(event, sampleRate: sampleRate)
        for proposal in proposals {
            store(Event(time: proposal.time, kind: .stableModeProposal, source: "advisor", detail: proposal.detail,
                        receiver: proposal.receiver))
        }
        // 7.41: the history keeps what the ledger forgets after two hours.
        if event.kind == .gapContext || event.kind == .overload || !proposals.isEmpty { incidentObserver?() }
    }

    /// Under the lock.
    private func store(_ event: Event) {
        totals["events.\(event.kind.name)", default: 0] += 1
        if events.count < Self.capacity {
            events.append(event)
        } else {
            events[oldest] = event
            oldest = (oldest + 1) % Self.capacity
        }
    }

    struct Snapshot {
        var events: [Event]
        var sinceReset: [String: UInt64]
        var resetAt: Date
        var lost: UInt64
        /// 7.38 (HomePod report): the direct gaps' incidents and the gaps set
        /// aside, and the stable-mode proposals made (recorded only).
        var grouping = AudioIncidents.Grouping()
        var proposals: [AudioStableModeProposal] = []
    }

    /// Events oldest first, and the counters since the last reset.
    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let ordered = Array(events[oldest...]) + Array(events[..<oldest])
        var since: [String: UInt64] = [:]
        for (key, value) in totals {
            let delta = value >= (baseline[key] ?? 0) ? value - (baseline[key] ?? 0) : 0
            if delta > 0 { since[key] = delta }
        }
        return Snapshot(events: ordered, sinceReset: since, resetAt: resetAt, lost: lost,
                        grouping: ledger.grouping, proposals: ledger.proposals)
    }

    /// Starts the "since last reset" counters again from now (events stay).
    func resetCounters() {
        lock.lock()
        let now = Date(), host = mach_absolute_time()
        for source in sources.values { drain(source, now: now, host: host) }
        baseline = totals
        resetAt = now
        lock.unlock()
        record(.countersReset, source: "diagnostics")
    }
}

/// 7.1: what the rest of the Mac was doing when an IO cycle missed its
/// deadline. Live 7.0 diagnostics showed AirPlay overloads in bursts of 4–5
/// within ~6 s while AOM's own render averaged 31 µs: the system stalls
/// `AudioSystemLoad` already names (swap, heat), now recorded on each
/// overload event with the load average and the kernel's memory-pressure
/// level, so a burst can be matched to its cause afterwards.
extension AudioSystemLoad {
    /// Pure: the event detail for one reading.
    static func describe(load: Double?, memoryPressure: Int32?, swappedGB: Double?,
                         thermal: ProcessInfo.ThermalState) -> String {
        var parts = ["kAudioDeviceProcessorOverload"]
        if let load, load.isFinite { parts.append(String(format: "load %.1f", load)) }
        switch memoryPressure {
        case 1?: parts.append("memory normal")
        case 2?: parts.append("memory warn")
        case 4?: parts.append("memory critical")
        default: break
        }
        if let swappedGB, swappedGB.isFinite { parts.append(String(format: "swap %.1f GB", swappedGB)) }
        switch thermal {
        case .nominal: parts.append("thermal nominal")
        case .fair: parts.append("thermal fair")
        case .serious: parts.append("thermal serious")
        case .critical: parts.append("thermal critical")
        @unknown default: break
        }
        return parts.joined(separator: " · ")
    }

    /// Read on the listener queue, never the IO thread: four cheap syscalls.
    static func overloadDetail() -> String {
        var averages = [Double](repeating: 0, count: 3)
        let load = getloadavg(&averages, 3) >= 1 ? averages[0] : nil
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let pressure = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? level : nil
        let swapped = swapUsage().map { Double($0.used) / 1_073_741_824 }
        return describe(load: load, memoryPressure: pressure, swappedGB: swapped, thermal: ProcessInfo.processInfo.thermalState)
    }
}
