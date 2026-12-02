import AppKit
import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 7.36, the agent design skills pass: Anthropic's frontend-design (structure
/// is information, an empty screen invites the next step, no middle-dot meta
/// strings), Vercel's Web Interface Guidelines (content handling, title-style
/// headings) and UI UX Pro Max (data series in the page's colour).
@MainActor
final class AOM736SkillTests: XCTestCase {
    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("AllOfMacOS")

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    // MARK: Activity's event log

    func testTheEventLogFoldsARunIntoOneLineUnderItsDay() {
        // Newest first, as AOMActivityLog.events returns them.
        let events = [
            GestureEvent(gesture: "Button 4", timestamp: at(2, 2, 15, 8), fired: true),
            GestureEvent(gesture: "Button 4", timestamp: at(2, 2, 15, 8), fired: true),
            GestureEvent(gesture: "Button 4", timestamp: at(2, 2, 15, 7), fired: true),
            GestureEvent(gesture: "Button 4", timestamp: at(2, 2, 10, 0), fired: true),
            GestureEvent(gesture: "Button 4", timestamp: at(2, 2, 9, 0), fired: false),
            GestureEvent(gesture: "^⌥←", timestamp: at(2, 1, 0), fired: true),
            GestureEvent(gesture: "^⌥←", timestamp: at(1, 23, 0), fired: true),
        ]
        let days = AOMActivityLog.days(events, calendar: calendar)
        XCTAssertEqual(days.count, 2, "a run never crosses midnight")
        XCTAssertEqual(days[0].lines.map(\.gesture), ["Button 4", "Button 4", "^⌥←"])
        XCTAssertEqual(days[0].lines.map(\.count), [4, 1, 1])
        XCTAssertEqual(days[0].lines.map(\.fired), [true, false, true], "a different result starts a new line")
        XCTAssertEqual(days[0].lines[0].latest, at(2, 2, 15, 8))
        XCTAssertEqual(days[0].lines[0].earliest, at(2, 2, 10, 0))
        XCTAssertEqual(days[1].lines.map(\.count), [1])
        XCTAssertEqual(days.flatMap(\.lines).reduce(0) { $0 + $1.count }, events.count, "every event is still counted")
        XCTAssertTrue(AOMActivityLog.days([], calendar: calendar).isEmpty)
    }

    func testALinesTimeIsOneTimeOrTheSpanOfItsRun() {
        let single = AOMActivityLog.Line(gesture: "Button 4", fired: true, latest: at(2, 2, 15, 8), earliest: at(2, 2, 15, 1), count: 3)
        XCTAssertEqual(AOMActivityLog.timeText(single, calendar: calendar),
                       at(2, 2, 15, 8).formatted(date: .omitted, time: .shortened), "same minute: one time")
        let run = AOMActivityLog.Line(gesture: "Button 4", fired: true, latest: at(2, 2, 15), earliest: at(2, 2, 10), count: 4)
        XCTAssertNotEqual(AOMActivityLog.timeText(run, calendar: calendar), at(2, 2, 15).formatted(date: .omitted, time: .shortened))
    }

    func testTheLogsDaysAreNamedLikeACalendar() {
        let now = at(2, 9, 0)
        XCTAssertEqual(AOMActivityLog.dayTitle(at(2, 0, 0), now: now, calendar: calendar), "Today")
        XCTAssertEqual(AOMActivityLog.dayTitle(at(1, 0, 0), now: now, calendar: calendar), "Yesterday")
        let earlier = at(2, 0, 0).addingTimeInterval(-3 * 86_400)
        XCTAssertFalse(["Today", "Yesterday"].contains(AOMActivityLog.dayTitle(earlier, now: now, calendar: calendar)))
    }

    func testActivitysBarsWearItsLineColour() {
        let line = AOMMainTab.insights.identity.color
        XCTAssertEqual(StatisticsView.barColor(isSelected: false, anySelected: false), line)
        XCTAssertEqual(StatisticsView.barColor(isSelected: true, anySelected: true), AOMColor.accent)
        XCTAssertNotEqual(StatisticsView.barColor(isSelected: false, anySelected: true), AOMColor.textTertiary)
    }

    // MARK: Focus

    func testFocusShowsTheWeekOnlyOnceItHasSomething() {
        XCTAssertFalse(FocusTodaySection.shows(FocusStats()), "no strip of zeros under the first-run hint")
        var stats = FocusStats()
        stats.lastSevenDays = [FocusDayTotal(day: at(1, 0, 0), sessions: 1, seconds: 1_500),
                               FocusDayTotal(day: at(2, 0, 0), sessions: 2, seconds: 3_000)]
        stats.weekSessions = 3
        stats.weekSeconds = 4_500
        XCTAssertTrue(FocusTodaySection.shows(stats))
        XCTAssertEqual(FocusTodaySection.bestDay(stats)?.day, at(2, 0, 0))
    }

    func testFocusSaysNothingYetOnce() throws {
        let page = try String(contentsOf: Self.app.appendingPathComponent("Views/Focus/FocusPage.swift"), encoding: .utf8)
        XCTAssertFalse(page.contains("finished sessions show here"), "the band's “No sessions yet” and Start Focus say it already")
        XCTAssertTrue(page.contains("if !activity.items.isEmpty"), "Activity stays away until it has something")
        XCTAssertEqual(FocusTodayBand.caption([]), "No sessions yet")
    }

    func testFocusDescribesItsPlanAsOneList() {
        XCTAssertEqual(FocusSessionHeader.idleDetail(plan: FocusPlan()), "25 min focus, 5 min break, 15 min break after 4 sessions")
        var plain = FocusPlan()
        plain.longBreaksEnabled = false
        XCTAssertEqual(FocusSessionHeader.idleDetail(plan: plain), "25 min focus, 5 min break")
    }

    // MARK: Window Tiling

    func testTheMapDrawsTheDockWhereTheDockIs() throws {
        let dock = try XCTUnwrap(AOMMonitorCanvas.dockRect(frameSize: CGSize(width: 400, height: 300),
                                                            usable: CGRect(x: 0, y: 12, width: 400, height: 264)))
        XCTAssertEqual(dock.midX, 200, accuracy: 0.001, "centred")
        XCTAssertGreaterThanOrEqual(dock.minY, 276, "inside the strip under the usable area")
        XCTAssertLessThanOrEqual(dock.maxY, 300)
        XCTAssertNil(AOMMonitorCanvas.dockRect(frameSize: CGSize(width: 400, height: 300),
                                               usable: CGRect(x: 0, y: 12, width: 400, height: 288)), "no Dock strip, no Dock")
    }

    func testAnEmptyDisplayOutlinesTheZonesAFirstSetAdds() {
        XCTAssertEqual(AOMMonitorCanvas.ghostZones.count, CustomSnapZone.Collection.essentials.layouts.filter { $0 != .nextDisplay }.count)
        XCTAssertFalse(AOMMonitorCanvas.ghostZones.isEmpty)
    }

    func testTheZoneSetsAreNotOfferedTwice() throws {
        let page = try String(contentsOf: Self.app.appendingPathComponent("Views/ModernWindowSnappingView.swift"), encoding: .utf8)
        let cards = try XCTUnwrap(page.range(of: "SnapZoneStarterCards()"))
        let strip = try XCTUnwrap(page.range(of: "zoneSetStrip\n", range: cards.upperBound..<page.endIndex))
        XCTAssertTrue(page[cards.upperBound..<strip.lowerBound].contains("} else {"),
                      "the chips show only when the starter cards don't")
        XCTAssertFalse(page.contains("\\(collection.rawValue) · \\(collection.layouts.count)"))
    }

    // MARK: Text Actions

    func testTextActionsKeepsItsTitleAboveTheStage() throws {
        let details = try String(contentsOf: Self.app.appendingPathComponent("Views/TextActions/TextActionsDetails.swift"), encoding: .utf8)
        XCTAssertEqual(details.components(separatedBy: "if let stage { stage }").count - 1, 2, "the bar and each action")
        let page = try String(contentsOf: Self.app.appendingPathComponent("Views/TextActions/TextActionsPage.swift"), encoding: .utf8)
        XCTAssertFalse(page.contains("stage\n                    AOMDivider()"), "no stage above the page's band")
    }

    // MARK: Rows

    func testASectionTitleWrapsBeforeItIsCut() throws {
        // "What It Would Do N…" beside its detail and Preview Again at 980 pt.
        XCTAssertEqual(AOMSectionTitleText.lines, 2)
        let kit = try String(contentsOf: Self.app.appendingPathComponent("Views/AOMComponents.swift"), encoding: .utf8)
        XCTAssertTrue(kit.contains(".lineLimit(AOMSectionTitleText.lines)"))
    }

    // MARK: System Tools

    func testWiFiIsOfferedOnlyWithWiFiHardware() throws {
        XCTAssertEqual(SystemToolCatalog.info(.wifi).requirement, .wifiHardware)
        XCTAssertEqual(SystemToolRequirement.wifiHardware.isMet, SystemToolAvailability.hasWiFi)
        let model = try String(contentsOf: Self.app.appendingPathComponent("Views/SystemToolsModel.swift"), encoding: .utf8)
        XCTAssertFalse(model.contains("SystemToolState($0.powerOn()) } ?? .value(\"None\")"), "never a Wi-Fi switch that says None")
    }

    func testARowsDescriptionWrapsInsteadOfLosingItsEnd() throws {
        XCTAssertEqual(AOMSettingRowText.detailLines, 2)
        let rules = try String(contentsOf: Self.app.appendingPathComponent("Views/FolderRules/FolderRulesPage.swift"), encoding: .utf8)
        XCTAssertTrue(rules.contains("detailLines: 2"), "a folder rule's sentence wraps in the list instead of ending in “Move to F…”")
    }

    /// Web Interface Guidelines: "…" rather than "...", curly quotes around a
    /// quoted value in a sentence.
    func testUIStringsUseTheEllipsisCharacter() throws {
        let files = FileManager.default.enumerator(at: Self.app, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        let dots = try NSRegularExpression(pattern: #""[A-Za-z][^"\n]*[A-Za-z]\.\.\.""#)
        var problems: [String] = []
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            for match in dots.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text) else { continue }
                problems.append("\(url.lastPathComponent): \(text[range])")
            }
        }
        XCTAssertEqual(problems, [])
        let history = try String(contentsOf: Self.app.appendingPathComponent("Views/MediaHistoryOverlay.swift"), encoding: .utf8)
        XCTAssertTrue(history.contains("No captures matching “\\(searchQuery)”"))
    }

    // MARK: Title-style headings

    /// Words that stay lower case inside a title (articles, conjunctions and
    /// short prepositions); everything else starts with a capital.
    static let minorWords: Set<String> = ["a", "an", "the", "and", "but", "or", "nor", "for", "so", "yet", "as", "at", "by",
                                          "from", "in", "into", "of", "off", "on", "onto", "out", "over", "to", "up", "with",
                                          "per", "via", "vs"]

    static func isTitleStyle(_ title: String) -> Bool {
        let words = title.split(separator: " ").map(String.init)
        for (index, word) in words.enumerated() {
            guard let first = word.first, first.isLetter else { continue }
            if word.dropFirst().contains(where: \.isUppercase) || word.contains(where: \.isNumber) { continue }
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: ":,.?!")).lowercased()
            if index > 0, index < words.count - 1, minorWords.contains(bare) { continue }
            if first.isLowercase { return false }
        }
        return true
    }

    func testTheTitleRuleReadsLikeSystemSettings() {
        XCTAssertTrue(Self.isTitleStyle("Show the Bar When"))
        XCTAssertTrue(Self.isTitleStyle("Start with Snap Zones"))
        XCTAssertTrue(Self.isTitleStyle("Optional & Per-app Permissions"))
        XCTAssertTrue(Self.isTitleStyle("macOS Version"), "a name keeps its own case")
        XCTAssertFalse(Self.isTitleStyle("Needs attention"))
        XCTAssertFalse(Self.isTitleStyle("Recent activity"))
    }

    func testSectionTitlesAreTitleStyle() throws {
        let files = FileManager.default.enumerator(at: Self.app, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertGreaterThan(files.count, 50)
        let pattern = try NSRegularExpression(pattern: #"\b(?:AOMSection|AOMSectionCard|AOMSectionTitle)\(\s*(?:title:\s*)?"((?:[^"\\]|\\.)*)""#)
        var found = 0
        var problems: [String] = []
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let title = String(text[range])
                if title.contains("\\(") { continue }
                found += 1
                if !Self.isTitleStyle(title) { problems.append("\(url.lastPathComponent): \(title)") }
            }
        }
        XCTAssertGreaterThan(found, 100)
        XCTAssertEqual(problems, [], "section titles are title style, as System Settings sets its groups")
    }

    func testSettingsGroupsAndLauncherHeadersAreTitleStyle() {
        let groups = Set(SettingsCatalog.items(sheet: .constant(nil)).compactMap(\.group))
        XCTAssertFalse(groups.isEmpty)
        XCTAssertEqual(groups.filter { !Self.isTitleStyle($0) }.sorted(), [])
        XCTAssertEqual(QuickCommandPalette.Section.recent.title, "Recent Searches")
        XCTAssertEqual(QuickCommandPalette.Section.recent.rawValue, "Recent searches", "the search word is unchanged")
        XCTAssertEqual(QuickCommandPalette.Section.allCases.map(\.title).filter { !Self.isTitleStyle($0) }, [])
    }
}
