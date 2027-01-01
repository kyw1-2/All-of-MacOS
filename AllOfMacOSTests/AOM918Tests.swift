import AOMCore
import CoreAudio
@testable import AllOfMacOS
import XCTest

/// 9.18: what the audit of January 1 asked for (the menu bar's pace, the
/// panel's height, outputs started off the main thread, the sidebar's first
/// pages, presets that say what they couldn't do, and AOM's own load).
@MainActor
final class AOM918Tests: XCTestCase {
    // MARK: Menu bar reading (AOM-PERF-01)

    func testAReadingIsTakenEveryFiveSecondsUnlessAskedOtherwise() {
        XCTAssertEqual(AOMMenuBarStatus.Pace.usual.seconds, 5)
        XCTAssertEqual(AOMMenuBarStatus.Pace.allCases.map(\.rawValue), [2, 5, 10])
        for pace in AOMMenuBarStatus.Pace.allCases {
            let needs = AOMMenuBarStatus.needs(live: nil, pinned: .cpu, countdowns: [], now: Date(), pace: pace)
            XCTAssertEqual(needs.every, pace.seconds)
        }
    }

    /// A rest between two readings is no gap: the slowest pace still gives one.
    func testTheSlowestPaceStillMeasures() {
        XCTAssertGreaterThan(StatsReadout.longest, AOMMenuBarStatus.Pace.rarely.seconds * 2)
    }

    // MARK: The panel (AOM-PERF-04, AOM-UX-03)

    func testThePanelOpensAsHighAsItWasAndNeverOverItsLimit() {
        XCTAssertEqual(AOMStatusPanelController.openingHeight(410, last: 640, limit: 900), 640)
        XCTAssertEqual(AOMStatusPanelController.openingHeight(700, last: 640, limit: 900), 700)
        XCTAssertEqual(AOMStatusPanelController.openingHeight(410, last: nil, limit: 900), 410)
        XCTAssertEqual(AOMStatusPanelController.openingHeight(410, last: 1_200, limit: 900), 900, "the display may be a smaller one")
    }

    func testASpareHeightGoesToThePageInThePanel() {
        func height(_ offered: CGFloat?) -> CGFloat { AOMPanelColumn.height(500, offered: offered, least: 90, limit: 900) }
        XCTAssertEqual(height(nil), 500)
        XCTAssertEqual(height(640), 640)
        XCTAssertEqual(height(300), 300, "a window that grows to it has room for the bar and the foot")
        XCTAssertEqual(height(20), 90)
        XCTAssertEqual(height(1_200), 900)
        XCTAssertEqual(height(.infinity), 500)
    }

    func testATilesReadingWaitsForThePageAndEndsWithThePanel() async throws {
        let reads = AOMTileReads()
        var log: [String] = []
        reads.beginSoon("one") { log.append("begin one") } end: { log.append("end one") }
        reads.beginSoon("two") { log.append("begin two") } end: { log.append("end two") }
        XCTAssertEqual(log, [], "the page is drawn first")
        reads.end("two")
        try await Task.sleep(for: AOMTileReads.settles * 4)
        XCTAssertEqual(log, ["begin one"], "the tile that was gone by then reads nothing")
        reads.beginSoon("three") { log.append("begin three") } end: { log.append("end three") }
        reads.endAll()
        try await Task.sleep(for: AOMTileReads.settles * 4)
        XCTAssertEqual(log, ["begin one", "end one"], "nothing begins once the panel has closed")
        XCTAssertEqual(reads.names, [])
    }

    func testTheListOfBusyAppsWaitsLongerWhenItCantBeRead() {
        XCTAssertEqual((0...5).map(AOMPanelSystemReader.wait(after:)), [5, 10, 20, 40, 60, 60])
    }

    /// The arrow keys go on through the pages; a panel that opens is typed into.
    func testTheEntryFieldLeavesTheKeysToTheOneWhoUsesThem() {
        XCTAssertTrue(AOMPanelEntryField.takesFocus(opening: true, byKey: true))
        XCTAssertTrue(AOMPanelEntryField.takesFocus(opening: false, byKey: false))
        XCTAssertFalse(AOMPanelEntryField.takesFocus(opening: false, byKey: true))
    }

    // MARK: Outputs (AOM-PERF-05)

    /// An output that can't start says so once it was tried, off the main
    /// thread; an app is refused it at once and may ask again later.
    func testAnOutputThatDoesNotStartIsRefusedWithoutAWait() async {
        let renderer = SharedOutputRenderer()
        let gone = AudioOutputDevice(id: 987_654, uid: "aom.test.gone", name: "Gone")
        XCTAssertTrue(renderer.needsStart(gone))
        XCTAssertNil(renderer.addSource(device: gone, isAirPlay: false) { _, _ in })
        let heard = expectation(description: "both who wait hear of it")
        heard.expectedFulfillmentCount = 2
        renderer.prepareLocal(device: gone) { heard.fulfill() }
        XCTAssertTrue(renderer.needsStart(gone), "it is being started")
        renderer.prepareLocal(device: gone) { heard.fulfill() }
        await fulfillment(of: [heard], timeout: 10)
        XCTAssertTrue(renderer.hasFailed(gone))
        XCTAssertFalse(renderer.needsStart(gone), "the one who waited is told, and no start follows a start")
        let later = ProcessInfo.processInfo.systemUptime + SharedOutputRenderer.failureLasts + 1
        XCTAssertTrue(renderer.needsStart(gone, now: later))
        XCTAssertTrue(renderer.needsStart(AudioOutputDevice(id: 987_655, uid: "aom.test.gone", name: "Back")), "it came back as another device")
        renderer.shutdown()
        XCTAssertFalse(renderer.hasFailed(gone))
    }

    // MARK: Sidebar (AOM-UX-01)

    func testSevenPagesStandFirstAndNoneIsLost() {
        let routes = AOMSidebarRoutes(raw: "", showsActivity: true, selected: .home)
        let places = routes.places(first: AOMSidebarFirstPages(raw: ""))
        XCTAssertEqual(places.first, [.home, .capture, .clipboard, .snapping, .menuBar, .gestures, .audio])
        XCTAssertEqual(places.more, [.insights, .textActions, .files, .folderRules, .focus, .tools])
        XCTAssertEqual(Set(places.first + places.more), Set(AOMMainTab.allCases))
        // Each keeps the key it had.
        XCTAssertEqual(places.more.map(\.pageShortcutLabel), ["⌘2", "⌘5", "⌘8", "⌥⌘1", "⌥⌘2", "⌥⌘4"])
    }

    func testTheFirstPagesAreThePersonsChoice() {
        var pages = AOMSidebarFirstPages(raw: "")
        pages.set(.files, first: true)
        pages.set(.audio, first: false)
        pages.set(.home, first: false)
        XCTAssertTrue(pages.contains(.files) && pages.contains(.home))
        XCTAssertFalse(pages.contains(.audio))
        XCTAssertEqual(AOMSidebarFirstPages(raw: pages.raw), pages)
        pages.set(.files, first: false)
        pages.set(.audio, first: true)
        XCTAssertEqual(pages.raw, "", "the usual ones are not written down, so that they can change")
        for tab in AOMMainTab.allCases { pages.set(tab, first: false) }
        XCTAssertEqual(pages.raw, AOMMainTab.home.rawValue)
        XCTAssertEqual(AOMSidebarFirstPages(raw: pages.raw), pages, "Today alone is a choice too")
        XCTAssertEqual(AOMSidebarFirstPages(raw: "nonsense"), AOMSidebarFirstPages(raw: ""))
    }

    func testAFavoriteIsNeitherFirstNorUnderMore() {
        let routes = AOMSidebarRoutes(raw: AOMMainTab.files.rawValue, showsActivity: true, selected: .home)
        let places = routes.places(first: AOMSidebarFirstPages(raw: ""))
        XCTAssertEqual(routes.favorites, [.files])
        XCTAssertFalse((places.first + places.more).contains(.files))
    }

    // MARK: Presets (AOM-UX-02)

    func testAPresetThatCantBeReadIsSaidToHaveFailed() {
        let standard = UserDefaults.standard
        let keys = [MenuBarPresets.listKey, MenuBarPresets.appliedKey, MenuBarPresets.baseKey]
        let old = keys.map { standard.object(forKey: $0) }
        defer { for (key, value) in zip(keys, old) { standard.set(value, forKey: key) } }
        let broken = Data("not a list".utf8)
        standard.set(broken, forKey: MenuBarPresets.listKey)
        standard.removeObject(forKey: MenuBarPresets.appliedKey)
        XCTAssertFalse(MenuBarPresets.delete("Work"))
        XCTAssertFalse(MenuBarPresets.apply("Work"))
        XCTAssertFalse(MenuBarPresets.restore(.init(name: "Work", sections: [:]), wasApplied: false))
        XCTAssertFalse(MenuBarPresets.saveCurrent(as: "Work"))
        XCTAssertEqual(standard.data(forKey: MenuBarPresets.listKey), broken, "what couldn't be read is left as it is")
        XCTAssertTrue(MenuBarPresets.removeApplied(), "none is applied")
        standard.set("Work", forKey: MenuBarPresets.appliedKey)
        standard.set(Data("nor this".utf8), forKey: MenuBarPresets.baseKey)
        XCTAssertFalse(MenuBarPresets.removeApplied())
        XCTAssertEqual(MenuBarPresets.applied, "Work")
        standard.removeObject(forKey: MenuBarPresets.listKey)
        XCTAssertFalse(MenuBarPresets.delete("Work"), "the layout before it can't be read, so it stays applied and kept")
    }

    // MARK: AOM's own load (AOM-UX-05)

    func testAOMsShareIsWhatItWorkedInThatTime() {
        let start = AOMOwnUse.Mark(at: 100, worked: 7)
        XCTAssertEqual(AOMOwnUse.share(from: start, to: .init(at: 102, worked: 7.5)) ?? 0, 25, accuracy: 0.001)
        XCTAssertNil(AOMOwnUse.share(from: start, to: .init(at: 100.1, worked: 7.1)), "too soon to tell")
        XCTAssertEqual(AOMOwnUse(share: 0.4, bytes: nil).words, "Less than 1% of one core")
        XCTAssertEqual(AOMOwnUse().words, "Measuring…")
        let mark = AOMOwnUse.mark()
        XCTAssertGreaterThan(mark.worked, 0)
    }

    func testThePartsSayWhetherTheyWork() {
        var facts = AOMWorkPart.Facts()
        facts.soundOn = true
        facts.appsPlaying = 2
        facts.reading = "CPU usage"
        facts.pace = "every 5 seconds"
        let parts = Dictionary(uniqueKeysWithValues: AOMWorkPart.all(facts).map { ($0.kind, $0) })
        XCTAssertEqual(parts[.sound]?.state, .working)
        XCTAssertEqual(parts[.sound]?.detail, "2 apps play through AOM")
        XCTAssertEqual(parts[.reading]?.words(now: Date()), "Working · CPU usage, every 5 seconds")
        XCTAssertEqual(parts[.clipboard]?.state, .off)
        XCTAssertEqual(parts[.clipboard]?.words(now: Date()), "Off")
        XCTAssertNil(parts[.pins], "only while there are some")
        facts.pins = 1
        XCTAssertEqual(AOMWorkPart.all(facts).last?.detail, "1 live picture of a window")
        XCTAssertTrue(AOMSettingsLink.rows.contains(AOMSettingsLink.ownLoad))
    }
}
