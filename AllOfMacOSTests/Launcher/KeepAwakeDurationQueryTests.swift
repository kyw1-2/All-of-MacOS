import XCTest
@testable import AOMCore

/// 7.69 (UI/UX spec from the Ghidra pass, item 3): a search that names Keep
/// Awake and one duration is that session; anything else stays a search.
final class KeepAwakeDurationQueryTests: XCTestCase {
    private func minutes(_ text: String) -> Int? { KeepAwakeDurationQuery.parse(text)?.minutes }

    func testKoreanDurations() {
        XCTAssertEqual(minutes("깨우기 45분"), 45)
        XCTAssertEqual(minutes("잠자기 방지 1시간 반"), 90)
        XCTAssertEqual(minutes("잠자기방지 1시간30분"), 90)
        XCTAssertEqual(minutes("카페인 2시간"), 120)
        XCTAssertEqual(minutes("깨어 있기 30분 동안"), 30)
        XCTAssertEqual(minutes("깨우기 20분만"), 20)
    }

    func testEnglishDurations() {
        XCTAssertEqual(minutes("awake 2h"), 120)
        XCTAssertEqual(minutes("Keep Awake for 90 min"), 90)
        XCTAssertEqual(minutes("caffeinate 1h30"), 90)
        XCTAssertEqual(minutes("awake 1.5 hours"), 90)
        XCTAssertEqual(minutes("keep awake 1 hour and 15 minutes"), 75)
        XCTAssertEqual(minutes("awake 45"), 45, "a bare number is minutes")
        XCTAssertEqual(minutes("KEEP   AWAKE 1 h 5 min"), 65)
        XCTAssertEqual(minutes("awake 24h"), 1440)
    }

    func testTheDisplayWord() {
        XCTAssertEqual(KeepAwakeDurationQuery.parse("keep display on for 20 min"),
                       .init(minutes: 20, keepDisplay: true))
        XCTAssertEqual(KeepAwakeDurationQuery.parse("깨우기 화면 10분"), .init(minutes: 10, keepDisplay: true))
        XCTAssertEqual(KeepAwakeDurationQuery.parse("awake 10m"), .init(minutes: 10, keepDisplay: false))
    }

    func testOtherSearchesStaySearches() {
        for text in ["awake", "keep awake", "awake reasons", "awake while app", "깨우기", "45분", "1시간 회의",
                     "awake 0m", "awake 25h", "awake 30m 1h", "awake 1.5", "awake 1h 2h", "awake 반",
                     "awake 1 5", "awake 1 .5 h", "awake 1 and 5 min", "awake 24.001h",
                     "awake awake 20", "awake 20 min caffeine", "awake 2 0분",
                     String(repeating: "awake 1h ", count: 10)] {
            XCTAssertNil(KeepAwakeDurationQuery.parse(text), text)
        }
    }

    func testTheRowTitle() {
        XCTAssertEqual(KeepAwakeDurationQuery.title(minutes: 45), "45 Minutes")
        XCTAssertEqual(KeepAwakeDurationQuery.title(minutes: 1), "1 Minute")
        XCTAssertEqual(KeepAwakeDurationQuery.title(minutes: 60), "1 Hour")
        XCTAssertEqual(KeepAwakeDurationQuery.title(minutes: 90), "1 Hour 30 Minutes")
        XCTAssertEqual(KeepAwakeDurationQuery.title(minutes: 1440), "24 Hours")
    }
}
