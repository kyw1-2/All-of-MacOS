import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.32 "Character" (docs/design-7.32.md): week lines from real history,
/// gauges' data, phrases instead of middle-dot meta, the rounded voice.
@MainActor
final class AOMCharacterTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    func testDailyCountsFillTheLastSevenDaysOldestFirst() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 21))!
        func day(_ offset: Int, hour: Int = 10) -> Date {
            calendar.date(byAdding: .day, value: -offset, to: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now)!)!
        }
        let dates = [day(0), day(0, hour: 1), day(1), day(6), day(7), day(30)]
        XCTAssertEqual(AOMDailyCounts.counts(dates, now: now, calendar: calendar), [1, 0, 0, 0, 0, 1, 2])
        XCTAssertEqual(AOMDailyCounts.total([1, 0, 2]), 3)
        XCTAssertEqual(AOMDailyCounts.counts([Date](), now: now, calendar: calendar), Array(repeating: 0, count: 7))
        XCTAssertEqual(AOMDailyCounts.counts([now], days: 0, now: now, calendar: calendar), [])
    }

    func testSparklinePointsSpanTheFrameAndScaleToTheCeiling() {
        let points = AOMSparkline.points([0, 50, 100], in: CGSize(width: 106, height: 56), ceiling: 100, inset: 3)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0], CGPoint(x: 3, y: 53), "zero sits on the floor")
        XCTAssertEqual(points[1].y, 28, accuracy: 0.001)
        XCTAssertEqual(points[2], CGPoint(x: 103, y: 3), "the ceiling is the top")
        // Without a ceiling the largest value is the top; a single value draws nothing.
        XCTAssertEqual(AOMSparkline.points([2, 4], in: CGSize(width: 20, height: 20), inset: 0).last?.y, 0)
        XCTAssertTrue(AOMSparkline.points([5], in: CGSize(width: 20, height: 20)).isEmpty)
    }

    func testTheCPUHistoryKeepsTheLastMinuteByTime() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var history: [SystemStatusMonitor.CPUSample] = []
        for index in 0..<40 {
            let end = start.addingTimeInterval(Double(index + 1) * 2)
            let sample = SystemStatusMonitor.CPUSample(start: end.addingTimeInterval(-2), end: end, percent: Double(index))
            history = SystemStatusMonitor.appending(sample, to: history, now: end)
        }
        XCTAssertEqual(history.count, 31, "the readings that ended within the last 60 s")
        XCTAssertEqual(history.first?.percent, 9)
        XCTAssertEqual(history.last?.percent, 39)
        // After a 90 s hide nothing of the old minute is left.
        XCTAssertTrue(SystemStatusMonitor.appending(nil, to: history, now: start.addingTimeInterval(80 + 90)).isEmpty)
    }

    func testFiguresReadAsAPhraseNotMiddleDotMeta() {
        let phrase = AOMMeta.phrase(["15 items", "", "2 pinboards", "10 pinned"])
        XCTAssertFalse(phrase.contains("·"))
        XCTAssertTrue(phrase.hasPrefix("15 items, 2 pinboards"))
        XCTAssertTrue(phrase.hasSuffix("10 pinned"))
        XCTAssertEqual(AOMMeta.phrase(["one"]), "one")
        XCTAssertEqual(AOMMeta.phrase([]), "")
    }

    func testPagesFollowTheirReportedArchetypes() {
        XCTAssertEqual(AOMMainTab.tools.archetype, .instrument, "System Tools: gauges first (killer report §5.4)")
        XCTAssertEqual(AOMMainTab.clipboard.archetype, .board, "Clipboard: a board of cards")
        XCTAssertEqual(AOMMainTab.audio.archetype, .instrument)
    }

    func testTheOnFaceMeterRunsAlongTheFilledTrack() {
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 120, level: 0.5), 60)
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 120, level: 1.4), 120, "never past the fill")
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 120, level: -0.2), 0)
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 0, level: 0.8), 0, "a silent track draws nothing")
    }

    func testMemoryGaugeTakesThePressureColourNotTheFill() {
        let hue = Color.blue
        XCTAssertEqual(SystemMetricTint.memory(1, hue: hue), hue)
        XCTAssertEqual(SystemMetricTint.memory(2, hue: hue), AOMColor.warning)
        XCTAssertEqual(SystemMetricTint.memory(4, hue: hue), AOMColor.danger)
        XCTAssertEqual(SystemMetricTint.memory(nil, hue: hue), hue)
    }
}
