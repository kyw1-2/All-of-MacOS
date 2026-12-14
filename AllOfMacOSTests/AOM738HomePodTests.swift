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

}
