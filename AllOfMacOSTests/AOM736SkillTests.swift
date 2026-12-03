import AppKit
import SwiftUI
import SystemConfiguration
import XCTest
@testable import AOMCore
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
        XCTAssertEqual(AOMMonitorCanvas.ghostZones().count, CustomSnapZone.Collection.essentials.layouts.filter { $0 != .nextDisplay }.count)
        XCTAssertFalse(AOMMonitorCanvas.ghostZones().isEmpty)
        // 7.38: the set under the pointer in the map's offer is the one outlined.
        for set in SnapZoneStarters.sets {
            XCTAssertEqual(AOMMonitorCanvas.ghostZones(set).count, set.layouts.filter { $0 != .nextDisplay }.count, set.rawValue)
        }
    }

    func testTheZoneSetsAreNotOfferedTwice() throws {
        let page = try String(contentsOf: Self.app.appendingPathComponent("Views/ModernWindowSnappingView.swift"), encoding: .utf8)
        // 7.38: the starter sets are on the empty display; the chips wait for zones.
        XCTAssertTrue(page.contains("starters: startsEmpty ? SnapZoneStarters.sets : []"))
        XCTAssertTrue(page.contains("if !startsEmpty { zoneSetStrip }"), "the chips show only when the map offers no sets")
        XCTAssertFalse(page.contains("SnapZoneStarterCards"), "no second set of cards under the map")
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

    // MARK: Review of the 8a5ebbf snapshots

    func testASectionDetailMovesUnderItsTitleBeforeItIsCut() throws {
        // "Would act on 1 of 1 it…" beside "What It Would Do Now" at 980 pt.
        XCTAssertEqual(AOMSectionTitleText.detailLines, 2)
        let kit = try String(contentsOf: Self.app.appendingPathComponent("Views/AOMComponents.swift"), encoding: .utf8)
        let start = try XCTUnwrap(kit.range(of: "struct AOMSectionTitle<"))
        let end = try XCTUnwrap(kit.range(of: "enum AOMSectionTitleText", range: start.upperBound..<kit.endIndex))
        let header = kit[start.lowerBound..<end.lowerBound]
        XCTAssertTrue(header.contains("ViewThatFits(in: .horizontal)"), "one line when it fits, the detail under the title when not")
        XCTAssertTrue(header.contains("detailText(lines: AOMSectionTitleText.detailLines)"))
    }

    func testANarrowSectionHeaderGrowsInsteadOfCuttingItsDetail() {
        func height(_ width: CGFloat) -> CGFloat {
            let title = AOMSectionTitle("What It Would Do Now",
                                        detail: "Would act on 2 of 7 items, 1 still changing, 1 unfinished download left alone") {
                Button("Preview Again") {}
            }
            return NSHostingView(rootView: title.frame(width: width)).fittingSize.height
        }
        XCTAssertGreaterThan(height(300), height(1_200), "the detail moved under the title and wrapped")
    }

    func testTheNetworkFigureNamesTheInterfaceKind() throws {
        XCTAssertEqual(SystemStatus.networkKind(type: kSCNetworkInterfaceTypeIEEE80211 as String, displayName: "Wi-Fi"), "Wi-Fi")
        XCTAssertEqual(SystemStatus.networkKind(type: kSCNetworkInterfaceTypeEthernet as String, displayName: "Ethernet Adapter (en4)"), "Ethernet")
        XCTAssertEqual(SystemStatus.networkKind(type: "Bridge", displayName: "Thunderbolt Bridge"), "Thunderbolt Bridge")
        XCTAssertNil(SystemStatus.networkKind(type: nil, displayName: nil))
        XCTAssertEqual(SystemStatus.networkLabel(ssid: "Home", kind: "Wi-Fi", interface: "en0"), "Home")
        XCTAssertEqual(SystemStatus.networkLabel(ssid: nil, kind: "Ethernet", interface: "en0"), "Ethernet", "a Mac mini's en0")
        XCTAssertEqual(SystemStatus.networkLabel(ssid: nil, kind: nil, interface: "utun4"), "utun4")
        let tiles = try String(contentsOf: Self.app.appendingPathComponent("Views/SystemToolsTiles.swift"), encoding: .utf8)
        XCTAssertFalse(tiles.contains("== \"en0\" ? \"Wi-Fi\""), "en0 isn't Wi-Fi on every Mac")
    }

    func testHeadingsBuiltOutsideALiteralAreTitleStyle() throws {
        XCTAssertEqual(MenuBarSection.allCases.map(\.stripTitle).filter { !Self.isTitleStyle($0) }, [])
        let editor = try String(contentsOf: Self.app.appendingPathComponent("Views/MenuBar/MenuBarLayoutEditor.swift"), encoding: .utf8)
        XCTAssertTrue(editor.contains("Text(\"Menu Bar Layout\")"))
        XCTAssertFalse(editor.contains("Text(\"None\").font(AOMFont.caption)"), "an empty section of the map says Empty")
        let files = try String(contentsOf: Self.app.appendingPathComponent("Views/Files/FilesPageSections.swift"), encoding: .utf8)
        XCTAssertTrue(files.contains(": \"On the Shelf\","))
    }

    func testTheSameChoiceIsOfferedOnce() throws {
        let tiling = try String(contentsOf: Self.app.appendingPathComponent("Views/ModernWindowSnappingView.swift"), encoding: .utf8)
        XCTAssertFalse(tiling.contains("Button(\"Edit Zones…\")"), "the map's toolbar doesn't repeat Edit Snap Zones…")
        XCTAssertFalse(tiling.contains("title: \"Edit Snap Zones\""), "nor do the tool cards")
        XCTAssertFalse(tiling.contains("AOMSection(\"Zones & Layouts\""), "nor rows of the tool cards' choices")
        let canvas = try String(contentsOf: Self.app.appendingPathComponent("Views/AOMMonitorCanvas.swift"), encoding: .utf8)
        XCTAssertEqual(canvas.components(separatedBy: "Button(\"Edit Snap Zones…\")").count - 1, 1, "once, beside the display's name")
        let files = try String(contentsOf: Self.app.appendingPathComponent("Views/Files/FilesPageSections.swift"), encoding: .utf8)
        XCTAssertFalse(files.contains("\"Show Drop Shelf\""), "the page header's action, not the shelf section's as well")
    }

    func testTheZonesRowSaysWhatIsThereOrStaysAway() {
        XCTAssertNil(AOMMonitorCanvas.zonesText(enabled: 0, total: 0), "the map already says there are none")
        XCTAssertEqual(AOMMonitorCanvas.zonesText(enabled: 0, total: 4), "4 set up, none on")
        XCTAssertEqual(AOMMonitorCanvas.zonesText(enabled: 2, total: 4), "2 on, drawn in the usable area")
    }

    func testActivityCountsRunsNotAutomations() {
        XCTAssertEqual(StatisticsView.headline(fired: 26, detected: 33, period: .week), "26 automation runs in the last 7 days")
        XCTAssertEqual(StatisticsView.headline(fired: 1, detected: 1, period: .all), "1 automation run so far")
        XCTAssertEqual(StatisticsView.headline(fired: 0, detected: 4, period: .day), "No automation runs in the last 24 hours")
        XCTAssertEqual(StatisticsView.headline(fired: 0, detected: 0, period: .all), "No activity yet")
    }

    func testCaptureSaysFullScreenAsItsButtonDoes() {
        XCTAssertEqual(CaptureKind.fullscreen.displayName, "Full Screen")
        XCTAssertEqual(IntegratedCaptureMode.fullscreen.title, "Capture Full Screen")
    }

    func testEveryPageOfASampleSnapshotSeesTheSameAutomations() throws {
        for file in ["Views/HomeDashboardView.swift", "Views/ModernGesturesWorkspace.swift"] {
            let text = try String(contentsOf: Self.app.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(text.contains("AOMWorkbenchPreviewData.seedAutomations(into: appState)"), file)
        }
    }
}
