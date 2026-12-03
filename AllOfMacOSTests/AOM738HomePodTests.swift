import Darwin
import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.38: the HomePod report of 2026-12-03, phases 1 and 2 — direct gaps on
/// one clock, incidents per receiver, the gaps that aren't dropouts kept
/// apart, one stall counted once however many apps reported it, marks that
/// allow for a receiver's latency and a reaction, and stable-mode proposals
/// that are recorded and never applied. Replays that evening's five gaps.
final class AOM738HomePodTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// 21:00 KST on 2026-12-03.
    private let nine = Date(timeIntervalSince1970: 1_796_299_200)
    private func at(_ seconds: TimeInterval) -> Date { nine.addingTimeInterval(seconds) }

    /// That evening's gaps: seconds after 21:00, the callback interval (µs)
    /// and the frames the output clock skipped (direct, 48 kHz, 128-frame IO).
    private let evening: [(seconds: TimeInterval, interval: Int, missing: Int)] = [
        (1_253.857, 24_154, 1_028), (1_254.233, 8_008, 256),
        (2_770.406, 10_976, 628), (2_770.416, 9_450, 324),
        (3_179.127, 5_727, 504)]

    private func gap(_ seconds: TimeInterval, interval: Int, missing: Int, source: String = "app:com.google.Chrome",
                     receiver: String = "rx-homepod", silent: Bool = false, input: Int = 128) -> AudioIncidents.Gap {
        let context = AudioGapContext(missingFrames: missing, intervalMicros: interval, cause: .lateEntry, silentBefore: silent,
                                      sampleTimeValid: true, inputFrames: input, frames: 128,
                                      renderBeforeMicros: 30, renderAfterMicros: 31)
        return AudioIncidents.Gap(time: at(seconds), source: source, receiver: receiver, session: 1, sampleRate: 48_000,
                                  context: context)
    }

    private var eveningGaps: [AudioIncidents.Gap] {
        evening.map { gap($0.seconds, interval: $0.interval, missing: $0.missing) }
    }

    /// The overloads beside them: 8 ms and 4 ms before the first two, two in
    /// the second burst, one with the last; memory warn but for the last.
    private var eveningOverloads: [AudioIncidents.Overload] {
        let warn = "kAudioDeviceProcessorOverload · load 3.1 · memory warn · swap 3.1 GB · thermal nominal"
        let normal = "kAudioDeviceProcessorOverload · load 2.0 · memory normal · swap 3.2 GB · thermal nominal"
        let stamps: [(TimeInterval, String)] = [(1_253.849, warn), (1_254.229, warn), (2_770.401, warn), (2_770.412, warn),
                                                (3_179.127, normal)]
        return stamps.map { AudioIncidents.Overload(time: at($0.0), source: "app:com.google.Chrome", receiver: "rx-homepod", detail: $0.1) }
    }

    private func event(_ gap: AudioIncidents.Gap) -> AudioEventLog.Event {
        let words = gap.context.packed
        return AudioEventLog.Event(time: gap.time, kind: .gapContext, source: gap.source, value: Int64(words.value),
                                   extra: words.extra, receiver: gap.receiver, session: gap.session)
    }

    private func event(_ overload: AudioIncidents.Overload) -> AudioEventLog.Event {
        AudioEventLog.Event(time: overload.time, kind: .overload, source: overload.source, detail: overload.detail,
                            receiver: overload.receiver)
    }

    // MARK: Phase 1 — incidents on one clock

    func testTheEveningsFiveGapsAreThreeIncidentsInTimeAndInArrivalOrder() {
        let gaps = eveningGaps
        // Time order; the second burst's two streams read in turn; backwards; shuffled.
        for order in [[0, 1, 2, 3, 4], [0, 1, 3, 2, 4], [4, 3, 2, 1, 0], [2, 0, 4, 1, 3]] {
            let grouping = AudioIncidents.group(order.map { gaps[$0] }, overloads: eveningOverloads)
            let incidents = grouping.incidents
            XCTAssertEqual(incidents.count, 3, "order \(order)")
            XCTAssertEqual(incidents.map { $0.gaps.count }, [2, 2, 1], "order \(order)")
            XCTAssertEqual(incidents.map(\.missingFrames), [1_284, 952, 504])
            XCTAssertEqual(incidents.map(\.missingFrames).reduce(0, +), 2_740)
            XCTAssertEqual(incidents.map(\.missingMS).reduce(0.0, +), 57.08, accuracy: 0.01)
            XCTAssertEqual(incidents[0].longestMS, 21.42, accuracy: 0.01, "the longest was 21.42 ms")
            XCTAssertEqual(incidents[0].start, at(1_253.857))
            XCTAssertEqual(incidents[0].end, at(1_254.233), "0.38 s apart: one incident")
            XCTAssertEqual(incidents.map { $0.overloads.count }, [2, 2, 1])
            XCTAssertEqual(incidents.map(\.underMemoryPressure), [true, true, false], "the last needed no memory warning")
            XCTAssertEqual(incidents[0].causes, ["late callback": 2])
            XCTAssertTrue(grouping.setAside.isEmpty)
        }
        // Five minutes would never have seen two of them (25 min, then 6 min 49 s apart).
        let incidents = AudioIncidents.group(gaps).incidents
        XCTAssertGreaterThan(incidents[1].start.timeIntervalSince(incidents[0].end), 300)
        XCTAssertGreaterThan(incidents[2].start.timeIntervalSince(incidents[1].end), 300)
    }

    func testOneStallReportedByTwoAppsOnOneReceiverIsOneOverload() {
        let warn = "kAudioDeviceProcessorOverload · memory warn"
        let overloads = [
            AudioIncidents.Overload(time: at(10.000), source: "app:com.google.Chrome", receiver: "rx-homepod", detail: warn),
            AudioIncidents.Overload(time: at(10.003), source: "app:com.apple.Music", receiver: "rx-homepod", detail: warn),
            AudioIncidents.Overload(time: at(10.001), source: "app:com.spotify.client", receiver: "rx-kitchen", detail: warn),
            AudioIncidents.Overload(time: at(10.500), source: "app:com.google.Chrome", receiver: "rx-homepod", detail: warn)]
        let merged = AudioIncidents.mergeOverloads(overloads)
        XCTAssertEqual(merged.count, 3, "two apps' reports of one stall are one; another receiver's is its own")
        XCTAssertEqual(merged.first(where: { $0.receiver == "rx-homepod" })?.sources.sorted(),
                       ["app:com.apple.Music", "app:com.google.Chrome"])
        let incidents = AudioIncidents.group([gap(10.006, interval: 9_000, missing: 300)], overloads: overloads).incidents
        XCTAssertEqual(incidents.first?.overloads.count, 2, "the stall at 10.000 once, and the one at 10.500")
        // One stream's two reports 11 ms apart are two missed cycles (21:46:10 had two).
        let twice = AudioIncidents.mergeOverloads([
            AudioIncidents.Overload(time: at(20.401), source: "app:com.google.Chrome", receiver: "rx-homepod", detail: warn),
            AudioIncidents.Overload(time: at(20.412), source: "app:com.google.Chrome", receiver: "rx-homepod", detail: warn)])
        XCTAssertEqual(twice.count, 2)
        // The burst notice counts a stall once too.
        let chrome = (time: at(10.000), source: "app:com.google.Chrome")
        XCTAssertTrue(AudioGlitchAdvisor.isSameStall(receiver: "rx-homepod", source: "app:com.apple.Music", now: at(10.003), last: chrome))
        XCTAssertFalse(AudioGlitchAdvisor.isSameStall(receiver: "rx-homepod", source: "app:com.google.Chrome", now: at(10.011), last: chrome),
                       "the same stream again: another missed cycle")
        XCTAssertFalse(AudioGlitchAdvisor.isSameStall(receiver: "rx-homepod", source: "app:com.apple.Music", now: at(10.5), last: chrome))
        XCTAssertFalse(AudioGlitchAdvisor.isSameStall(receiver: "", source: "app:com.apple.Music", now: at(10.003), last: chrome),
                       "no receiver: never merged")
    }

    func testSilenceNotPlayingRouteChangesAndClockResetsAreKeptApart() {
        let routes = [AudioIncidents.RouteChange(time: at(100), source: "app:com.apple.Music", receiver: "rx-kitchen",
                                                 kind: .outputStarted)]
        let gaps = [
            gap(10, interval: 2_700, missing: 256, silent: true),
            gap(20, interval: 2_700, missing: 256, silent: true, input: 0),
            gap(100.4, interval: 6_000, missing: 300, source: "app:com.apple.Music", receiver: "rx-kitchen"),
            gap(200, interval: 2_700, missing: 96_000),
            gap(300, interval: 24_000, missing: 1_028, input: 0)]
        XCTAssertEqual(gaps.map { AudioIncidents.kind(of: $0, routes: routes) },
                       [.silence, .notPlaying, .routeChange, .clockReset, .dropout])
        let grouping = AudioIncidents.group(gaps, routes: routes)
        XCTAssertEqual(grouping.setAside, [.silence: 1, .notPlaying: 1, .routeChange: 1, .clockReset: 1])
        XCTAssertEqual(grouping.setAsideJSON["notPlaying"], 1)
        XCTAssertEqual(grouping.incidents.count, 1, "a stall that starved the tap while audio played is still heard")
        // A system-wide change (no receiver) explains every gap beside it.
        let system = [AudioIncidents.RouteChange(time: at(300.5), source: "system", receiver: "", kind: .defaultOutputChanged)]
        XCTAssertEqual(AudioIncidents.kind(of: gaps[4], routes: system), .routeChange)
        // A receiver swap: gaps 0.3 s apart on two receivers are two incidents.
        let swapped = AudioIncidents.group([gap(400, interval: 9_000, missing: 300),
                                            gap(400.3, interval: 9_000, missing: 300, receiver: "rx-kitchen")])
        XCTAssertEqual(swapped.incidents.map(\.receiver), ["rx-homepod", "rx-kitchen"])
        // A sample time that moved back re-anchors the detector: no gap at all.
        var detector = AudioIOGapDetector()
        XCTAssertEqual(detector.observe(sampleTime: 10_000, valid: true, frames: 128), 0)
        XCTAssertEqual(detector.observe(sampleTime: 512, valid: true, frames: 128), 0)
    }

    func testAGapsContextFitsOneRingRecordAndSaturates() {
        let context = AudioGapContext(missingFrames: 1_028, intervalMicros: 24_154, cause: .lateEntry, silentBefore: false,
                                      sampleTimeValid: true, inputFrames: 128, frames: 128, renderBeforeMicros: 30,
                                      renderAfterMicros: 1_210)
        let words = context.packed
        XCTAssertEqual(AudioGapContext(value: words.value, extra: words.extra), context)
        XCTAssertLessThan(words.value, 1 << 56, "the event log's signed value carries it unchanged")
        let huge = AudioGapContext(missingFrames: 50_000_000, intervalMicros: 400_000_000, cause: .clockJump, silentBefore: true,
                                   sampleTimeValid: false, inputFrames: 70_000, frames: 70_000, renderBeforeMicros: 100_000,
                                   renderAfterMicros: 100_000)
        let saturated = AudioGapContext(value: huge.packed.value, extra: huge.packed.extra)
        XCTAssertEqual(saturated.missingFrames, 0xFF_FFFF)
        XCTAssertEqual(saturated.intervalMicros, 0xFFF_FFFF)
        XCTAssertEqual(saturated.inputFrames, 0xFFFF)
        XCTAssertEqual(saturated.frames, 0xFFFF)
        XCTAssertEqual(saturated.renderBeforeMicros, 0xFFFF)
        XCTAssertEqual(saturated.renderAfterMicros, 0xFFFF)
        XCTAssertEqual(saturated.cause, .clockJump)
        XCTAssertTrue(saturated.silentBefore)
        XCTAssertFalse(saturated.sampleTimeValid)
        XCTAssertTrue(AudioGapContext(inputFrames: 0).inputMissing)
        XCTAssertEqual(AudioGapContext.packGap(missingFrames: -5, intervalMicros: 0, cause: 0, silentBefore: false,
                                               sampleTimeValid: false), 0)
    }

    func testAReceiverIsAStableHashWithNothingOfItsUID() {
        let uid = "AirPlay:HomePod-Living-Room-0A1B2C3D"
        let key = AudioReceiverKey.make(uid: uid)
        XCTAssertEqual(key, AudioReceiverKey.make(uid: uid), "the same on every call (and launch: not Swift's Hasher)")
        XCTAssertNotEqual(key, AudioReceiverKey.make(uid: uid + "x"))
        XCTAssertTrue(key.hasPrefix("rx-"))
        XCTAssertEqual(key.count, 11)
        XCTAssertFalse(key.lowercased().contains("homepod"))
        XCTAssertEqual(AudioReceiverKey.make(uid: "a"), "rx-296230c0", "FNV-1a of \"a\" is 0xaf63dc4c8601ec8c, folded")
        XCTAssertEqual(AudioReceiverKey.make(uid: ""), "")
    }

    func testAMarkNamesTheGapHeardAfterTheReceiversLatencyAndAReaction() {
        let incidents = AudioIncidents.group(eveningGaps).incidents
        let latency = ["rx-homepod": 2.0]
        // Rendered at 21:20:53.857, heard about 2 s later, marked 3 s after that.
        XCTAssertEqual(AudioMarkMatch.likelyHeard(incidents, markedAt: at(1_258.9), latency: latency).map(\.start), [at(1_253.857)])
        XCTAssertTrue(AudioMarkMatch.likelyHeard(incidents, markedAt: at(1_252), latency: latency).isEmpty,
                      "a gap can't follow the press that names it")
        // Sixteen seconds on: past the reaction for a receiver 2 s behind, within it for one 7 s behind.
        XCTAssertTrue(AudioMarkMatch.likelyHeard(incidents, markedAt: at(1_270.5), latency: latency).isEmpty)
        XCTAssertEqual(AudioMarkMatch.likelyHeard(incidents, markedAt: at(1_270.5), latency: ["rx-homepod": 7]).count, 1)
        // Each receiver's latency: as reported, or assumed for AirPlay.
        XCTAssertEqual(AudioMarkMatch.latencies([["receiver": "rx-a", "airPlay": true, "latencySeconds": 1.8],
                                                 ["receiver": "rx-b", "airPlay": true],
                                                 ["bundleID": "com.apple.Music"]]),
                       ["rx-a": 1.8, "rx-b": AudioMarkMatch.assumedAirPlayLatency])
        // The mark's window reaches back by the latency; the summary with it.
        XCTAssertFalse(AudioMarkMatch.inWindow(at(-11), mark: at(0), latency: 0))
        XCTAssertTrue(AudioMarkMatch.inWindow(at(-11), mark: at(0), latency: 2))
        XCTAssertFalse(AudioMarkMatch.inWindow(at(10.5), mark: at(0), latency: 2))
    }

    @MainActor
    func testTheMarksSummaryReachesBackByTheLatency() {
        let gap = AudioEventLog.Event(time: at(-11), kind: .cycleGap, source: "app:com.google.Chrome", value: 1_028)
        XCTAssertEqual(AudioGlitchMarker.summarize([gap], around: at(0)).gaps, 0, "eleven seconds before: outside ±10 s")
        XCTAssertEqual(AudioGlitchMarker.summarize([gap], around: at(0), latency: 2).gaps, 1, "heard two seconds later: inside")
    }

    // MARK: Phase 2 — a stable-mode proposal, recorded only

    func testTwoIndependentIncidentsWithinThirtyMinutesProposeOnce() {
        let incidents = AudioIncidents.group(eveningGaps).incidents
        let proposals = AudioStableModeAdvisor.proposals(for: incidents)
        XCTAssertEqual(proposals.count, 1, "21:46 makes two in 30 min; 21:52 is within the cooldown")
        XCTAssertEqual(proposals.first?.time, at(2_770.406))
        XCTAssertEqual(proposals.first?.incidentStarts, [at(1_253.857), at(2_770.406)])
        XCTAssertEqual(proposals.first?.path, "macOS playback")
        XCTAssertEqual(proposals.first?.json["applied"] as? Bool, false)
        // After the cooldown a pattern that goes on proposes again; one incident alone never does.
        let later = [gap(4_700, interval: 9_000, missing: 300), gap(4_800, interval: 9_000, missing: 300, receiver: "rx-kitchen")]
        let again = AudioStableModeAdvisor.proposals(for: AudioIncidents.group(eveningGaps + later).incidents)
        XCTAssertEqual(again.map(\.time), [at(2_770.406), at(4_700)])
        XCTAssertEqual(again.map(\.receiver), ["rx-homepod", "rx-homepod"])
        XCTAssertFalse(AudioStableModeAdvisor.proposes(at: at(0), starts: [at(0)], lastProposal: nil))
        XCTAssertFalse(AudioStableModeAdvisor.proposes(at: at(1_000), starts: [at(0), at(1_000)], lastProposal: at(1_200)),
                       "an incident read late doesn't propose before the last proposal")
    }

    func testStableModeNamesWhatWouldKeepMacOSPlaybackFromTakingOver() {
        let clean = AudioRouteFacts(source: "app:com.google.Chrome", receiver: "rx-homepod")
        XCTAssertEqual(AudioStableModeAdvisor.blockers([clean]), [])
        var muted = clean
        muted.source = "app:com.apple.Music"
        muted.muted = true
        var quiet = clean
        quiet.gain = 0.8
        var routed = clean
        routed.separateOutput = true
        var shaped = clean
        shaped.effects = ["master EQ", "app EQ"]
        let reasons = AudioStableModeAdvisor.blockers([clean, muted, quiet, routed, shaped])
        XCTAssertEqual(reasons, ["muted app", "volume under 100%", "app sent to its own output", "effects: master EQ, app EQ"])
        let blocked = AudioStableModeProposal(time: at(0), receiver: "rx-homepod", incidentStarts: [at(-600), at(0)], blockedBy: reasons)
        XCTAssertTrue(blocked.path.hasPrefix("none yet"))
        XCTAssertTrue(blocked.detail.hasSuffix("(recorded only)"))
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: blocked.json))
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: shaped.json))
    }

    func testTheLedgerTakesTheEveningInArrivalOrderAndProposesOnce() {
        // Each overload as reported; each gap when its ring is read; the
        // second burst's .416 (another app's stream) read before its .406.
        let gaps = eveningGaps, overloads = eveningOverloads
        let arrival: [AudioEventLog.Event] = [event(overloads[0]), event(gaps[0]), event(overloads[1]), event(gaps[1]),
                                              event(overloads[2]), event(overloads[3]), event(gaps[3]), event(gaps[2]),
                                              event(overloads[4]), event(gaps[4])]
        var ledger = AudioIncidentLedger()
        ledger.facts = [AudioRouteFacts(source: "app:com.google.Chrome", receiver: "rx-homepod", effects: ["master EQ"])]
        var made: [AudioStableModeProposal] = []
        for event in arrival { made += ledger.ingest(event, sampleRate: 48_000) }
        XCTAssertEqual(ledger.grouping.incidents.count, 3)
        XCTAssertEqual(ledger.grouping.incidents.map { $0.overloads.count }, [2, 2, 1])
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(ledger.proposals, made)
        let proposal = made.first
        XCTAssertGreaterThanOrEqual(proposal?.time ?? .distantPast, at(2_770.406))
        XCTAssertLessThanOrEqual(proposal?.time ?? .distantFuture, at(2_770.416))
        XCTAssertEqual(proposal?.blockedBy, ["effects: master EQ"], "the EQ in effect blocks macOS playback")
        XCTAssertEqual(ledger.grouping.incidents.first?.gaps.first?.chain?.effects, ["master EQ"], "each gap keeps its chain")
    }

    func testTheEventLogTurnsRingRecordsIntoIncidentsAndAProposal() throws {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticksPerSecond = 1e9 * Double(timebase.denom) / Double(timebase.numer)
        let now = mach_absolute_time()
        try XCTSkipIf(Double(now) < 10 * ticksPerSecond, "the host clock started under 10 s ago")
        let log = AudioEventLog(polls: false)
        let ring = AudioEventRing(capacity: 16)
        let source = log.register(name: "app:com.google.Chrome", receiver: "rx-homepod", session: 7, sampleRate: 48_000, rings: [ring])
        func push(secondsAgo: Double, missing: Int) {
            let words = AudioGapContext(missingFrames: missing, intervalMicros: 24_000, cause: .lateEntry, inputFrames: 128,
                                        frames: 128).packed
            ring.push(.gapContext, value: words.value, extra: words.extra, host: now - UInt64(secondsAgo * ticksPerSecond))
        }
        push(secondsAgo: 6, missing: 1_028)
        push(secondsAgo: 5.6, missing: 256)
        push(secondsAgo: 0.6, missing: 504)
        log.record(.overload, source: "app:com.google.Chrome", receiver: "rx-homepod", session: 7,
                   detail: "kAudioDeviceProcessorOverload · memory warn", at: Date().addingTimeInterval(-6.01))
        log.poll()
        let snapshot = log.snapshot()
        XCTAssertEqual(snapshot.grouping.incidents.count, 2)
        XCTAssertEqual(snapshot.grouping.incidents.first?.sessions, [7])
        XCTAssertEqual(snapshot.grouping.incidents.first?.overloads.count, 1)
        XCTAssertEqual(snapshot.proposals.count, 1)
        XCTAssertEqual(snapshot.proposals.first?.receiver, "rx-homepod")
        let context = try XCTUnwrap(snapshot.events.first(where: { $0.kind == .gapContext }))
        XCTAssertEqual(context.receiver, "rx-homepod")
        XCTAssertEqual(context.json["session"] as? UInt64, 7)
        XCTAssertEqual(context.json["missingFrames"] as? Int, 1_028)
        XCTAssertTrue(context.detail.contains("input 128 of 128 frames"))
        XCTAssertTrue(snapshot.events.contains { $0.kind == .stableModeProposal && $0.detail.hasSuffix("(recorded only)") })
        let payload = AudioDiagnostics.payload(captures: [:], outputs: [:], log: log)
        XCTAssertEqual((payload["incidents"] as? [[String: Any]])?.count, 2)
        XCTAssertEqual((payload["stableModeProposals"] as? [[String: Any]])?.count, 1)
        XCTAssertNotNil(payload["gapsSetAside"] as? [String: Int])
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: payload), "audio-health.json stays serialisable")
        log.unregister(source)
    }

    // MARK: What the code may and may not do

    func testAPathChangeSaysWhyBeforeItHappens() throws {
        XCTAssertEqual(AirPlayDirectPolicy.reason(for: .recreate, session: .direct, wantsDirect: true, sameDevice: false,
                                                  needsRebuild: true, idleSeconds: 0),
                       "rebuilt: the receiver's rate, layout or availability changed")
        XCTAssertEqual(AirPlayDirectPolicy.reason(for: .recreate, session: .direct, wantsDirect: true, sameDevice: false,
                                                  needsRebuild: false, idleSeconds: 0), "rebuilt: the app's receiver changed")
        XCTAssertEqual(AirPlayDirectPolicy.reason(for: .detach, session: .direct, wantsDirect: true, sameDevice: true,
                                                  needsRebuild: false, idleSeconds: 301), "released after 301 s without playing")
        XCTAssertEqual(AirPlayDirectPolicy.reason(for: .downgrade, session: .direct, wantsDirect: true, sameDevice: true,
                                                  needsRebuild: false, idleSeconds: 0), "muted: the stream is released, the tap kept")
        XCTAssertNil(AirPlayDirectPolicy.reason(for: .keep, session: .direct, wantsDirect: true, sameDevice: true,
                                                needsRebuild: false, idleSeconds: 0))
        let engine = try source("AllOfMacOS/Services/AppAudioEngine.swift")
        let recreate = try XCTUnwrap(engine.range(of: "notePathChange(.recreate"))
        let stop = try XCTUnwrap(engine.range(of: "stop(pid: app.pid)", range: recreate.upperBound..<engine.endIndex))
        XCTAssertLessThan(recreate.lowerBound, stop.lowerBound, "the reason is written before the session goes")
        XCTAssertTrue(AudioIncidents.routeKinds.contains(.pathChange))
    }

    func testTheIOThreadOnlyFillsNumbersAndNothingIsSwitched() throws {
        let stream = try source("AllOfMacOS/Services/AirPlayDirectStream.swift")
        let io = stream.components(separatedBy: "private func render(input:")[1].components(separatedBy: "// MARK: Control side")[0]
        XCTAssertEqual(io.components(separatedBy: "events.push(.gapContext").count, 2, "one record per gap, when its cycle ends")
        XCTAssertFalse(io.contains("AudioEventLog.shared"), "the IO thread never takes the log's lock")
        XCTAssertFalse(io.contains("\\("), "no string formatting on the IO thread")
        let incidents = try source("AllOfMacOS/Services/AudioHomePod/AudioIncidents.swift")
        for switchOver in ["setAirPlayProcessingEnabled", "fallBackToNativeAirPlay", "stop(pid:", "AudioDeviceStop"] {
            XCTAssertFalse(incidents.contains(switchOver), "a proposal switches nothing: \(switchOver)")
        }
        let marker = try source("AllOfMacOS/Services/AudioGlitchMarker.swift")
        for key in ["\"incidents\"", "\"likelyHeard\"", "\"stableModeProposals\"", "\"receiverLatencySeconds\""] {
            XCTAssertTrue(marker.contains(key), key)
        }
        let engine = try source("AllOfMacOS/Services/AppAudioEngine.swift")
        XCTAssertTrue(engine.contains("AudioEventLog.shared.setRouteFacts(facts)"), "the advisor checks against the chains in effect")
        XCTAssertTrue(engine.contains("route[\"chain\"] = routeFacts(session).json"), "a mark keeps the chain in effect")
    }
}
