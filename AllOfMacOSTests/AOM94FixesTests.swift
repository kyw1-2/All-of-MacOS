import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.4: the defects the line reading of 9.3.1 noted and left.
@MainActor
final class AOM94FixesTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom94-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: The day

    func testAClassicConcertIsNoClass() {
        func isClass(_ title: String, _ place: String = "") -> Bool {
            AOMDayEvent(id: title, title: title, start: Date(), end: Date(), place: place).isClass
        }
        XCTAssertFalse(isClass("Classic concert"))
        XCTAssertTrue(isClass("Math class"))
        XCTAssertTrue(isClass("Lecture 4: waves"))
        XCTAssertTrue(isClass("Statistics", "Classroom 3"))
        XCTAssertTrue(isClass("통계수업"), "Korean has no space before it")
    }

    func testTheWeeksSumIsOfTheDaysItsBarsDraw() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9)))
        func ended(_ day: Int, _ hour: Int) throws -> FocusNote {
            FocusNote(ended: try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))), minutes: 25, text: "")
        }
        let rounds = [try ended(17, 22), try ended(18, 0), try ended(18, 8), try ended(24, 8)]
        XCTAssertEqual(FocusWeek.summary(rounds, now: now, calendar: calendar).minutes, 75, "not last Thursday's evening")
        XCTAssertEqual(FocusWeek.days(rounds, now: now, calendar: calendar).reduce(0) { $0 + $1.minutes }, 75)
    }

    // MARK: Screens

    /// The pointer pushed against the top edge has the screen's own height as
    /// its y, which `contains` says is outside.
    func testThePointerAtTheTopEdgeIsOnItsScreen() {
        let left = CGRect(x: 0, y: 0, width: 1440, height: 900), right = CGRect(x: 1440, y: 0, width: 1920, height: 900)
        let screens = [DisplayInputTargeting.Screen(id: 1, frame: left), .init(id: 2, frame: right)]
        XCTAssertEqual(DisplayInputTargeting.choose(externalIDs: [1, 2], screens: screens, pointer: CGPoint(x: 2000, y: 900), focusedScreenID: 1), 2)
        let displays = [TextActionScreen(frame: left, visibleFrame: left), TextActionScreen(frame: right, visibleFrame: right)]
        XCTAssertEqual(TextActionBarPlacement.screen(for: CGRect(x: 10, y: 10, width: 5, height: 5), pointer: CGPoint(x: 2000, y: 900),
                                                     screens: displays)?.frame, right)
    }

    // MARK: Files that can't be written

    func testAWriteThatFailsIsToldOnceUntilOneSucceeds() throws {
        let folder = try folder()
        let blocked = folder.appendingPathComponent("notes")
        try Data("a file where the folder should be".utf8).write(to: blocked)
        let writer = AOMLatestWriter(url: blocked.appendingPathComponent("notes.json"))
        let told = AOMLocked(0)
        writer.onFailure = { _ in told.withValue { $0 += 1 } }
        for _ in 0..<2 { writer.write { Data("{}".utf8) }; writer.flush() }
        XCTAssertEqual(told.withValue { $0 }, 1)
        try FileManager.default.removeItem(at: blocked)
        writer.write { Data("{}".utf8) }; writer.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: writer.url.path))
        try FileManager.default.removeItem(at: blocked)
        try Data("again".utf8).write(to: blocked)
        writer.write { Data("{}".utf8) }; writer.flush()
        XCTAssertEqual(told.withValue { $0 }, 2)
    }

    // MARK: Scenes and pages

    func testADeletedSceneComesBackWhereItWas() throws {
        let store = SceneStore(url: try folder().appendingPathComponent("scenes.json"))
        let scenes = ["Work", "Call", "Home"].map { SceneProfile(name: $0) }
        for scene in scenes { store.save(scene) }
        store.delete(scenes[1].id)
        store.restore(scenes[1], at: 1)
        store.restore(scenes[1], at: 0)
        XCTAssertEqual(store.scenes.map(\.name), ["Work", "Call", "Home"])
    }

    func testAPageWithASearchStays() {
        AOMPageRetention.note(search: "invoice", in: .tools)
        XCTAssertTrue(AOMPageRetention.holds(.tools))
        XCTAssertFalse(AOMPageRetention.holds(.capture))
        AOMPageRetention.note(search: "", in: .tools)
        XCTAssertFalse(AOMPageRetention.holds(.tools))
    }

    func testANewMonitorInputStepHoldsWhatItsFormShows() {
        XCTAssertEqual(ActionType.setDisplayInputSource.defaultParameters.displayInputCode, ParityActions.defaultDisplayInput)
    }
}
