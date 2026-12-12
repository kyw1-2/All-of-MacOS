import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 (rules, focus and launcher views): the week in Focus is one sentence
/// and not a strip of figure tiles, the launcher's selection is neutral (no
/// blue edge), its route header has no coloured tile, and a folder's
/// destructive step is a footer line.
@MainActor
final class AOM746RulesFocusLauncherTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Focus

    func testFocusWeekIsOneSentence() throws {
        XCTAssertEqual(FocusTodaySection.hours(0), "0 min")
        var stats = FocusStats()
        stats.lastSevenDays = [FocusDayTotal(day: Date(timeIntervalSince1970: 1_796_000_000), sessions: 3, seconds: 4_500)]
        stats.weekSessions = 3
        stats.weekSeconds = 4_500
        let summary = FocusTodaySection.summary(stats)
        XCTAssertTrue(summary.hasPrefix("3 sessions, 1 h 15 min focused, best on "), summary)
        XCTAssertFalse(summary.contains("·"), "a sentence uses commas, not dots")

        var one = FocusStats()
        one.weekSessions = 1
        one.weekSeconds = 1_500
        XCTAssertTrue(FocusTodaySection.summary(one).hasPrefix("1 session, 25 min focused"))
    }

    func testFocusSessionIsNotBoxedLikeAGroup() throws {
        let stage = try source("AllOfMacOS/Views/Focus/FocusStage.swift")
        XCTAssertFalse(stage.contains(".background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.card"),
                       "the session sits on the canvas; the groups below are the boxed ones")
    }

    func testFocusWeekDoesNotUseAStatStrip() throws {
        let sessions = try source("AllOfMacOS/Views/Focus/FocusSessionViews.swift")
        let week = sessions.components(separatedBy: "struct FocusTodaySection")[1].components(separatedBy: "struct FocusWeekChart")[0]
        XCTAssertFalse(week.contains("AOMStatStrip"), "the week reads as a sentence, not figure tiles")
        XCTAssertTrue(week.contains("Text(Self.summary(stats))"))
    }

    // MARK: Launcher

    func testCalculatorSelectionIsNeutral() throws {
        let rows = try source("AllOfMacOS/Views/Launcher/QuickCommandPalette+Rows.swift")
        XCTAssertFalse(rows.contains("strokeBorder(selected ? AOMColor.accent"), "no blue edge on a selected row")
        XCTAssertTrue(rows.contains("strokeBorder(selected ? AOMColor.strongLine : .clear"))
    }

    func testRouteHeaderHasNoColouredTileOrTintedBand() throws {
        let presentation = try source("AllOfMacOS/Views/Launcher/QuickCommandPalette+Presentation.swift")
        let header = presentation.components(separatedBy: "private func routeHeaderView")[1].components(separatedBy: "/// The result of an action")[0]
        XCTAssertFalse(header.contains(".background(header.tint, in: RoundedRectangle"), "no coloured icon tile in the content")
        XCTAssertFalse(header.contains("header.tint.opacity"), "no tinted band behind the header")
        XCTAssertFalse(header.contains(".scaleEffect"))
        XCTAssertFalse(presentation.contains("AOMColor.accent.opacity(0.08)"), "the notice line has no tinted band")
    }

    func testLauncherStillFloatsAbovePinnedWindows() throws {
        let launcher = try source("AllOfMacOS/Views/AOMLauncherController.swift")
        XCTAssertTrue(launcher.contains("panelLevel"), "7.42.3: the launcher floats above pinned windows")
    }

    // MARK: Folder Rules

    func testFolderStopWatchingIsAFooterLine() throws {
        let panes = try source("AllOfMacOS/Views/FolderRules/FolderRulesPanes.swift")
        let folder = panes.components(separatedBy: "struct FolderRulesFolderView")[1]
        XCTAssertTrue(folder.contains("Removes the folder and its rules from Folder Rules."))
        XCTAssertTrue(folder.contains("Button(\"Stop Watching “\\(folder.name)”…\", role: .destructive)"))
        XCTAssertFalse(folder.contains("Stop watching \\(folder.name)"), "the destructive step is no longer a card of its own")
    }
}
