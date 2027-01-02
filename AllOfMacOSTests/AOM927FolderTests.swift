import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.27: several automations go into a folder of the list at once.
@MainActor
final class AOM927FolderTests: XCTestCase {
    private func trigger(_ name: String, folder: String? = nil) -> Trigger {
        var trigger = Trigger(name: name, input: .keyboardShortcut(KeyboardShortcut(keyCode: 0, modifiers: .command)))
        trigger.actions = [TriggerAction(actionType: .openCaptureHistory)]
        trigger.folder = folder
        return trigger
    }

    func testTheFolderThatWasChosenWinsOverTheName() {
        XCTAssertEqual(AutomationFolders.folder(of: trigger("Ulanzi · Center")), "Ulanzi Deck")
        XCTAssertEqual(AutomationFolders.folder(of: trigger("Ulanzi · Center", folder: "Windows")), "Windows")
        XCTAssertNil(AutomationFolders.folder(of: trigger("Ulanzi · Center", folder: "")), "it was taken out")
        XCTAssertEqual(AutomationFolders.folder(of: trigger("Mine", folder: "ulanzi")), "Ulanzi Deck")
        XCTAssertNil(AutomationFolders.folder(of: trigger("Mine")))
        XCTAssertNil(AutomationFolders.folder(of: trigger("Mine", folder: "  ")))
    }

    func testWhatIsKeptIsOnlyWhatTheNameDoesNotSay() {
        let deck = trigger("Ulanzi · Center", folder: "Windows"), mine = trigger("Mine", folder: "Windows")
        XCTAssertNil(AutomationFolders.stored("Ulanzi Deck", for: deck))
        XCTAssertEqual(AutomationFolders.stored(nil, for: deck), "")
        XCTAssertNil(AutomationFolders.stored(nil, for: mine))
        XCTAssertEqual(AutomationFolders.stored("Ulanzi Deck", for: mine), "Ulanzi Deck")
        for one in [deck, mine] {
            for folder in ["Ulanzi Deck", "UGREEN Mouse", "Windows", nil] {
                var moved = one
                moved.folder = AutomationFolders.stored(folder, for: one)
                XCTAssertEqual(AutomationFolders.folder(of: moved), folder)
            }
        }
    }

    func testFoldersAreListedDevicesFirstAndATypedNameFindsTheOneThereIs() {
        let all = [trigger("A", folder: "Work"), trigger("B", folder: "class 10"), trigger("C", folder: "class 9"),
                   trigger("UGREEN Front"), trigger("D")]
        XCTAssertEqual(AutomationFolders.all(in: all), ["UGREEN Mouse", "class 9", "class 10", "Work"])
        XCTAssertEqual(AutomationFolders.resolved(" work ", in: all), "Work")
        XCTAssertEqual(AutomationFolders.resolved("Ulanzi", in: all), "Ulanzi Deck")
        XCTAssertEqual(AutomationFolders.resolved("수업", in: all), "수업")
        XCTAssertNil(AutomationFolders.resolved("  ", in: all))
    }

    func testMovingChangesNothingButTheFolderAndCanBeTakenBack() throws {
        let app = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        let some = [trigger("A"), trigger("Ulanzi · B"), trigger("C", folder: "Old")]
        app.currentPreset.triggers = some
        app.selectedTrigger = some[0]
        let registered = MonitorBindings(some, groups: [])
        app.setFolders([some[0].id: "New", some[1].id: "New"])
        XCTAssertEqual(app.currentPreset.triggers.map(\.folder), ["New", "New", "Old"])
        XCTAssertEqual(app.selectedTrigger?.folder, "New")
        XCTAssertEqual(MonitorBindings(app.currentPreset.triggers, groups: []), registered, "nothing is listened for anew")
        let read = try JSONDecoder().decode([Trigger].self, from: JSONEncoder().encode(app.currentPreset.triggers))
        XCTAssertEqual(read, app.currentPreset.triggers)
        app.setFolders([some[0].id: nil, some[1].id: nil])
        XCTAssertEqual(app.currentPreset.triggers, some)
    }

    func testTheMenuOffersANewFolderTheOnesThereAreAndTheWayOut() throws {
        func lines(_ triggers: [Trigger], folders: [String]) throws -> [AOMBarAction] {
            let snapshot = try XCTUnwrap(AutomationSelectionSnapshot(triggers, preset: UUID()))
            let list = AutomationActionList(automations: snapshot, page: .init(
                run: { _ in }, turn: { _, _ in }, pin: { _, _ in }, rename: { _ in }, duplicate: { _ in }, folders: folders,
                move: { _, _ in }, newFolder: { _ in }, delete: { _ in }), live: { triggers })
            return try XCTUnwrap(list.actions.first { $0.verb == .moveTo }).choices
        }
        let loose = try lines([trigger("A"), trigger("B")], folders: ["Work"])
        XCTAssertEqual(loose.map(\.title), ["New Folder with Selection…", "Work"])
        XCTAssertNil(loose[1].isOn)
        let kept = try lines([trigger("A", folder: "Work")], folders: ["Work"])
        XCTAssertEqual(kept.map(\.title), ["New Folder…", "Work", "Remove from Folder"])
        XCTAssertEqual(kept[1].isOn, true)
        let mixed = try lines([trigger("A", folder: "Work"), trigger("B")], folders: ["Work"])
        XCTAssertNil(mixed[1].isOn, "not all of them are in it")
        XCTAssertEqual(mixed.last?.title, "Remove from Folder")
    }
}
