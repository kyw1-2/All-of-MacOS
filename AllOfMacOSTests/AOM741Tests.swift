import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.41: the 7.40.2 UI/UX and accessibility review's first fixes (one
/// capture under the stage and the inspector, captures told apart, Return
/// that never sends a search away, guide text at 4.5:1, the shelf and the
/// apps before their settings, a retry beside "scan incomplete") and a
/// HomePod history that outlives the app.
@MainActor
final class AOM741Tests: XCTestCase {
    // MARK: Capture (C1, C2)

    func testCapturesOfOneKindAreToldApartByTimeAndSize() {
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let when = date.formatted(date: .abbreviated, time: .shortened)
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 816, height: 1170),
                       "Area capture, \(when), 816 × 1170")
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Safari", kind: "Window", capturedAt: date, width: 1440, height: 900),
                       "Safari, Window, \(when), 1440 × 900")
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 0, height: 0),
                       "Area capture, \(when)", "no size before the pixels are known")
        let later = date.addingTimeInterval(60)
        XCTAssertNotEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 816, height: 1170),
                          CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: later, width: 816, height: 1170))
    }

    // MARK: Launcher (L1)

    func testNoMatchLeavesReturnOnThisMacAndTheAILast() {
        func item(_ id: String) -> QuickCommandPalette.PaletteItem {
            var item = QuickCommandPalette.PaletteItem(id: id, title: id, subtitle: "", icon: "x", section: .fallback,
                                                       primary: .init(title: "Run") {})
            item.placement = .fallback
            return item
        }
        let built = ["fallback.ai", "fallback.g", "fallback.n", "files.search"].map(item)
        XCTAssertEqual(QuickCommandPalette.fallbackOrder(built).map(\.id),
                       ["files.search", "fallback.g", "fallback.n", "fallback.ai"])
        XCTAssertEqual(QuickCommandPalette.fallbackOrder([item("fallback.ai")]).map(\.id), ["fallback.ai"])
        XCTAssertEqual(QuickCommandPalette.fallbackHeader(leadsResults: true, standard: "Search With"), "No Matches on This Mac")
        XCTAssertEqual(QuickCommandPalette.fallbackHeader(leadsResults: false, standard: "Search With"), "Search With")
        // Ranked rows come before the fallbacks, which keep this order.
        let ranked = QuickCommandPalette.PaletteItem(id: "app.zz", title: "zzqv91742 App", subtitle: "", icon: "x",
                                                     section: .applications, primary: .init(title: "Open") {})
        let results = QuickCommandPalette.PaletteSearch.results(for: [ranked] + QuickCommandPalette.fallbackOrder(built),
                                                                query: "zzqv91742")
        XCTAssertEqual(results.first?.id, "app.zz")
        let none = QuickCommandPalette.PaletteSearch.results(for: QuickCommandPalette.fallbackOrder(built), query: "zzqv91742")
        XCTAssertEqual(none.first?.id, "files.search", "Return searches this Mac; it never asks the AI")
    }

    // MARK: HomePod history

    private func record(_ kind: AudioHistoryRecord.Kind, _ seconds: TimeInterval, receiver: String = "rx-1",
                        lost: Double? = nil, pressure: Bool? = nil, version: String = "7.41.0") -> AudioHistoryRecord {
        AudioHistoryRecord(kind: kind, time: Date(timeIntervalSince1970: seconds), receiver: receiver, version: version,
                           detail: "", lostMS: lost, gaps: lost == nil ? nil : 1, memoryPressure: pressure)
    }

    func testHistoryKeepsFourteenDaysWithoutDuplicates() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let old = record(.overload, 2_000_000 - 15 * 86_400)
        let a = record(.incident, 1_990_000.1234, lost: 2.5)
        var grown = a
        grown.lostMS = 7.5
        let merged = AudioIncidentHistory.merged([old, a], adding: [grown, record(.overload, 1_995_000)], now: now)
        XCTAssertEqual(merged.count, 2, "past the retention goes; the same incident is one record")
        XCTAssertEqual(merged.first?.lostMS, 7.5, "a grown incident replaces its first reading")
        XCTAssertEqual(merged.map(\.kind), [.incident, .overload], "oldest first")
        let many = (0..<10).map { record(.overload, 1_999_000 + Double($0)) }
        XCTAssertEqual(AudioIncidentHistory.merged([], adding: many, now: now, limit: 4).map(\.time.timeIntervalSince1970),
                       [1_999_006, 1_999_007, 1_999_008, 1_999_009], "the newest stay")
    }

    func testRecordsReadBackKeepTheirKeys() throws {
        let original = record(.incident, 1_796_820_201.5870461, lost: 57.08, pressure: true)
        let data = try AudioIncidentHistory.encoder.encode([original])
        let decoded = try AudioIncidentHistory.decoder.decode([AudioHistoryRecord].self, from: data)
        XCTAssertEqual(decoded.first?.key, original.key, "milliseconds survive the file")
        XCTAssertEqual(AudioIncidentHistory.merged(decoded, adding: [original], now: original.time).count, 1)
    }

    func testAMarkerFromAnotherRunIsARunThatEndedWhileStreaming() throws {
        let started = Date(timeIntervalSince1970: 1_796_700_000)
        let marker = AudioStreamMarker(pid: 4208, version: "7.40.1", started: started, receivers: ["rx-d2f2da87"])
        XCTAssertNil(AudioIncidentHistory.endedWhileStreaming(nil, currentPID: 36104, now: started))
        XCTAssertNil(AudioIncidentHistory.endedWhileStreaming(marker, currentPID: 4208, now: started), "this run's own marker")
        let ended = try XCTUnwrap(AudioIncidentHistory.endedWhileStreaming(marker, currentPID: 36104, now: started.addingTimeInterval(3_600)))
        XCTAssertEqual(ended.kind, .endedWhileStreaming)
        XCTAssertEqual(ended.version, "7.40.1")
        XCTAssertEqual(ended.receiver, "rx-d2f2da87")
        XCTAssertTrue(ended.detail.contains("60 min after the stream began"), ended.detail)
    }

    func testTheCheckSummarisesTheLastFourteenDays() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertNil(AudioIncidentHistory.summary([], now: now))
        XCTAssertNil(AudioIncidentHistory.summary([record(.proposal, 1_999_000)], now: now), "a proposal alone says nothing new")
        let records = [record(.overload, 1_999_000, pressure: true), record(.overload, 1_999_100, pressure: false),
                       record(.incident, 1_999_200, lost: 57.08)]
        XCTAssertEqual(AudioIncidentHistory.summary(records, now: now),
                       "In the last 14 days: 2 missed deadlines (1 while memory was short); 1 dropout (57 ms of audio); "
                       + "no interrupted stream was recorded.")
        let ended = record(.endedWhileStreaming, 1_999_300, version: "7.40.1")
        let text = AudioIncidentHistory.summary([ended], now: now) ?? ""
        let when = ended.time.formatted(date: .abbreviated, time: .shortened)
        XCTAssertEqual(text, "In the last 14 days: AOM ended while streaming once. "
                       + "Last stream started \(when) with AOM 7.40.1 (end time unknown).")
    }

    func testAStreamLeavesAMarkerUntilItStopsAndAQuitIsClean() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AOM741History-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent(AudioIncidentHistory.markerName)
        let history = AudioIncidentHistory(directory: directory, version: "7.41.0")
        history.streamStarted(session: 1, receiver: "rx-a")
        history.streamStarted(session: 2, receiver: "rx-a")
        _ = history.snapshot()
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "written while a stream plays")
        history.streamStopped(session: 1)
        _ = history.snapshot()
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "one stream still plays")
        history.streamStopped(session: 2)
        _ = history.snapshot()
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        history.streamStarted(session: 3, receiver: "rx-b")
        history.closeCleanly()
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "a quit is clean")

        // A marker another process left becomes one record at the next start.
        let left = AudioStreamMarker(pid: getpid() &+ 1, version: "7.40.1", started: Date(), receivers: ["rx-a"])
        try AudioIncidentHistory.encoder.encode(left).write(to: marker)
        let next = AudioIncidentHistory(directory: directory, version: "7.41.0")
        next.start(log: AudioEventLog(polls: false))
        XCTAssertEqual(next.snapshot().map(\.kind), [.endedWhileStreaming])
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        let reread = AudioIncidentHistory(directory: directory, version: "7.41.0")
        XCTAssertEqual(reread.snapshot().map(\.version), ["7.40.1"], "kept on disk")
    }
}
