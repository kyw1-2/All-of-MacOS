import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.0-h: Recap's poster and heatmap, the capture card stack and the
/// clipboard strip's card sizes.
@MainActor
final class AOM90RecapTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let now = Date(timeIntervalSince1970: 1_766_400_000) // a Monday, 10:40 UTC

    func testEachFigureComparesWithYourOwnLastWeekInWords() {
        XCTAssertEqual(AOMRecap.Figure(title: "Runs", value: 112, previous: 100).change, "+12 % vs last week")
        XCTAssertEqual(AOMRecap.Figure(title: "Runs", value: 92, previous: 100).change, "\u{2212}8 % vs last week")
        XCTAssertEqual(AOMRecap.Figure(title: "Runs", value: 100, previous: 100).change, "Same as last week")
        XCTAssertEqual(AOMRecap.Figure(title: "Runs", value: 5, previous: 0).change, "None last week")
        XCTAssertEqual(AOMRecap.Figure(title: "Runs", value: 0, previous: 0).change, "Same as last week")
        XCTAssertNil(AOMRecap.Figure(title: "Runs", value: 5, previous: nil).change)
    }

    func testThePosterCountsThisWeekAgainstLastWeek() {
        let hour: TimeInterval = 3_600
        let runs = [now - hour, now - 2 * hour, now - 8 * 86_400]
        let made = [now - 3 * hour, now - 9 * 86_400, now - 10 * 86_400]
        let focus = [(ended: now - hour, minutes: 25), (ended: now - 8 * 86_400, minutes: 50)]
        let recap = AOMRecap.make(runs: runs, focus: focus, made: made, firstSeen: now - 30 * 86_400,
                                  now: now, calendar: calendar)
        XCTAssertFalse(recap.isFirstWeek)
        XCTAssertEqual(recap.figures.map(\.title), ["Automation runs", "Focus minutes", "Captures and copies"])
        XCTAssertEqual(recap.figures.map(\.value), [2, 25, 1])
        XCTAssertEqual(recap.figures.map(\.previous), [1, 50, 2])
        XCTAssertEqual(recap.total, 3)
        XCTAssertEqual(recap.sentence, "This week AOM worked 3 times")
        XCTAssertEqual(recap.days.count, 7)
        XCTAssertEqual(recap.days.last?.start, calendar.startOfDay(for: now), "today is the last bar")
        XCTAssertEqual(recap.days.last?.count, 3)
    }

    func testTheFirstWeekShowsTheNumbersSoFarWithoutComparisons() {
        let recap = AOMRecap.make(runs: [now - 60], focus: [], made: [], firstSeen: now - 2 * 86_400,
                                  now: now, calendar: calendar)
        XCTAssertTrue(recap.isFirstWeek)
        XCTAssertEqual(recap.sentence, "AOM's first week: 1 time so far")
        XCTAssertTrue(recap.figures.allSatisfy { $0.change == nil })
        XCTAssertEqual(AOMRecap.make(runs: [], focus: [], made: [], firstSeen: nil, now: now).sentence,
                       "AOM's first week starts here")
        XCTAssertEqual(AOMRecap.sentence(total: 0, firstWeek: false), "A quiet week for AOM")
    }

    func testHeatmapIsSevenDaysOfHourlyCellsThatNarrowTheLog() {
        let today = calendar.startOfDay(for: now)
        let runs = [today + 9 * 3_600 + 60, today + 9 * 3_600 + 120, today - 86_400 + 23 * 3_600, now + 60]
        let heat = AOMRecap.heat(runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(heat.counts.count, 7)
        XCTAssertTrue(heat.counts.allSatisfy { $0.count == 24 })
        XCTAssertEqual(heat.counts[6][9], 2)
        XCTAssertEqual(heat.counts[5][23], 1)
        XCTAssertEqual(heat.counts.joined().reduce(0, +), 3, "a future run is not counted")
        XCTAssertEqual(heat.busiest, 2)
        XCTAssertEqual(heat.peak?.day, 6)
        XCTAssertEqual(heat.peak?.hour, 9)
        XCTAssertEqual(heat.start(day: 6, hour: 9, calendar: calendar), today + 9 * 3_600)
        XCTAssertNil(heat.start(day: 7, hour: 0, calendar: calendar))
        XCTAssertTrue(AOMRecapHeatmap.cellLabel(start: today, count: 2).hasSuffix(": 2 runs"))
        XCTAssertTrue(AOMRecapHeatmap.cellLabel(start: today, count: 0).hasSuffix(": no runs"))
    }

    /// The punch card's dots grow by area with the count, inside their cell.
    func testPunchCardDotsGrowWithTheCount() {
        XCTAssertEqual(AOMRecapHeatmap.dot(count: 0, busiest: 9), 4)
        XCTAssertEqual(AOMRecapHeatmap.dot(count: 9, busiest: 9), AOMSize.recapHeatCell)
        XCTAssertGreaterThan(AOMRecapHeatmap.dot(count: 4, busiest: 9), AOMRecapHeatmap.dot(count: 1, busiest: 9))
        XCTAssertGreaterThan(AOMRecapHeatmap.dot(count: 1, busiest: 9), AOMRecapHeatmap.dot(count: 0, busiest: 9))
        XCTAssertLessThanOrEqual(AOMRecapHeatmap.dot(count: 50, busiest: 9), AOMSize.recapHeatCell)
    }

    /// White type reads on both ends of a hero's gradient.
    func testHeroGradientsCarryWhiteType() {
        for tint in [AOMTint.roseHero, .indigoHero] {
            for value in [tint.top, tint.bottom] {
                let rgb = AOMRGB(Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
                XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(AOMRGB(1, 1, 1), rgb), 4.5)
            }
        }
    }

    func testRecapPageName() {
        XCTAssertEqual(AOMMainTab.insights.title, "Recap")
    }

    func testCaptureCardsStackThreeAtTheBottomLeft220Wide() {
        XCTAssertEqual(OverlaySize.small.panelWidth, AOMSize.captureCard)
        XCTAssertEqual(AOMSize.captureCard, 220)
        XCTAssertEqual(QuickAccessPolicy.maximumVisible, AOMSize.captureCardLimit)
        XCTAssertEqual(OverlayCorner.pickerOrder.first, .bottomLeft)
        XCTAssertEqual(AOMMotion.islandTransientSeconds, 1.6)
    }

    func testClipboardStripCardsAre180AndResizeFrom140To240() {
        let chrome = ClipboardPanelController.stripChrome
        XCTAssertEqual(ClipboardPanelController.cardSide(height: ClipboardPanelController.defaultHeight - chrome, compact: false), 180)
        XCTAssertEqual(ClipboardPanelController.cardSide(height: ClipboardPanelController.minimumHeight - chrome, compact: false), 140)
        XCTAssertEqual(ClipboardPanelController.cardSide(height: ClipboardPanelController.maximumHeight - chrome, compact: false), 240)
        XCTAssertEqual(ClipboardPanelController.clampedHeight(2_000, visibleHeight: 2_000), ClipboardPanelController.maximumHeight)
        XCTAssertEqual(ClipboardPanelController.clampedHeight(10, visibleHeight: 2_000), ClipboardPanelController.minimumHeight)
    }
}
