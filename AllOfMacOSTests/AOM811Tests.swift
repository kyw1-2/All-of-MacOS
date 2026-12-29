import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.11: the menu bar panel's lit switches and the 2026-12-18 UI/UX and
/// Ghidra spec (UX-01, UX-03, UX-06, UX-08, UX-12, U-01, U-02).
@MainActor
final class AOM811Tests: XCTestCase {
    // MARK: Menu bar panel

    // MARK: UX-01 launcher footer result

    func testLauncherFeedbackSuccessExpiresAndFailureStays() {
        let start = Date(timeIntervalSince1970: 1_000)
        let ok = LauncherFeedback(kind: .success, text: "Keep Awake: on for 1 hour", postedAt: start)
        XCTAssertTrue(ok.isVisible(at: start.addingTimeInterval(3)))
        XCTAssertFalse(ok.isVisible(at: start.addingTimeInterval(3.6)))
        let failed = LauncherFeedback(kind: .failure, text: "Couldn't reach the display", postedAt: start)
        XCTAssertTrue(failed.isVisible(at: start.addingTimeInterval(6)), "a failure's reason is still there after 6 s")
    }

    func testLauncherFeedbackYieldsToScreenNotice() {
        let now = Date()
        let line = LauncherFeedback(kind: .success, text: "Done", postedAt: now)
        XCTAssertTrue(LauncherFeedback.footerShows(line, screenNotice: nil, now: now))
        XCTAssertFalse(LauncherFeedback.footerShows(line, screenNotice: "Quitting Safari…", now: now))
        XCTAssertFalse(LauncherFeedback.footerShows(nil, screenNotice: nil, now: now))
        XCTAssertFalse(LauncherFeedback.footerShows(.init(kind: .success, text: "  ", postedAt: now), screenNotice: nil, now: now))
    }

    func testLauncherFeedbackFallbackNamesTheResult() {
        XCTAssertEqual(LauncherFeedback.fallbackText(verb: "Turn On", target: "Keep Awake"), "Turn On Keep Awake: done")
        XCTAssertEqual(LauncherFeedback.fallbackText(verb: "Quit Safari…", target: "Safari"), "Quit Safari: done")
        XCTAssertEqual(LauncherFeedback.fallbackText(verb: "Run", target: ""), "Run: done")
    }

    // MARK: UX-06 folder rule conditions

    private func info(_ name: String, added: Date, size: Int64 = 2_000_000) -> FolderRuleFileInfo {
        FolderRuleFileInfo(url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, contentType: "com.adobe.pdf",
                           size: size, dateAdded: added)
    }

    func testConditionChecksGiveVerdictAndActualValue() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let rule = FolderRule(folderID: UUID(), name: "Invoices", conditions: [
            .name(.contains, ["invoice"]),
            .kind(.image),
            .date(.dateAdded, .newerThan, 7, .days),
        ])
        let file = info("2026-12-invoice.pdf", added: now.addingTimeInterval(-3 * 86_400))
        let checks = FolderRuleConditionCheck.checks(rule, file, now: now, exists: { _ in true })
        XCTAssertEqual(checks.map(\.verdict), [.pass, .fail, .pass])
        XCTAssertEqual(checks[0].actual, "2026-12-invoice")
        XCTAssertTrue(checks[1].actual.contains("PDF"), checks[1].actual)
        XCTAssertEqual(checks[2].actual, "3 days ago")
        XCTAssertEqual(checks[0].condition, "Name contains “invoice”")
        XCTAssertEqual(FolderRuleConditionCheck.overall(rule, checks), .doesNotMatch)
    }

    func testConditionChecksAgreeWithTheMatcher() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        var rule = FolderRule(folderID: UUID(), name: "Any", conditions: [.name(.contains, ["zzz"]), .fileExtension(.is, ["pdf"])])
        rule.match = .any
        let file = info("report.pdf", added: now)
        let checks = FolderRuleConditionCheck.checks(rule, file, now: now, exists: { _ in true })
        XCTAssertEqual(FolderRuleConditionCheck.overall(rule, checks) == .matches, FolderRuleMatcher.matches(rule, file, now: now))
    }

    func testVanishedFileCannotBeCheckedRatherThanFailing() {
        let rule = FolderRule(folderID: UUID(), name: "R", conditions: [.name(.contains, ["a"])])
        let checks = FolderRuleConditionCheck.checks(rule, info("a.pdf", added: Date()), now: Date(), exists: { _ in false })
        XCTAssertEqual(checks.map(\.verdict), [.unknown("The file is no longer there")])
        if case .cannotCheck = FolderRuleConditionCheck.overall(rule, checks) {} else { XCTFail("a gone file is not a mismatch") }
    }

    func testConditionAgeWords() {
        XCTAssertEqual(FolderRuleConditionCheck.age(30), "just now")
        XCTAssertEqual(FolderRuleConditionCheck.age(120), "2 minutes ago")
        XCTAssertEqual(FolderRuleConditionCheck.age(3_600), "1 hour ago")
        XCTAssertEqual(FolderRuleConditionCheck.age(-5), "in the future")
    }

    // MARK: U-02 display warmth

    func testWarmthNeutralIsIdentityAndNightCutsBlue() {
        XCTAssertEqual(DisplayWarmth.gain(kelvin: 6500), .neutral)
        XCTAssertEqual(DisplayWarmth.gain(kelvin: 9000), .neutral, "clamped, never cooler than the calibration")
        let night = DisplayWarmth.gain(kelvin: 2700)
        XCTAssertEqual(night.red, 1, accuracy: 0.001)
        XCTAssertGreaterThan(night.green, night.blue)
        XCTAssertLessThan(night.blue, 0.5)
        var previous = DisplayWarmth.gain(kelvin: 1000)
        for kelvin in stride(from: 1500, through: 6500, by: 500) {
            let next = DisplayWarmth.gain(kelvin: kelvin)
            XCTAssertGreaterThanOrEqual(next.blue, previous.blue - 1e-9)
            previous = next
        }
    }

    func testWarmthComposesWithTheDim() {
        let base: [Float] = [0, 0.5, 1]
        let night = DisplayWarmth.gain(kelvin: 2700)
        let blue = DisplayWarmth.compose(base, dim: 0.5, channel: night.blue)
        XCTAssertEqual(blue[2], Float(0.5 * night.blue), accuracy: 0.0001, "dim and warmth multiply on one base")
        XCTAssertEqual(DisplayWarmth.compose(base, dim: 2, channel: 2), base, "never above the calibrated table")
    }

    func testWarmthScheduleWrapsMidnightAndIgnoresAnEmptyWindow() {
        let schedule = WarmthSchedule(enabled: true, nightStartMinute: 20 * 60, nightEndMinute: 7 * 60)
        XCTAssertTrue(schedule.isNight(atMinute: 20 * 60))
        XCTAssertTrue(schedule.isNight(atMinute: 3 * 60))
        XCTAssertFalse(schedule.isNight(atMinute: 7 * 60))
        XCTAssertEqual(schedule.kelvin(atMinute: 23 * 60), DisplayWarmth.nightKelvin)
        XCTAssertNil(schedule.kelvin(atMinute: 12 * 60))
        XCTAssertEqual(schedule.minutesToNextChange(from: 19 * 60 + 59), 1)
        let typo = WarmthSchedule(enabled: true, nightStartMinute: 600, nightEndMinute: 600)
        XCTAssertFalse(typo.isNight(atMinute: 600))
        XCTAssertNil(typo.minutesToNextChange(from: 0))
        XCTAssertNil(WarmthSchedule(enabled: false).kelvin(atMinute: 23 * 60))
        XCTAssertEqual(DisplayWarmthController.effectiveKelvin(manual: 4500, schedule: schedule, minute: 12 * 60), 4500)
        XCTAssertEqual(DisplayWarmthController.effectiveKelvin(manual: 4500, schedule: schedule, minute: 22 * 60), 2700)
        XCTAssertEqual(WarmthSchedule.clock(7 * 60), "07:00")
    }

    // MARK: U-01 display presets

    private let retina = DisplayModeFingerprint(pointWidth: 1512, pointHeight: 982, pixelWidth: 3024, pixelHeight: 1964, refreshRate: 120)

    func testPresetModeMatchingFallsBackToNearestRefresh() {
        let sixty = DisplayModeFingerprint(pointWidth: 1512, pointHeight: 982, pixelWidth: 3024, pixelHeight: 1964, refreshRate: 60)
        let low = DisplayModeFingerprint(pointWidth: 1512, pointHeight: 982, pixelWidth: 1512, pixelHeight: 982, refreshRate: 120)
        XCTAssertEqual(DisplayModeFingerprint.bestMatch(for: retina, in: [sixty, retina]), retina)
        XCTAssertEqual(DisplayModeFingerprint.bestMatch(for: retina, in: [sixty, low]), sixty, "same backing before a lower scale")
        let other = DisplayModeFingerprint(pointWidth: 1280, pointHeight: 800, pixelWidth: 2560, pixelHeight: 1600, refreshRate: 60)
        XCTAssertNil(DisplayModeFingerprint.bestMatch(for: retina, in: [other]))
    }

    func testPresetPlanSkipsWhatIsntConnectedAndLeavesOthersAlone() {
        let preset = DisplayPreset(name: "Desk", displays: [
            "A": .init(name: "Built-in", mode: retina),
            "B": .init(name: "Studio Display", mode: retina),
        ])
        let plan = DisplayPresetPlanner.plan(preset, connected: ["A", "C"])
        XCTAssertEqual(plan.updates.map(\.uuid), ["A"])
        XCTAssertEqual(plan.untouched, ["C"])
        XCTAssertEqual(plan.issues, [.disconnected(name: "Studio Display")])
        XCTAssertEqual(plan.issueSummary, "1 display isn’t connected, skipped")
        let none = DisplayPresetPlanner.plan(preset, connected: ["A"], available: ["A": []])
        XCTAssertEqual(none.updates.count, 1, "unread modes are trusted")
    }

    func testUnavailablePresetModeStillRestoresThatMonitorsBrightness() {
        let preset = DisplayPreset(name: "Desk", displays: [
            "A": .init(name: "Main", mode: retina, brightness: 0.4),
            "B": .init(name: "Side", mode: retina),
            "C": .init(name: "Away", mode: retina, brightness: 0.7)
        ])
        let smaller = DisplayModeFingerprint(pointWidth: 1280, pointHeight: 800, pixelWidth: 2560, pixelHeight: 1600, refreshRate: 60)
        let plan = DisplayPresetPlanner.plan(preset, connected: ["B", "A"], available: ["A": [smaller], "B": [retina]])
        XCTAssertEqual(plan.updates.map(\.uuid), ["A", "B"])
        XCTAssertEqual(plan.updates.map(\.mode), [nil, retina])
        XCTAssertEqual(plan.updates.map(\.brightness), [0.4, nil])
        XCTAssertEqual(plan.issues, [.modeUnavailable(name: "Main"), .disconnected(name: "Away")])
        let only = DisplayPresetPlanner.plan(preset, connected: ["A"], available: ["A": [smaller]])
        XCTAssertTrue(only.canApply)
        XCTAssertFalse(DisplayPresetPlanner.plan(preset, connected: ["B"], available: ["B": [smaller]]).canApply)
    }

    func testPresetGalleryReplacesByNameAndRoundTrips() throws {
        var gallery = DisplayPresetGallery()
        // Whole seconds: the file keeps ISO 8601 dates.
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try gallery.upsert(name: "Desk", displays: ["A": .init(name: "A", mode: retina)], now: when)
        let again = try gallery.upsert(name: "  desk ", displays: ["A": .init(name: "A", mode: retina, brightness: 2)], now: when)
        XCTAssertEqual(first, again)
        XCTAssertEqual(gallery.presets.count, 1)
        XCTAssertEqual(gallery.presets[0].displays["A"]?.brightness, 1, "brightness is clamped")
        XCTAssertThrowsError(try gallery.upsert(name: " ", displays: ["A": .init(name: "A", mode: retina)]))
        XCTAssertThrowsError(try gallery.upsert(name: "Empty", displays: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom811-\(UUID().uuidString)/presets.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try gallery.save(to: url)
        XCTAssertEqual(try DisplayPresetGallery.load(from: url), gallery)
        try Data("{".utf8).write(to: url)
        XCTAssertThrowsError(try DisplayPresetGallery.load(from: url), "a damaged file is reported, not replaced")
    }

    // MARK: UX-03 — focus goes back only where it is safe

    func testFocusReturnsOnlyToAVisibleWindowOfTheActiveApp() {
        XCTAssertTrue(AOMFocusReturn.canRestore(windowVisible: true, appActive: true, responderInWindow: true))
        XCTAssertFalse(AOMFocusReturn.canRestore(windowVisible: true, appActive: false, responderInWindow: true),
                       "another app in front keeps its focus")
        XCTAssertFalse(AOMFocusReturn.canRestore(windowVisible: false, appActive: true, responderInWindow: true))
        XCTAssertFalse(AOMFocusReturn.canRestore(windowVisible: true, appActive: true, responderInWindow: false),
                       "a view that left the window is not focused")
        XCTAssertNil(AOMFocusReturn.capture(nil))
    }

    func testFocusReturnKeepsTheCaretOfATextView() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
                              backing: .buffered, defer: true)
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        text.string = "clipboard search"
        window.contentView = text
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        XCTAssertTrue(window.makeFirstResponder(text))
        text.setSelectedRange(NSRange(location: 4, length: 0))
        let held = AOMFocusReturn.capture(window)
        XCTAssertTrue(held?.responder === text)
        XCTAssertEqual(held?.selection, NSRange(location: 4, length: 0))
    }

    // MARK: UX-08 — Free Up Space tiles

    func testCleanupSummaryReadsSizeAndCount() {
        typealias Summary = SystemToolsModel.CleanupSummary
        XCTAssertEqual(Summary(bytes: 0, count: 0, hidden: 0).text, "Nothing found")
        XCTAssertTrue(Summary(bytes: 2_000_000, count: 1, hidden: 0).text.hasSuffix("in 1 item"))
        XCTAssertTrue(Summary(bytes: 2_000_000, count: 14, hidden: 3).text.hasSuffix("in 14 items"))
        let home = URL(fileURLWithPath: "/tmp/aom-811")
        let review = CleanupReview(title: "Caches", detail: "",
                                   candidates: [CleanupCandidate(url: home.appendingPathComponent("a"), size: 300, note: ""),
                                                CleanupCandidate(url: home.appendingPathComponent("b"), size: 700, note: "")],
                                   selected: [])
        let summary = Summary(review)
        XCTAssertEqual(summary.bytes, 1000)
        XCTAssertEqual(summary.count, 2)
    }

    // MARK: UX-12 — checklist by keyboard

    func testChecklistRunsOnlyOnCommandReturnWithAListedRowChecked() {
        XCTAssertEqual(CleanupReviewContent.runShortcut.key.character, KeyEquivalent.return.character)
        XCTAssertEqual(CleanupReviewContent.runShortcut.modifiers, .command, "Return alone never runs")
        XCTAssertEqual(CleanupReviewContent.toggling("a", in: ["a", "b"]), ["b"])
        XCTAssertEqual(CleanupReviewContent.toggling("c", in: ["a"]), ["a", "c"])
        XCTAssertFalse(CleanupReviewContent.canRun(selected: [], listed: ["a"]))
        XCTAssertFalse(CleanupReviewContent.canRun(selected: ["gone"], listed: ["a"]), "a row no longer listed does not count")
        XCTAssertTrue(CleanupReviewContent.canRun(selected: ["a", "gone"], listed: ["a"]))
        let listed = ["a", "b", "c"].map { CleanupCandidate(url: URL(fileURLWithPath: "/tmp/\($0)"), size: 2, note: $0 == "b" ? "Caches" : "App") }
        let listing = CleanupReviewContent.Listing(listed, inSections: true)
        XCTAssertEqual(listing.position(of: "/tmp/b"), "2 of 3")
        XCTAssertEqual(listing.position(of: "/tmp/x"), "")
        XCTAssertEqual(listing.size(of: ["/tmp/a", "/tmp/c", "/tmp/gone"]), 4)
        XCTAssertEqual(listing.sections.map(\.title), ["App", "Caches"])
        XCTAssertEqual(listing.sections.map(\.items.count), [2, 1])
    }
}
