import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3 (U2): what can be done to automations, on their page.
@MainActor
final class AOM93AutomationActionsTests: XCTestCase {
    private let preset = UUID()
    private var listed: [Trigger] = []
    private var ran: [String] = []

    override func setUp() {
        listed = []
        ran = []
    }

    private func trigger(_ name: String, isOn: Bool = true, isPinned: Bool = false) -> Trigger {
        var trigger = Trigger(name: name, input: .keyboardShortcut(KeyboardShortcut(keyCode: 0, modifiers: .command)))
        trigger.isEnabled = isOn
        trigger.isFavorite = isPinned
        trigger.actions = [TriggerAction(actionType: .openCaptureHistory)]
        return trigger
    }

    private func list(_ triggers: [Trigger], isPicked: Bool = false, table: Bool = false) throws -> [AOMBarAction] {
        listed = triggers
        let snapshot = try XCTUnwrap(AutomationSelectionSnapshot(triggers, preset: preset))
        let choose: @MainActor (Trigger) -> Void = { [weak self] _ in self?.ran.append("choose") }
        let actions = AutomationActionList(automations: snapshot, isPicked: isPicked, page: .init(
            run: { [weak self] in self?.ran.append("run \($0.name)") },
            turn: { [weak self] in self?.ran.append("turn \($0.count) \($1)") },
            pin: { [weak self] in self?.ran.append("pin \($0.count) \($1)") },
            rename: { [weak self] in self?.ran.append("rename \($0.name)") },
            duplicate: { [weak self] in self?.ran.append("duplicate \($0.count)") },
            choose: table ? nil : choose,
            folders: AutomationFolders.all(in: triggers),
            move: { [weak self] in self?.ran.append("move \($0.count) \($1 ?? "out")") },
            newFolder: { [weak self] in self?.ran.append("new folder \($0.count)") },
            delete: { [weak self] in self?.ran.append("delete \($0.count)") }),
            live: { [weak self, preset] in snapshot.current(in: self?.listed ?? [], preset: preset) }).actions
        AOMActionChecks.follow(actions)
        return actions
    }

    func testOneAutomationHasOneListInOneOrder() throws {
        let actions = try list([trigger("Paste the date")])
        XCTAssertEqual(actions.map(\.verb), [.run, .turnOff, .pinToToday, .rename, .duplicate, .choose, .moveTo, .delete])
        XCTAssertTrue(try XCTUnwrap(actions.first).isBound, "⌘↩ runs it while a step is being edited")
        XCTAssertFalse(try list([trigger("Paste the date")], table: true).contains { $0.verb == .choose }, "the table chooses macOS's own way")
        XCTAssertEqual(try list([trigger("A")], isPicked: true).first { $0.verb == .choose }?.title, "Deselect")
        XCTAssertEqual(try list([trigger("A", isOn: false, isPinned: true)]).map(\.title).filter { $0.contains("Turn") || $0.contains("Today") },
                       ["Turn On", "Unpin from Today"])
        var empty = trigger("Nothing to do")
        empty.actions = []
        XCTAssertFalse(try list([empty]).contains { $0.verb == .run })
    }

    func testOfSeveralOnlyWhatIsDoneToAll() throws {
        let actions = try list([trigger("A"), trigger("B", isOn: false), trigger("C")])
        XCTAssertEqual(actions.map(\.verb), [.turnOn, .turnOff, .pinToToday, .duplicate, .moveTo, .delete])
        XCTAssertEqual(actions.last?.title, "Delete 3 Automations")
        actions.forEach { $0.run() }
        XCTAssertEqual(ran, ["turn 3 true", "turn 3 false", "pin 3 true", "duplicate 3", "delete 3"])
        let snapshot = try XCTUnwrap(AutomationSelectionSnapshot(listed, preset: preset))
        XCTAssertEqual(snapshot.title, "3 automations")
        XCTAssertEqual(snapshot.details, ["2 on", "1 off"])
        XCTAssertNil(AutomationSelectionSnapshot([], preset: preset))
    }

    /// A menu can stay open while a search or a deletion takes one away.
    func testNothingIsDoneWhenOneOfThemIsGone() throws {
        let actions = try list([trigger("A"), trigger("B")])
        listed.removeLast()
        actions.forEach { $0.run() }
        XCTAssertEqual(ran, [])
        let one = try list([trigger("A")])
        one.first { $0.verb == .rename }?.run()
        XCTAssertEqual(ran, ["rename A"])
    }

    func testTheKeysDoWhatTheMenuSays() throws {
        let actions = try list([trigger("A")])
        XCTAssertEqual(AOMActionChecks.verb(.return, .command, in: actions), .run)
        XCTAssertEqual(AOMActionChecks.verb("r", .command, in: actions), .rename)
        XCTAssertEqual(AOMActionChecks.verb(.delete, in: actions), .delete)
    }

    func testWhatTheyAreCalledAfterwards() {
        let one = [trigger("Paste the date")], two = one + [trigger("B")]
        XCTAssertEqual(AutomationWords.done("Deleted", one), "Deleted “\(one[0].displayName)”")
        XCTAssertEqual(AutomationWords.done("Deleted", two), "Deleted 2 automations")
        XCTAssertEqual(AutomationWords.delete(1), "Delete Automation")
    }

    func testDeletingSeveralLeavesNoneOfThemOpen() throws {
        let app = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        let some = [trigger("A"), trigger("B"), trigger("C")]
        some.forEach { app.currentPreset.triggers.append($0) }
        app.selectedTrigger = some[1]
        app.removeTriggers([some[0].id, some[1].id])
        XCTAssertFalse(app.currentPreset.triggers.contains { [some[0].id, some[1].id].contains($0.id) })
        XCTAssertTrue(app.currentPreset.triggers.contains { $0.id == some[2].id })
        XCTAssertNil(app.selectedTrigger)
    }
}
