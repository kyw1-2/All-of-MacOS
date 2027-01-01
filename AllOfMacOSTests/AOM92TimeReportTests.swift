@testable import AllOfMacOS
import XCTest

/// 9.2 (the 9.1 review, item 14): a report whose window was covered threw its
/// finished days away and showed short sums while it read them again.
@MainActor
final class AOM92TimeReportTests: XCTestCase {
    func testACoveredReportKeepsItsDays() async {
        let tracker = TimeTracker.shared
        await tracker.readPastDays(7)
        XCTAssertEqual(tracker.unreadDays(7), 0)
        tracker.reportShows(false, keeping: 0.05)
        tracker.reportShows(true)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(tracker.unreadDays(7), 0, "back in a moment: nothing is read again")
        tracker.reportShows(false, keeping: 0.05)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(tracker.unreadDays(7), 0, "out of sight for long: the days are let go")
        await tracker.readPastDays(7)
        XCTAssertEqual(tracker.unreadDays(7), 0)
    }

    func testDaysReadAfterHiddenReportExpiryAreReleasedAgain() async {
        let tracker = TimeTracker.shared
        defer { tracker.reportShows(true) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        tracker.reportShows(false, keeping: 0.05)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(tracker.unreadDays(7, now: now), 0)
        await tracker.readPastDays(7, now: now)
        XCTAssertEqual(tracker.unreadDays(7, now: now), 0, "available for export")
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(tracker.unreadDays(7, now: now), 0)
    }

    // MARK: Re-review 13-1

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func ledger(_ samples: [(seconds: Double, app: String, title: String?)]) -> TimeLedger {
        var ledger = TimeLedger()
        for sample in samples {
            ledger.record(bundleID: sample.app, app: sample.app, title: sample.title, at: start.addingTimeInterval(sample.seconds), idle: false)
        }
        return ledger
    }

    func testPendingDayReplaysSamplesBeforeRolloverAndIgnoresStaleRead() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(), day = TimeTracker.dayKey(now)
        let prior = TimeTracker.dayKey(now.addingTimeInterval(-86400 * 2))
        let file = directory.appendingPathComponent(prior + ".json")
        let original = ledger([(0, "editor", nil), (30, "editor", nil)]).kept
        try JSONEncoder().encode(original).write(to: file)
        let tracker = TimeTracker { key in
            XCTAssertFalse(Thread.isMainThread)
            return TimeTracker.openDay(directory.appendingPathComponent(key + ".json"))
        }
        tracker.loadDay(prior)
        let begin = start.addingTimeInterval(120)
        for offset in [0.0, 20.0] {
            tracker.sample { $0.record(bundleID: "mail", app: "Mail", title: nil, at: begin.addingTimeInterval(offset), idle: false) }
        }
        // No turn of the main queue between the two opens.
        tracker.loadDay(day)
        for offset in [0.0, 40.0] {
            tracker.sample { $0.record(bundleID: "notes", app: "Notes", title: nil, at: now.addingTimeInterval(offset), idle: false) }
        }
        await tracker.readPastDays(1, now: now)
        tracker.save()
        let previous = TimeTracker.openDay(file).segments
        XCTAssertEqual(previous.first, original.first)
        XCTAssertEqual(previous.map(\.duration), [30, 20])
        XCTAssertEqual(tracker.segments(on: [day])[0].map(\.duration), [40])
        let saved = TimeTracker.openDay(directory.appendingPathComponent(day + ".json")).segments
        XCTAssertEqual(saved.map(\.app), ["Notes"])
    }

    func testTimeSaveLeavesUnreadableDayWhenMoveFails() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("2026-12-25.json")
        XCTAssertEqual(TimeTracker.openDay(file).destination, file)
        let original = Data("partial day".utf8)
        try original.write(to: file)
        let opened = TimeTracker.openDay(file) { _, _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertNotEqual(opened.destination, file)
        XCTAssertTrue(TimeTracker.isDayRecord(opened.destination.lastPathComponent))
        let records = ledger([(0, "editor", nil), (30, "editor", nil)]).kept
        try JSONEncoder().encode(records).write(to: opened.destination, options: .atomic)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(TimeTracker.openDay(opened.destination).segments, records)
        XCTAssertEqual(TimeTracker.openDay(file).destination, file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testClockRollbackDoesNotShortenCompletedWork() {
        let live = ledger([(0, "editor", nil), (30, "editor", nil), (5, "editor", nil)])
        XCTAssertEqual(live.kept.map(\.duration), [30])
        var switched = ledger([(0, "editor", nil), (30, "editor", nil)])
        switched.switched(to: "browser", app: "Browser", at: start.addingTimeInterval(5), idle: false)
        XCTAssertEqual(switched.kept.map(\.duration), [30])
    }

    func testReloadKeepsSeparateProjectsInTheSameApp() throws {
        let live = ledger([(0, "editor", "First"), (15, "editor", "First"),
                           (25, "editor", "Second"), (45, "editor", "Second")])
        XCTAssertEqual(live.kept.map(\.duration), [15, 30])
        let saved = try JSONEncoder().encode(live.kept)
        var resumed = TimeLedger(segments: try JSONDecoder().decode([TimeSegment].self, from: saved))
        XCTAssertEqual(resumed.kept, live.kept)
        resumed.record(bundleID: "other", app: "Other", title: nil, at: start.addingTimeInterval(90), idle: false)
        XCTAssertEqual(resumed.kept, live.kept)
    }

    func testATitleThatKeepsChangingIsStillTimeWithItsApp() {
        let player = ledger(stride(from: 0.0, through: 3_600, by: 5).map { ($0, "player", "Song \($0)") })
        XCTAssertEqual(TimeReport.total(player.kept), 3_600)
        XCTAssertLessThanOrEqual(player.segments.count, 2, "the day's list doesn't grow with it")
        // A title that stays gets a row of its own.
        let mixed = ledger((0..<4).map { (Double($0) * 5, "a", "x\($0)") } + (4...10).map { (Double($0) * 5, "a", "Report") })
        XCTAssertEqual(TimeReport.total(mixed.kept), 50)
        XCTAssertEqual(mixed.kept.last?.title, "Report")
    }

    func testAGlanceAtAnotherAppIsNobodysTime() {
        let work = (0...6).map { (Double($0) * 5, "editor", "doc" as String?) }
        let after = (8...12).map { (Double($0) * 5, "editor", "doc" as String?) }
        let day = ledger(work + [(35, "chat", nil)] + after)
        XCTAssertEqual(day.kept.map(\.bundleID), ["editor", "editor"])
        XCTAssertEqual(TimeReport.total(day.kept), 30 + 25, "the five seconds of the glance aren't the editor's")
    }

    func testTimeAsleepIsNotTimeWithTheAppInFront() {
        let night = ledger((0...6).map { (Double($0) * 5, "editor", nil) } + [(28_800, "editor", nil), (28_805, "editor", nil), (28_810, "editor", nil)])
        XCTAssertEqual(TimeReport.total(night.kept), 40)
    }

    // MARK: Re-review 13-7

    func testTheAppBeforeWasInFrontUntilAnotherCame() {
        var ledger = TimeLedger()
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        ledger.record(bundleID: "editor", app: "Editor", title: "doc", at: at(0), idle: false)
        ledger.record(bundleID: "editor", app: "Editor", title: "doc", at: at(10), idle: false)
        ledger.switched(to: "mail", app: "Mail", at: at(17), idle: false)
        ledger.record(bundleID: "mail", app: "Mail", title: "Inbox", at: at(17.1), idle: false)
        ledger.record(bundleID: "mail", app: "Mail", title: "Inbox", at: at(27), idle: false)
        ledger.switched(to: "bank", app: "Bank", at: at(40), idle: true) // an excluded app
        ledger.record(bundleID: nil, app: "", title: nil, at: at(70), idle: true)
        XCTAssertEqual(ledger.kept.map(\.bundleID), ["editor", "mail"])
        XCTAssertEqual(ledger.kept.map(\.duration), [17, 23], "to the second, whenever the samples were")
        XCTAssertEqual(ledger.kept.last?.title, "Inbox")
    }

    func testAnAppThatComesToTheFrontAgainGoesOn() {
        var ledger = TimeLedger()
        ledger.record(bundleID: "a", app: "A", title: "doc", at: start, idle: false)
        ledger.record(bundleID: "a", app: "A", title: "doc", at: start.addingTimeInterval(10), idle: false)
        ledger.switched(to: "a", app: "A", at: start.addingTimeInterval(12), idle: false)
        ledger.record(bundleID: "a", app: "A", title: "doc", at: start.addingTimeInterval(22), idle: false)
        XCTAssertEqual(ledger.segments.count, 1)
        XCTAssertEqual(ledger.kept.first?.duration, 22)
    }

    func testATitleOnlyOneSampleSawHasNoRow() {
        let day = ledger((0...4).map { (Double($0) * 10, "a", "Report") } + [(50, "a", "Loading")] + (6...9).map { (Double($0) * 10, "a", "Report") })
        XCTAssertEqual(TimeReport.total(day.kept), 90)
        XCTAssertEqual(day.kept.map(\.title), ["Report"], "one row, not one before and one after")
        // Song after song, ten seconds apart: one row, and all of the time.
        let player = ledger(stride(from: 0.0, through: 3_600, by: 10).map { ($0, "player", "\($0)") })
        XCTAssertEqual(TimeReport.total(player.kept), 3_600)
        XCTAssertLessThanOrEqual(player.segments.count, 2)
    }

    func testNobodyThereIsLookedForLessOften() {
        XCTAssertEqual(TimeTracker.nextLook(idle: false, titles: true), 10)
        XCTAssertEqual(TimeTracker.nextLook(idle: true, titles: true), 30)
        XCTAssertEqual(TimeTracker.nextLook(idle: false, titles: false), 30, "macOS says when the app changes")
        XCTAssertLessThan(TimeTracker.nextLook(idle: true, titles: false) * 1.2 * 2, TimeLedger.longestGap, "a look may be late")
    }

    /// 13-5: the finished days are added up once, and today's sums are added to theirs.
    func testTwoStretchesAddUpToOne() {
        func segment(_ at: Double, _ length: Double, _ app: String, _ title: String? = nil) -> TimeSegment {
            TimeSegment(start: start.addingTimeInterval(at), end: start.addingTimeInterval(at + length), bundleID: app, app: app, title: title)
        }
        let project = TimeProject(name: "Essay", match: "essay", rate: 30)
        let earlier = [segment(-90_000, 600, "editor", "Essay.txt"), segment(-89_000, 120, "mail")]
        let today = [segment(0, 1_200, "editor", "Essay.txt"), segment(1_300, 60, "player")]
        let whole = TimeReport.Sums(today + earlier, projects: [project])
        XCTAssertEqual(TimeReport.Sums(today, projects: [project]).adding(TimeReport.Sums(earlier, projects: [project])), whole)
        XCTAssertEqual(whole.total, 1_980)
        XCTAssertEqual(TimeReport.byApp(whole).map(\.id), ["editor", "mail", "player"])
        XCTAssertEqual(TimeReport.byProject(whole, projects: [project]).first?.amount, 15)
    }

    /// 13-5: the report has its sums after the days were read, and keeps them while it is out of sight.
    func testTheReportAddsUpInTheBackground() async throws {
        let figures = TimeReportFigures(), tracker = TimeTracker.shared
        let question = TimeReportFigures.Question(days: 7, projects: [], erasures: tracker.erasures, isTracking: false)
        let following = Task { await figures.follow(question, in: tracker) }
        for _ in 0..<100 where figures.sums == nil { try await Task.sleep(for: .milliseconds(20)) }
        following.cancel()
        await following.value
        let first = try XCTUnwrap(figures.sums)
        XCTAssertEqual(tracker.unreadDays(7), 0)
        let again = Task { await figures.follow(question, in: tracker) }
        await Task.yield()
        XCTAssertEqual(figures.sums, first, "the same question keeps its answer while it is worked out again")
        again.cancel()
    }
}
