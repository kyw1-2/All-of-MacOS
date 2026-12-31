@testable import AllOfMacOS
@testable import AOMCore
import XCTest

/// 9.15: one clock for the app, and rows that say what they are.
@MainActor
final class AOM915Tests: XCTestCase {
    private func date(_ hour: Int, _ minute: Int, second: Int = 0) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: hour, minute: minute, second: second)))
    }

    func testOneClockForTheApp() throws {
        let evening = try date(18, 30, second: 59)
        XCTAssertEqual(evening.aomTime, "18:30", "not yet 18:31")
        XCTAssertTrue(evening.aomStamp.hasSuffix(", 18:30"), evening.aomStamp)
        XCTAssertEqual(evening.aomTime, AgentLimitsMonitor.clock(evening, now: evening), "Focus and the limits beside it")
        XCTAssertEqual(AOMDayRibbon.clock(of: try date(9, 10)..<(try date(10, 25))), "09:10–10:25")
        XCTAssertEqual(AOMRecapHeatmap.hourLabel(15), "15:00")
    }

    func testAnArchiveIsListedAsFinderWould() {
        let packed = ["work/docs/note-10.txt", "work/docs/note-9.txt", "work/docs-old/a.txt", "work/docs/", "work/", "readme.md"]
        let entries = packed.map { AOMArchive.Entry(path: $0, size: 1, isDirectory: $0.hasSuffix("/"), encrypted: false) }
        XCTAssertEqual(ArchiveToolModel.ordered(entries).map(\.path),
                       ["readme.md", "work/", "work/docs/", "work/docs/note-9.txt", "work/docs/note-10.txt", "work/docs-old/a.txt"])
        XCTAssertEqual(ArchiveToolModel.split("work/docs/").folder, "work/")
        XCTAssertEqual(ArchiveToolModel.split("work/docs/").name, "docs")
        XCTAssertEqual(ArchiveToolModel.split("readme.md").name, "readme.md")
    }

    /// While mixing is off the strip alone says the saved effects.
    func testTheSignalPathSaysBothBoosts() {
        func boost(_ magic: Bool, _ percent: Int) -> String? {
            AudioSignalStrip.blocks(.init(appName: "Music", mode: .saved, canInspect: true, volumePercent: 80, muted: false,
                                          overdrivePercent: percent, magicBoost: magic, balanceLabel: "Center", balanceCentered: true,
                                          equalizer: nil, outputEffect: nil, outputName: "System"))
                .first { $0.kind == .boost }?.value
        }
        XCTAssertEqual(boost(true, 100), "Magic Boost")
        XCTAssertEqual(boost(true, 150), "Magic Boost, 150%")
        XCTAssertEqual(boost(false, 150), "150%")
    }

    /// The guide sends a person to a name that is on the page.
    func testTheGuideNamesMenuBarPanesAsThePageDoes() {
        let quick = MenuBarSettingsTab.quickPanes.map { "Menu Bar › \($0.shortTitle)" }
        let other = MenuBarSettingsTab.otherPanes.map { "Menu Bar › Settings › \($0.title)" }
        for route in AOMSetupRoute.matching("") where route.destination.hasPrefix("Menu Bar") {
            XCTAssertTrue((quick + other).contains(route.destination), route.destination)
        }
    }
}
