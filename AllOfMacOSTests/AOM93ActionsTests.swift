import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// What every list of actions keeps to, whatever screen it is for.
@MainActor
enum AOMActionChecks {
    /// The menu has every action once, in AOM's one order, with a line between
    /// two groups and none at its ends; the bar is the start of it.
    static func follow(_ actions: [AOMBarAction], file: StaticString = #filePath, line: UInt = #line) {
        let places = actions.compactMap { $0.verb?.position }
        XCTAssertEqual(places.count, actions.count, "every action has a place", file: file, line: line)
        XCTAssertEqual(places, places.sorted(), "out of order: \(actions.map(\.title))", file: file, line: line)
        XCTAssertEqual(Set(actions.map(\.id)).count, actions.count, file: file, line: line)

        let menu = AOMActionBarModel.menu("Test", actions)
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem }.map(\.title), actions.map(\.title), file: file, line: line)
        XCTAssertNotEqual(menu.items.first?.isSeparatorItem, true, file: file, line: line)
        XCTAssertNotEqual(menu.items.last?.isSeparatorItem, true, file: file, line: line)
        XCTAssertFalse(zip(menu.items, menu.items.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem }, file: file, line: line)

        for limit in 1...4 {
            let bar = AOMActionBarModel.direct(actions, limit: limit)
            XCTAssertLessThanOrEqual(bar.count, limit, file: file, line: line)
            XCTAssertEqual(bar.map(\.title), actions.filter { action in bar.contains { $0.id == action.id } }.map(\.title),
                           "the bar and the menu differ", file: file, line: line)
            XCTAssertFalse(bar.contains { $0.buttonRole == .destructive }, file: file, line: line)
        }
        XCTAssertEqual(AOMActionBarModel.direct(actions, limit: 1).first?.id, actions.first { $0.isPlain }?.id, file: file, line: line)
    }

    /// The verb a key means in this list.
    static func verb(_ key: KeyEquivalent, _ modifiers: SwiftUI.EventModifiers = [], in actions: [AOMBarAction]) -> AOMVerb? {
        actions.first { $0.answers(key, modifiers) }?.verb
    }
}

/// 9.3 (U2): the bar, the right-click menu, "…", the keys and VoiceOver are
/// made from one list.
@MainActor
final class AOM93ActionsTests: XCTestCase {
    // MARK: The order

    func testEveryVerbBelongsToOneOfSixGroupsInOrder() {
        let groups = AOMVerb.allCases.map(\.group)
        XCTAssertEqual(groups, groups.sorted())
        XCTAssertEqual(Set(groups), Set(0...5))
        XCTAssertEqual(AOMVerb.allCases.filter { $0.role == .destructive },
                       [.removeFromShelf, .removeFromHistory, .delete, .moveToTrash], "what takes things away is last")
        for verb in AOMVerb.allCases {
            XCTAssertFalse(verb.title.isEmpty)
            XCTAssertNotNil(NSImage(systemSymbolName: verb.symbol, accessibilityDescription: nil), "\(verb): \(verb.symbol)")
        }
    }

    func testAKeyMeansOneThing() {
        let keys = Dictionary(grouping: AOMVerb.allCases.filter { $0.key != nil }) { verb in
            AOMBarAction(verb) {}.keysText ?? ""
        }
        XCTAssertEqual(keys["⌘C"], [.copy])
        XCTAssertEqual(keys["⌘E"], [.annotate, .editRecording], "never both for one thing")
        XCTAssertEqual(keys["⌘S"], [.save])
        XCTAssertEqual(keys["⇧⌘S"], [.saveAs])
        XCTAssertEqual(keys["⌘Y"], [.quickLook])
        XCTAssertEqual(keys["⌘⌫"], [.removeFromShelf, .removeFromHistory, .delete, .moveToTrash])
        XCTAssertEqual(keys.filter { $0.value.count > 1 }.count, 2)
    }

    func testDeleteAloneDoesWhatItDoesWithCommand() {
        let actions = [AOMBarAction(.copy) {}, AOMBarAction(.delete) {}]
        XCTAssertEqual(AOMActionChecks.verb(.delete, in: actions), .delete)
        XCTAssertEqual(AOMActionChecks.verb(.delete, .command, in: actions), .delete)
        XCTAssertNil(AOMActionChecks.verb(.delete, .option, in: actions))
        XCTAssertNil(AOMActionChecks.verb("c", in: actions), "a letter alone is typing")
        XCTAssertEqual(AOMActionChecks.verb("c", .command, in: actions), .copy)
        XCTAssertEqual(AOMActionChecks.verb("C", .command, in: actions), .copy, "with Caps Lock")
    }

    // MARK: The bar and the menu

    func testSaveAsWaitsInTheMenuWhileThereIsASave() {
        let both = [AOMBarAction(.copy) {}, AOMBarAction(.save) {}, AOMBarAction(.saveAs) {}, AOMBarAction(.share) {}]
        XCTAssertEqual(AOMActionBarModel.direct(both, limit: 4).map(\.verb), [.copy, .save, .share])
        XCTAssertEqual(AOMActionBarModel.direct([both[0], both[2]], limit: 4).map(\.verb), [.copy, .saveAs])
        AOMActionChecks.follow(both)
    }

    func testTheMenuShowsKeysMarksListsAndWhatCantBeDone() throws {
        var ran: [String] = []
        var copy = AOMBarAction(.copy) { ran.append("copy") }
        copy.isEnabled = false
        let keep = AOMBarAction(.keep, isOn: true) { ran.append("keep") }
        let rotate = AOMBarAction.choice("Rotate Left") { ran.append("rotate") }
        let resize = AOMBarAction.choice("Resize…", startsGroup: true) { ran.append("resize") }
        let change = try XCTUnwrap(AOMBarAction(.changeImage, choices: [rotate, resize]))
        XCTAssertNil(AOMBarAction(.changeImage, choices: []), "an empty list isn't offered")
        let actions = [copy, keep, change, AOMBarAction(.delete) { ran.append("delete") }]
        AOMActionChecks.follow([AOMBarAction(.copy) {}] + actions.dropFirst())

        let menu = AOMActionBarModel.menu("Test", actions)
        XCTAssertEqual(menu.items.map(\.title), ["Copy", "", "Keep in History", "", "Change Image", "", "Delete"])
        XCTAssertFalse(menu.items[0].isEnabled)
        XCTAssertEqual(menu.items[0].keyEquivalent, "c")
        XCTAssertEqual(menu.items[0].keyEquivalentModifierMask, .command)
        XCTAssertEqual(menu.items[2].state, .on)
        XCTAssertEqual(menu.items[4].submenu?.items.map(\.title), ["Rotate Left", "", "Resize…"])
        XCTAssertEqual(menu.items[6].keyEquivalent, "\u{8}")
        let item = try XCTUnwrap(menu.items[4].submenu?.items.first)
        (item.target as? QuickAccessMenuAction)?.run(item)
        XCTAssertEqual(ran, ["rotate"])
        XCTAssertEqual(AOMActionBarModel.direct(actions, limit: 4).map(\.verb), [.copy], "one with a mark or a list stays in the menu")
    }

    func testVoiceOverNamesTheListAnActionIsIn() throws {
        var off = AOMBarAction(.copy) {}
        off.isEnabled = false
        let change = try XCTUnwrap(AOMBarAction(.changeImage, choices: [.choice("Rotate Left") {}, .choice("Resize…") {}]))
        let spoken = AOMSpokenActions.flat([off, AOMBarAction(.save) {}, change])
        XCTAssertEqual(spoken.map(\.title), ["Save", "Change Image: Rotate Left", "Change Image: Resize…"])
        XCTAssertEqual(Set(spoken.map(\.id)).count, 3)
    }

    func testTheBarIsThereWhilePickingBeforeAnythingIsChosen() {
        XCTAssertFalse(AOMBarContext(title: "Select captures").isShown)
        XCTAssertTrue(AOMBarContext(title: "Select captures", end: {}).isShown)
        XCTAssertTrue(AOMBarContext(title: "Budget", actions: [AOMBarAction(.copy) {}]).isShown)
    }
}
