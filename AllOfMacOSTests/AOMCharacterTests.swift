import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 7.32 "Character" (docs/design-7.32.md): gauges' data, phrases instead of
/// middle-dot meta, the rounded voice.
@MainActor
final class AOMCharacterTests: XCTestCase {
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

    func testTheOnFaceMeterRunsAlongTheFilledTrack() {
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 120, level: 0.5), 60)
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 120, level: 1.4), 120, "never past the fill")
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 120, level: -0.2), 0)
        XCTAssertEqual(AppAudioOnFaceMeter.barWidth(filled: 0, level: 0.8), 0, "a silent track draws nothing")
    }
}
