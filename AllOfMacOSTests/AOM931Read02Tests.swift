import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.3.1, the line-by-line read of the menu bar's settings, the Bar, the
/// weather and the small panels: what each fix there promises, where it can be
/// asked without a screen.
@MainActor
final class AOM931Read02Tests: XCTestCase {
    // MARK: The Bar

    /// The list is read again while the Bar is open: the selection stays on
    /// the icon chosen with the arrow keys, and never past the end.
    func testTheBarsSelectionFollowsItsIcon() {
        XCTAssertEqual(MenuBarStripController.selection(1, of: "b", in: ["new", "a", "b"]), 2)
        XCTAssertEqual(MenuBarStripController.selection(2, of: "gone", in: ["a", "b"]), 1, "the last one, not a place with nothing")
        XCTAssertEqual(MenuBarStripController.selection(0, of: nil, in: ["new", "a"]), 0, "nothing chosen yet: the first")
        XCTAssertEqual(MenuBarStripController.selection(3, of: nil, in: []), 0)
    }

    // MARK: World clocks

    /// Four hundred time zones, by region, each once.
    func testTimeZonesAreListedByRegion() {
        let regions = PanelCalendar.regions(["Asia/Seoul", "GMT", "America/New_York", "America/Indiana/Knox", "Asia/Amman"])
        XCTAssertEqual(regions.map(\.name), ["America", "Asia", "Other"])
        XCTAssertEqual(regions.map(\.zones), [["America/Indiana/Knox", "America/New_York"], ["Asia/Amman", "Asia/Seoul"], ["GMT"]])
        XCTAssertEqual(PanelCalendar.place("America/Argentina/Buenos_Aires"), "Buenos Aires, Argentina")
        XCTAssertEqual(PanelCalendar.place("Asia/Seoul"), "Seoul")
        XCTAssertEqual(PanelCalendar.place("GMT"), "GMT")
    }

    // MARK: The setup guide

    func testTheGuideSaysTheTimeThatIsSet() {
        XCTAssertTrue(MenuBarSetupGuide.hidesAgain(after: 30).contains("after 30 seconds"))
        XCTAssertFalse(MenuBarSetupGuide.hidesAgain(after: 0).contains("seconds"), "Never: they don't hide by themselves")
    }

    // MARK: The clock while icons are hidden

    func testAClockIsFoundAfterADisplayWasConnected() {
        let own = CGRect(x: 0, y: 0, width: 1440, height: 900), added = CGRect(x: 1440, y: -180, width: 1920, height: 1080)
        let clocks = [CGRect(x: 1300, y: 0, width: 130, height: 24)]
        func clock(_ x: CGFloat, _ y: CGFloat, _ displays: [CGRect]) -> Int? {
            MenuBarNativeHiding.clock(at: CGPoint(x: x, y: y), clocks: clocks, displays: displays)
        }
        XCTAssertEqual(clock(1350, 10, [own]), 0)
        XCTAssertNil(clock(1200, 10, [own]), "an icon beside it")
        // The menu bar was read before the second display came.
        XCTAssertEqual(clock(3300, -170, [own, added]), 0, "the end of its menu bar is its clock")
        XCTAssertNil(clock(3000, -170, [own, added]))
        // A display whose clock is known keeps to where it was found.
        XCTAssertNil(clock(1436, 10, [own]))
        XCTAssertNil(MenuBarNativeHiding.clock(at: CGPoint(x: 1430, y: 10), clocks: [], displays: [own]), "never read: nothing to press")
    }

    // MARK: The Scratchpad

    func testADeletedNoteComesBackAsItWas() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ScratchpadStore(fileURL: folder.appendingPathComponent("notes.json"))
        let note = store.add("Room 21-404")
        store.setColor(note.id, "blue")
        store.togglePin(note.id)
        let whole = try XCTUnwrap(store.notes.first)
        store.remove(whole.id)
        XCTAssertTrue(store.notes.isEmpty)
        ScratchpadView.restore(whole, in: store)
        let back = try XCTUnwrap(store.notes.first)
        XCTAssertEqual([back.text, back.color], ["Room 21-404", "blue"])
        XCTAssertTrue(back.pinned)
        XCTAssertEqual(store.selection, back.id, "and is the one on screen")
        store.saveNow()
    }
}
