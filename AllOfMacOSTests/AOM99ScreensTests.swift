import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.9: what a press answers with, and the small things put right on screen.
@MainActor
final class AOM99ScreensTests: XCTestCase {
    private func until(_ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func testAPageThatHasToBeBuiltComesAfterThePressIsAnswered() async {
        let navigation = AOMNavigation(history: nil, persistsLastPage: false)
        let home = navigation.activity(for: .home), files = navigation.activity(for: .files)
        navigation.isKept = { $0 == .home }
        navigation.selected = .files
        XCTAssertEqual(navigation.shown, .home, "the sidebar answers first")
        XCTAssertTrue(home.isActive)
        await until { navigation.shown == .files }
        XCTAssertEqual(navigation.shown, .files)
        XCTAssertFalse(home.isActive)
        XCTAssertTrue(files.isActive)
        // One that is kept comes with the press.
        navigation.selected = .home
        XCTAssertEqual(navigation.shown, .home)
        XCTAssertTrue(home.isActive)
    }

    func testPagesPassedOnTheWayAreNotBuilt() async {
        let navigation = AOMNavigation(history: nil, persistsLastPage: false)
        navigation.isKept = { _ in false }
        // Each press tells the views once, and so does the page that comes.
        var told = 0
        let follow = navigation.objectWillChange.sink { told += 1 }
        defer { follow.cancel() }
        for tab in [AOMMainTab.audio, .files, .focus] {
            navigation.selected = tab
            XCTAssertEqual(navigation.shown, .home)
        }
        await until { navigation.shown == .focus }
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(told, 4)
        // There and back before a frame: nothing to build.
        navigation.selected = .audio
        navigation.selected = .focus
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(navigation.shown, .focus)
        XCTAssertEqual(told, 6, "the two presses, and no page")
    }

    func testWithoutAPageHostAPageIsShownAtOnce() {
        let navigation = AOMNavigation(history: nil, persistsLastPage: false)
        navigation.selected = .audio
        XCTAssertEqual(navigation.shown, .audio)
        // Out of sight there is no press to answer.
        navigation.isKept = { _ in false }
        navigation.windowVisible = false
        navigation.selected = .files
        XCTAssertEqual(navigation.shown, .files)
    }

    func testARowSpendsNoLineOnAnEmptyOne() {
        XCTAssertEqual(AOMClipWords.closed("Release checklist\n\n• Review\r\n \n• Check\n"), "Release checklist\n• Review\n• Check")
        XCTAssertEqual(AOMClipWords.closed("One line"), "One line")
        XCTAssertEqual(AOMClipWords.closed(""), "")
    }

    func testALimitIsToldByTheClockTheScheduleHas() throws {
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9)))
        let evening = day.addingTimeInterval(9 * 3600 + 300)
        XCTAssertEqual(AgentLimitsMonitor.clock(evening, now: day), "18:05")
        let later = AgentLimitsMonitor.clock(evening.addingTimeInterval(3 * 86400), now: day)
        XCTAssertTrue(later.hasSuffix(" 18:05"), later)
        XCTAssertGreaterThan(later.count, 6, "with its day")
    }
}
