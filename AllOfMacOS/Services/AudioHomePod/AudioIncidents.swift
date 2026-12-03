import AOMCore
import Foundation

// AOM 7.38 — the HomePod report of 2026-12-03, phases 1 and 2, recorded only.
//
// Measured that evening on 7.37 (direct path, 48 kHz, 128-frame IO: a
// 2.67 ms cycle): five output gaps in three bursts — 21:20:53.857 and
// 21:20:54.233 (0.38 s apart), 21:46:10.406 and .416, 21:52:59.127 — 2,740
// frames (57.08 ms) in all, each a late callback a few milliseconds after a
// HAL overload, the last with no memory pressure. The bursts came 25 minutes
// and then 6 min 49 s apart, so the bridge's fuse ("a second correlated
// deadline miss within five minutes") would never have seen two.
//
// Here each gap goes on one clock with what surrounded it (receiver, stream
// session, render times before and after, callback interval, the tap's
// frames, the chain in effect); a receiver's dropouts under a second apart
// are one incident; one stall reported by several apps' streams on a
// receiver is one overload; and a receiver with two independent incidents
// within 30 minutes gets one stable-mode proposal, written down with what
// would keep macOS playback from taking it over unchanged. Nothing here
// switches anything: switching (phase 3) waits for listening tests.

/// A receiver named by a short hash of its CoreAudio UID: the same on every
/// launch (FNV-1a; Swift's `Hasher` is seeded per process), and neither its
/// name nor any part of its UID is kept.
enum AudioReceiverKey {
    static func make(uid: String) -> String {
        guard !uid.isEmpty else { return "" }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in uid.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return String(format: "rx-%08llx", (hash >> 32) ^ (hash & 0xffff_ffff))
    }
}

/// One direct output gap as the IO thread saw it, in one ring record
/// (`.gapContext`) pushed when the gap's cycle ends, so that cycle's own
/// render time goes with it. Packing is arithmetic on literals only.
///   value  bits  0–23 missing frames · 24–51 callback interval (µs) ·
///          52–53 cause · 54 the cycle before was silent · 55 sample time valid
///   extra  bits  0–15 the tap's frames · 16–31 the cycle's frames ·
///          32–47 the cycle before's render time (µs) · 48–63 this cycle's (µs)
/// Every field saturates; `value` stays under 2⁵⁶, so the event log's signed
/// value carries it unchanged.
struct AudioGapContext: Equatable {
    var missingFrames = 0
    var intervalMicros = 0
    var cause: AirPlayGapCause?
    /// The output's last cycle before the gap was digital silence.
    var silentBefore = false
    var sampleTimeValid = true
    var inputFrames = 0
    var frames = 0
    var renderBeforeMicros = 0
    var renderAfterMicros = 0

    /// The tap delivered nothing in the gap's cycle.
    var inputMissing: Bool { inputFrames == 0 }

    /// IO thread: the gap's word.
    @inline(__always)
    static func packGap(missingFrames: Int, intervalMicros: UInt64, cause: UInt64,
                        silentBefore: Bool, sampleTimeValid: Bool) -> UInt64 {
        let missing: UInt64 = missingFrames > 0 ? UInt64(missingFrames) : 0
        var word = min(missing, 0xFF_FFFF)
        word |= min(intervalMicros, 0xFFF_FFFF) << 24
        word |= (cause & 3) << 52
        if silentBefore { word |= 1 << 54 }
        if sampleTimeValid { word |= 1 << 55 }
        return word
    }

    /// IO thread: the cycle's word.
    @inline(__always)
    static func packCycle(inputFrames: Int, frames: Int, renderBeforeMicros: UInt64, renderAfterMicros: UInt64) -> UInt64 {
        let input: UInt64 = inputFrames > 0 ? UInt64(inputFrames) : 0
        let cycle: UInt64 = frames > 0 ? UInt64(frames) : 0
        var word = min(input, 0xFFFF)
        word |= min(cycle, 0xFFFF) << 16
        word |= min(renderBeforeMicros, 0xFFFF) << 32
        word |= min(renderAfterMicros, 0xFFFF) << 48
        return word
    }

    /// "input 128 of 128 frames; render 31 µs before, 29 µs after; callback 24154 µs after the one before".
    var detail: String {
        var parts = [inputMissing ? "no input from the app" : "input \(inputFrames) of \(frames) frames",
                     "render \(renderBeforeMicros) µs before, \(renderAfterMicros) µs after",
                     "callback \(intervalMicros) µs after the one before"]
        if silentBefore { parts.append("silent before") }
        if !sampleTimeValid { parts.append("sample time invalid") }
        return parts.joined(separator: "; ")
    }
}

extension AudioGapContext {
    /// Decodes a `.gapContext` record.
    init(value: UInt64, extra: UInt64) {
        self.init(missingFrames: Int(value & 0xFF_FFFF), intervalMicros: Int(value >> 24 & 0xFFF_FFFF),
                  cause: AirPlayGapCause(rawValue: value >> 52 & 3), silentBefore: value >> 54 & 1 == 1,
                  sampleTimeValid: value >> 55 & 1 == 1, inputFrames: Int(extra & 0xFFFF), frames: Int(extra >> 16 & 0xFFFF),
                  renderBeforeMicros: Int(extra >> 32 & 0xFFFF), renderAfterMicros: Int(extra >> 48 & 0xFFFF))
    }

    /// The record's two words (tests and replays).
    var packed: (value: UInt64, extra: UInt64) {
        let value = Self.packGap(missingFrames: missingFrames, intervalMicros: UInt64(max(0, intervalMicros)),
                                 cause: cause?.rawValue ?? 0, silentBefore: silentBefore, sampleTimeValid: sampleTimeValid)
        let extra = Self.packCycle(inputFrames: inputFrames, frames: frames,
                                   renderBeforeMicros: UInt64(max(0, renderBeforeMicros)),
                                   renderAfterMicros: UInt64(max(0, renderAfterMicros)))
        return (value, extra)
    }
}

/// What a gap was besides lost frames. Only a dropout counts toward an
/// incident; the rest are kept apart, by kind.
enum AudioGapKind: String, CaseIterable {
    /// Audio was playing: it could be heard.
    case dropout
    /// The output was silent just before (the app played silence).
    case silence
    /// Silent before, and the app's tap delivered nothing: not playing.
    case notPlaying
    /// Within a second of the route changing: a stream starting, stopping or
    /// moving, a path change, the receiver coming or going.
    case routeChange
    /// The output clock moved on a second or more, over twice the time that
    /// passed: re-anchored (a reset), not a stall.
    case clockReset
}

/// What one AirPlay session's chain does now (the engine publishes it): the
/// facts a stable-mode proposal is checked against, and the chain a gap and
/// a mark were recorded under.
struct AudioRouteFacts: Equatable {
    var source: String
    var receiver: String
    var session: UInt64 = 0
    var muted = false
    var gain: Float = 1
    /// The app has an output of its own, not the Mac's.
    var separateOutput = false
    /// What AOM adds that macOS playback wouldn't keep ("app EQ", "master EQ", …).
    var effects: [String] = []
    /// How long after a cycle its audio leaves the receiver, as reported (0: none).
    var latency: TimeInterval = 0

    var json: [String: Any] {
        var result: [String: Any] = ["source": source, "receiver": receiver, "muted": muted, "separateOutput": separateOutput,
                                     "effects": effects]
        result["volumePercent"] = gain.isFinite ? Int((gain * 100).rounded()) : 0
        if session != 0 { result["session"] = session }
        if latency > 0 { result["latencySeconds"] = (latency * 1_000).rounded() / 1_000 }
        return result
    }
}

/// Incidents: a receiver's dropouts on one clock. Pure.
enum AudioIncidents {
    /// Dropouts of one receiver this close are one incident (the report's
    /// first candidate: 21:20:53.857 and 21:20:54.233 were 0.38 s apart).
    static let burst: TimeInterval = 1
    /// A gap this close to a route change belongs to the change.
    static let routeSettle: TimeInterval = 1
    /// Overloads of one receiver this close, from different apps' streams,
    /// are one stall (each stream reports a stall once; two reports from one
    /// stream are two missed cycles, as at 21:46:10, 10 ms apart).
    static let overloadMerge: TimeInterval = 0.1
    /// Overloads this far around an incident are counted with it (the HAL's
    /// notice came 4–8 ms before the gap).
    static let overloadReach: TimeInterval = 0.5
    /// The events that change a route.
    static let routeKinds: Set<AudioEventKind> = [.reconfiguration, .bufferSize, .outputStarted, .outputStopped, .outputFailed,
                                                  .defaultOutputChanged, .deviceListChanged, .tapAttached, .tapDetached,
                                                  .outputMoved, .handover, .pathChange]

    struct Gap: Equatable {
        var time: Date
        var source: String
        var receiver: String
        var session: UInt64 = 0
        var sampleRate: Double = 48_000
        var context: AudioGapContext
        /// The chain in effect when the gap was read.
        var chain: AudioRouteFacts?

        var milliseconds: Double { Double(context.missingFrames) / (sampleRate > 0 ? sampleRate : 48_000) * 1_000 }

        var json: [String: Any] {
            var result: [String: Any] = ["time": AudioEventLog.Event.timeString(time), "source": source,
                                         "missingFrames": context.missingFrames, "callbackMicros": context.intervalMicros]
            result["missingMS"] = AudioIncident.hundredths(milliseconds)
            result["cause"] = context.cause?.label ?? "unknown"
            result["inputFrames"] = context.inputFrames
            result["frames"] = context.frames
            result["renderBeforeMicros"] = context.renderBeforeMicros
            result["renderAfterMicros"] = context.renderAfterMicros
            result["sampleTimeValid"] = context.sampleTimeValid
            if session != 0 { result["session"] = session }
            return result
        }
    }

    struct Overload: Equatable {
        var time: Date
        var source: String
        var receiver: String
        var detail: String = ""

        var memoryPressure: Bool { detail.contains("memory warn") || detail.contains("memory critical") }
    }

    struct MergedOverload: Equatable {
        var time: Date
        var receiver: String
        var sources: [String]
        var detail: String
        var memoryPressure: Bool
    }

    struct RouteChange: Equatable {
        var time: Date
        var source: String
        var receiver: String
        var kind: AudioEventKind
    }

    struct Grouping: Equatable {
        var incidents: [AudioIncident] = []
        /// The gaps that weren't dropouts, by kind.
        var setAside: [AudioGapKind: Int] = [:]

        var setAsideJSON: [String: Int] {
            var result: [String: Int] = [:]
            for (kind, count) in setAside { result[kind.rawValue] = count }
            return result
        }
    }

    /// What a gap was. A route change applies to the gap's own stream, to its
    /// receiver, or (a system-wide change: no receiver) to every gap.
    static func kind(of gap: Gap, routes: [RouteChange]) -> AudioGapKind {
        let changed = routes.contains { route in
            guard abs(route.time.timeIntervalSince(gap.time)) <= routeSettle else { return false }
            if route.source == gap.source { return true }
            if !gap.receiver.isEmpty, route.receiver == gap.receiver { return true }
            return route.receiver.isEmpty && route.source == "system"
        }
        if changed { return .routeChange }
        let rate = gap.sampleRate > 0 ? gap.sampleRate : 48_000
        let lost = Double(gap.context.missingFrames) / rate
        let waited = Double(gap.context.intervalMicros) / 1_000_000
        if lost >= 1, lost > waited * 2 { return .clockReset }
        if gap.context.silentBefore { return gap.context.inputMissing ? .notPlaying : .silence }
        return .dropout
    }

    /// One stall per receiver, however many apps' streams reported it: an
    /// overload joins the receiver's latest stall when it came within
    /// `overloadMerge` of it from a stream that hasn't reported it yet. An
    /// overload with no receiver stands alone.
    static func mergeOverloads(_ overloads: [Overload]) -> [MergedOverload] {
        var merged: [MergedOverload] = []
        let ordered = overloads.sorted { ($0.time, $0.source) < ($1.time, $1.source) }
        for overload in ordered {
            if !overload.receiver.isEmpty,
               let index = merged.lastIndex(where: { $0.receiver == overload.receiver }),
               overload.time.timeIntervalSince(merged[index].time) <= overloadMerge,
               !merged[index].sources.contains(overload.source) {
                merged[index].sources.append(overload.source)
                merged[index].memoryPressure = merged[index].memoryPressure || overload.memoryPressure
                continue
            }
            merged.append(MergedOverload(time: overload.time, receiver: overload.receiver, sources: [overload.source],
                                         detail: overload.detail, memoryPressure: overload.memoryPressure))
        }
        return merged
    }

    /// The dropouts grouped per receiver — one less than `burst` after an
    /// incident's last gap joins it — whatever order they arrived in, each
    /// with the merged overloads around it; the other gaps counted by kind.
    static func group(_ gaps: [Gap], overloads: [Overload] = [], routes: [RouteChange] = []) -> Grouping {
        var result = Grouping()
        var dropouts: [Gap] = []
        for gap in gaps {
            let what = Self.kind(of: gap, routes: routes)
            if what == .dropout {
                dropouts.append(gap)
            } else {
                result.setAside[what, default: 0] += 1
            }
        }
        let merged = mergeOverloads(overloads)
        let ordered = dropouts.sorted { ($0.receiver, $0.time, $0.source) < ($1.receiver, $1.time, $1.source) }
        var incidents: [AudioIncident] = []
        var current: [Gap] = []
        func close() {
            guard let first = current.first else { return }
            let from = first.time.addingTimeInterval(-overloadReach)
            let to = (current.last?.time ?? first.time).addingTimeInterval(overloadReach)
            let near = merged.filter { $0.receiver == first.receiver && $0.time >= from && $0.time <= to }
            incidents.append(AudioIncident(gaps: current, overloads: near))
            current = []
        }
        for gap in ordered {
            if let last = current.last, last.receiver == gap.receiver, gap.time.timeIntervalSince(last.time) <= burst {
                current.append(gap)
            } else {
                close()
                current = [gap]
            }
        }
        close()
        result.incidents = incidents.sorted { $0.start < $1.start }
        return result
    }
}

/// One incident: a receiver's dropouts under a second apart.
struct AudioIncident: Equatable {
    var receiver: String
    var start: Date
    var end: Date
    var gaps: [AudioIncidents.Gap]
    var overloads: [AudioIncidents.MergedOverload]

    init(gaps: [AudioIncidents.Gap], overloads: [AudioIncidents.MergedOverload]) {
        let ordered = gaps.sorted { $0.time < $1.time }
        self.gaps = ordered
        receiver = ordered.first?.receiver ?? ""
        start = ordered.first?.time ?? .distantPast
        end = ordered.last?.time ?? .distantPast
        self.overloads = overloads
    }

    static func hundredths(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    var missingFrames: Int { gaps.reduce(0) { $0 + $1.context.missingFrames } }
    var missingMS: Double { gaps.reduce(0.0) { $0 + $1.milliseconds } }
    var longestMS: Double { gaps.map(\.milliseconds).max() ?? 0 }
    var underMemoryPressure: Bool { overloads.contains { $0.memoryPressure } }

    var sources: [String] {
        var result: [String] = []
        for gap in gaps where !result.contains(gap.source) { result.append(gap.source) }
        return result
    }

    var sessions: [UInt64] { Array(Set(gaps.map(\.session))).sorted() }

    var causes: [String: Int] {
        var result: [String: Int] = [:]
        for gap in gaps { result[gap.context.cause?.label ?? "unknown", default: 0] += 1 }
        return result
    }

    var json: [String: Any] {
        var result: [String: Any] = ["receiver": receiver, "start": AudioEventLog.Event.timeString(start),
                                     "end": AudioEventLog.Event.timeString(end), "gaps": gaps.count]
        result["missingFrames"] = missingFrames
        result["missingMS"] = Self.hundredths(missingMS)
        result["longestMS"] = Self.hundredths(longestMS)
        result["causes"] = causes
        result["sources"] = sources
        result["sessions"] = sessions
        result["overloads"] = overloads.count
        result["underMemoryPressure"] = underMemoryPressure
        result["renderMaxMicros"] = gaps.map { max($0.context.renderBeforeMicros, $0.context.renderAfterMicros) }.max() ?? 0
        result["detail"] = gaps.prefix(16).map(\.json)
        if let chain = gaps.first?.chain { result["chain"] = chain.json }
        return result
    }
}

/// A stable-mode proposal for one receiver: recorded only.
struct AudioStableModeProposal: Equatable {
    var time: Date
    var receiver: String
    /// The incidents it counted (their starts).
    var incidentStarts: [Date]
    /// What keeps macOS playback from taking the receiver over unchanged.
    var blockedBy: [String]

    /// What stable mode would be, were it switched: macOS playback for audio
    /// AOM doesn't change on the Mac's own output; otherwise none yet.
    var path: String { blockedBy.isEmpty ? "macOS playback" : "none yet (a path that keeps them is phase 3)" }

    var detail: String {
        var text = "\(incidentStarts.count) incidents within 30 min; stable mode: \(path)"
        if !blockedBy.isEmpty { text += "; blocked by " + blockedBy.joined(separator: ", ") }
        return text + " (recorded only)"
    }

    var json: [String: Any] {
        ["time": AudioEventLog.Event.timeString(time), "receiver": receiver,
         "incidents": incidentStarts.map { AudioEventLog.Event.timeString($0) }, "blockedBy": blockedBy, "path": path,
         "applied": false, "note": "recorded only: nothing was switched"]
    }
}

/// Phase 2: a receiver's repeated, independent incidents → one proposal.
/// Two windows: `AudioIncidents.burst` (a second) makes an incident, which
/// the existing fade answers; `window` (30 minutes) makes a pattern.
enum AudioStableModeAdvisor {
    static let window: TimeInterval = 1_800
    static let incidentsNeeded = 2
    /// No second proposal for a receiver this soon after its last.
    static let cooldown: TimeInterval = 1_800

    /// The starts counted for an incident starting at `start`: its own and
    /// its receiver's earlier ones within `window`.
    static func counted(at start: Date, starts: [Date]) -> [Date] {
        starts.filter { $0 <= start && start.timeIntervalSince($0) <= window }.sorted()
    }

    /// Whether the incident starting at `start` proposes: `incidentsNeeded`
    /// counted, and no proposal for the receiver within `cooldown` (nor a
    /// later one: an incident read late doesn't propose before it).
    static func proposes(at start: Date, starts: [Date], lastProposal: Date?) -> Bool {
        if let last = lastProposal, start.timeIntervalSince(last) < cooldown { return false }
        return counted(at: start, starts: starts).count >= incidentsNeeded
    }

    /// What keeps macOS playback from taking a receiver over unchanged: a
    /// muted app (macOS would play it), a volume under 100 %, an app sent
    /// there apart from the Mac's output, or effects macOS doesn't have.
    static func blockers(_ facts: [AudioRouteFacts]) -> [String] {
        var reasons: [String] = []
        if facts.contains(where: { $0.muted }) { reasons.append("muted app") }
        if facts.contains(where: { !$0.muted && $0.gain < 0.995 }) { reasons.append("volume under 100%") }
        if facts.contains(where: { $0.separateOutput }) { reasons.append("app sent to its own output") }
        var effects: [String] = []
        for fact in facts {
            for effect in fact.effects where !effects.contains(effect) { effects.append(effect) }
        }
        if !effects.isEmpty { reasons.append("effects: " + effects.joined(separator: ", ")) }
        return reasons
    }

    /// The proposals a run of incidents makes, in start order.
    static func proposals(for incidents: [AudioIncident],
                          blockers: (String) -> [String] = { _ in [] }) -> [AudioStableModeProposal] {
        let ordered = incidents.sorted { $0.start < $1.start }
        var last: [String: Date] = [:]
        var made: [AudioStableModeProposal] = []
        for incident in ordered {
            let starts = ordered.filter { $0.receiver == incident.receiver }.map(\.start)
            guard proposes(at: incident.start, starts: starts, lastProposal: last[incident.receiver]) else { continue }
            last[incident.receiver] = incident.start
            made.append(AudioStableModeProposal(time: incident.start, receiver: incident.receiver,
                                                incidentStarts: counted(at: incident.start, starts: starts),
                                                blockedBy: blockers(incident.receiver)))
        }
        return made
    }
}

/// What the event log keeps for incidents and proposals (under its lock):
/// the last two hours of direct gaps, overloads and route changes (bounded),
/// the route facts the engine last published, and the proposals made.
struct AudioIncidentLedger {
    static let retention: TimeInterval = 7_200
    static let limit = 512
    static let proposalLimit = 32

    private(set) var gaps: [AudioIncidents.Gap] = []
    private(set) var overloads: [AudioIncidents.Overload] = []
    private(set) var routes: [AudioIncidents.RouteChange] = []
    private(set) var proposals: [AudioStableModeProposal] = []
    var facts: [AudioRouteFacts] = []
    private var newest = Date.distantPast
    private var lastProposal: [String: Date] = [:]

    var grouping: AudioIncidents.Grouping { AudioIncidents.group(gaps, overloads: overloads, routes: routes) }

    /// Takes one event (`sampleRate`: its stream's); returns the proposals it made.
    mutating func ingest(_ event: AudioEventLog.Event, sampleRate: Double) -> [AudioStableModeProposal] {
        if event.time > newest { newest = event.time }
        switch event.kind {
        case .gapContext:
            let context = AudioGapContext(value: UInt64(bitPattern: event.value), extra: event.extra)
            let chain = facts.first(where: { $0.source == event.source })
            gaps.append(AudioIncidents.Gap(time: event.time, source: event.source, receiver: event.receiver,
                                           session: event.session, sampleRate: sampleRate > 0 ? sampleRate : 48_000,
                                           context: context, chain: chain))
            prune()
            return propose()
        case .overload:
            overloads.append(AudioIncidents.Overload(time: event.time, source: event.source, receiver: event.receiver,
                                                     detail: event.detail))
            prune()
        default:
            if AudioIncidents.routeKinds.contains(event.kind) {
                routes.append(AudioIncidents.RouteChange(time: event.time, source: event.source, receiver: event.receiver,
                                                         kind: event.kind))
                prune()
            }
        }
        return []
    }

    private mutating func prune() {
        let horizon = newest.addingTimeInterval(-Self.retention)
        gaps.removeAll { $0.time < horizon }
        overloads.removeAll { $0.time < horizon }
        routes.removeAll { $0.time < horizon }
        if gaps.count > Self.limit { gaps.removeFirst(gaps.count - Self.limit) }
        if overloads.count > Self.limit { overloads.removeFirst(overloads.count - Self.limit) }
        if routes.count > Self.limit { routes.removeFirst(routes.count - Self.limit) }
    }

    /// Each receiver's latest incident, checked once a gap of it arrives.
    private mutating func propose() -> [AudioStableModeProposal] {
        let incidents = grouping.incidents
        var made: [AudioStableModeProposal] = []
        for receiver in Set(incidents.map(\.receiver)) {
            let own = incidents.filter { $0.receiver == receiver }
            guard let latest = own.last else { continue }
            let starts = own.map(\.start)
            guard AudioStableModeAdvisor.proposes(at: latest.start, starts: starts, lastProposal: lastProposal[receiver]) else { continue }
            lastProposal[receiver] = latest.start
            made.append(AudioStableModeProposal(time: latest.start, receiver: receiver,
                                                incidentStarts: AudioStableModeAdvisor.counted(at: latest.start, starts: starts),
                                                blockedBy: AudioStableModeAdvisor.blockers(facts.filter { $0.receiver == receiver })))
        }
        proposals.append(contentsOf: made)
        if proposals.count > Self.proposalLimit { proposals.removeFirst(proposals.count - Self.proposalLimit) }
        return made
    }
}

/// Which incidents an "I just heard a glitch" mark can name. Someone hears a
/// gap a receiver's latency after AOM rendered it, then takes a moment (up
/// to `reaction`) to press.
enum AudioMarkMatch {
    /// The mark's own window, as before (±10 s), reaching back by the latency.
    static let window: TimeInterval = 10
    static let reaction: TimeInterval = 10
    /// A gap can't follow the press that names it; this much allows for the clocks.
    static let earlyTolerance: TimeInterval = 0.5
    /// An AirPlay receiver that reports no latency: assumed, not measured
    /// (AirPlay buffers audio about two seconds ahead).
    static let assumedAirPlayLatency: TimeInterval = 2

    /// Whether `time` is in the window around `mark`, reaching back `latency` further.
    static func inWindow(_ time: Date, mark: Date, latency: TimeInterval) -> Bool {
        let offset = time.timeIntervalSince(mark)
        return offset >= -window - max(0, latency) && offset <= window
    }

    /// Each receiver's latency from the routes a mark read.
    static func latencies(_ routes: [[String: Any]]) -> [String: TimeInterval] {
        var result: [String: TimeInterval] = [:]
        for route in routes {
            guard let receiver = route["receiver"] as? String, !receiver.isEmpty else { continue }
            let reported = route["latencySeconds"] as? Double ?? 0
            let airPlay = route["airPlay"] as? Bool ?? false
            let latency = reported > 0 ? reported : (airPlay ? assumedAirPlayLatency : 0)
            result[receiver] = max(result[receiver] ?? 0, latency)
        }
        return result
    }

    /// The incidents the mark most likely names, latest first: rendered no
    /// later than the press, and heard (rendered + its receiver's latency)
    /// at most `reaction` before it.
    static func likelyHeard(_ incidents: [AudioIncident], markedAt: Date, latency: [String: TimeInterval]) -> [AudioIncident] {
        incidents.filter { incident in
            let heard = incident.end.addingTimeInterval(latency[incident.receiver] ?? 0)
            return incident.start.timeIntervalSince(markedAt) <= earlyTolerance && heard.timeIntervalSince(markedAt) >= -reaction
        }.sorted { $0.start > $1.start }
    }
}
