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
        XCTAssertEqual(keys["⌘E"], [.edit, .annotate, .editRecording], "never two of them for one thing")
        XCTAssertEqual(keys["⌘S"], [.save])
        XCTAssertEqual(keys["⇧⌘S"], [.saveAs])
        XCTAssertEqual(keys["⌘Y"], [.quickLook])
        XCTAssertEqual(keys["⌘O"], [.openLink])
        XCTAssertEqual(keys["⌘R"], [.rename])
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
        let boards = try XCTUnwrap(AOMBarAction(.pinboards, choices: [.choice("Work", isOn: true) {}, .choice("Home", isOn: false) {}]))
        let spoken = AOMSpokenActions.flat([off, AOMBarAction(.save) {}, boards, change])
        XCTAssertEqual(spoken.map(\.title), ["Save", "Pinboards: Work, on", "Pinboards: Home",
                                             "Change Image: Rotate Left", "Change Image: Resize…"])
        XCTAssertEqual(Set(spoken.map(\.id)).count, 5)
    }

    /// SwiftUI kept the lines of a right-click menu from its first opening: a
    /// card said "Copy" of itself after three had been chosen.
    func testARightClickMenuIsMadeAnewEachTimeItOpens() throws {
        var count = 1, opened: [Bool] = []
        let surface = AOMRightClick.Surface(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
        surface.actions = { count == 0 ? [] : [AOMBarAction(.copy, count == 1 ? nil : "Copy \(count)") {}] }
        surface.onOpen = { opened.append($0) }
        let click = try press(.rightMouseDown)
        XCTAssertEqual(try XCTUnwrap(surface.menu(for: click)).items.map(\.title), ["Copy"])
        count = 3
        let menu = try XCTUnwrap(surface.menu(for: click))
        XCTAssertEqual(menu.items.map(\.title), ["Copy 3"])
        XCTAssertFalse(menu.allowsContextMenuPlugIns, "nothing of other apps at its end")
        surface.menuWillOpen(menu)
        surface.menuDidClose(menu)
        XCTAssertEqual(opened, [true, false], "a ring shows what the open menu is about")
        count = 0
        XCTAssertNil(surface.menu(for: click), "no empty menu")
    }

    func testOnlyAPressThatAsksForAMenuIsNotForTheRow() throws {
        XCTAssertTrue(AOMActionBarModel.opensMenu(try press(.rightMouseDown)))
        XCTAssertTrue(AOMActionBarModel.opensMenu(try press(.leftMouseDown, .control)))
        for held: NSEvent.ModifierFlags in [[], .command, .shift, .option] {
            XCTAssertFalse(AOMActionBarModel.opensMenu(try press(.leftMouseDown, held)))
        }
        XCTAssertFalse(AOMActionBarModel.opensMenu(try press(.leftMouseUp, .control)))
    }

    private func press(_ type: NSEvent.EventType, _ held: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 4, y: 4), modifierFlags: held, timestamp: 0, windowNumber: 0,
                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func testALineCanHaveAPictureOfItsOwn() throws {
        let dot = PasteClipboardPalette.swatch("red", selected: false)
        let boards = try XCTUnwrap(AOMBarAction(.pinboards, choices: [
            .choice("Work", id: "1", image: dot, isOn: true) {}, .choice("Work", id: "2") {}, .choice("New Pinboard…", symbol: "plus", startsGroup: true) {},
        ]))
        let lines = try XCTUnwrap(AOMActionBarModel.menu("Test", [boards]).items.first?.submenu?.items)
        XCTAssertEqual(lines.map(\.title), ["Work", "Work", "", "New Pinboard…"], "two can have the same name")
        XCTAssertTrue(lines[0].image === dot)
        XCTAssertEqual(lines[0].state, .on)
        XCTAssertNil(lines[1].image)
        XCTAssertNotNil(lines[3].image)
    }

    // MARK: Captures

    private var done: [String] = []

    private func capture(_ kind: CaptureKind = .area, title: String? = nil, file: URL? = nil) throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(image: try XCTUnwrap(context.makeImage()), kind: kind, capturedAt: Date(), windowTitle: title, fileURL: file)
    }

    private func file(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data([1, 2, 3]).write(to: url)
        return url
    }

    private func list(_ entries: [CaptureHistoryEntry], onStage: Bool = false, isPicked: Bool = false, isGone: Bool = false,
                      live: (@MainActor () -> [CaptureHistoryEntry]?)? = nil) throws -> [AOMBarAction] {
        let look: @MainActor (CaptureHistoryEntry) -> Void = { _ in self.done.append("look") }
        let choose: @MainActor (CaptureHistoryEntry) -> Void = { _ in self.done.append("choose") }
        return CaptureActionList(
            captures: try XCTUnwrap(CaptureSelectionSnapshot(entries)), isPicked: isPicked, isGone: isGone,
            page: CaptureActionList.Page(copy: { self.done.append("copy \($0.count)") }, save: { self.done.append("save \($0.count)") },
                                         look: onStage ? nil : look, choose: onStage ? nil : choose,
                                         remove: { self.done.append("remove \($0.count)") }, say: { text, _ in self.done.append(text) }),
            live: live ?? { entries }).actions
    }

    func testOneCaptureHasTheSameActionsInTheBarAndTheMenu() throws {
        let unsaved = try list([try capture()])
        XCTAssertEqual(unsaved.compactMap(\.verb), [.copy, .annotate, .save, .saveAs, .pinToScreen, .share, .quickLook, .openInWindow,
                                                    .keep, .reopen, .choose, .copyTable, .removeFromHistory])
        XCTAssertEqual(AOMActionBarModel.direct(unsaved, limit: 4).map(\.title), ["Copy", "Annotate", "Save", "Pin to Screen"])
        let saved = try list([try capture(file: try file("Notes.png"))])
        XCTAssertEqual(saved.compactMap(\.verb), [.copy, .annotate, .saveAs, .pinToScreen, .share, .quickLook, .openInWindow, .showInFinder,
                                                  .keep, .reopen, .choose, .copyTable, .copyFile, .copyPath, .removeFromHistory])
        XCTAssertEqual(AOMActionBarModel.direct(saved, limit: 3).map(\.title), ["Copy", "Annotate", "Save As…"])
        let large = try list([try capture()], onStage: true)
        XCTAssertFalse(large.contains { $0.verb == .quickLook || $0.verb == .choose }, "it is shown large already")
        for actions in [unsaved, saved, large] { AOMActionChecks.follow(actions) }
    }

    func testARecordingIsEditedAndNeverSavedAsAPicture() throws {
        let movie = try list([try capture(.videoRecording, file: try file("Clip.mp4"))])
        XCTAssertEqual(movie.compactMap(\.verb), [.copy, .editRecording, .saveAs, .share, .quickLook, .openInWindow, .showInFinder,
                                                  .keep, .reopen, .choose, .copyPath, .removeFromHistory])
        let missing = try list([try capture(.videoRecording)])
        XCTAssertEqual(missing.compactMap(\.verb), [.copy, .editRecording, .share, .quickLook, .openInWindow,
                                                    .keep, .reopen, .choose, .removeFromHistory])
        XCTAssertEqual(missing.filter { !$0.isEnabled }.compactMap(\.verb), [.copy, .editRecording, .share])
        // The large view looked for its file a moment ago.
        let gone = try list([try capture(.videoRecording, file: try file("Clip.mp4"))], onStage: true, isGone: true)
        XCTAssertEqual(gone.filter { !$0.isEnabled }.compactMap(\.verb), [.copy, .editRecording, .share])
        for actions in [movie, missing, gone] { AOMActionChecks.follow(actions) }
    }

    func testSeveralCapturesSayHowMany() throws {
        let kept = try capture(), other = try capture(), movie = try capture(.videoRecording, file: try file("Clip.mp4"))
        kept.isPinned = true
        let unsaved = try list([kept, other])
        XCTAssertEqual(unsaved.map(\.title), ["Copy", "Copy as Steps", "Save 2", "Share…", "Keep in History", "Remove 2 from History…"])
        XCTAssertEqual(unsaved.first { $0.verb == .keep }?.isOn, false, "only one of them is kept")
        let mixed = try list([kept, movie])
        XCTAssertEqual(mixed.map(\.title), ["Copy", "Save 1", "Share…", "Keep in History", "Remove 2 from History…"])
        let saved = try list([try capture(file: try file("A.png")), try capture(file: try file("B.png"))])
        XCTAssertEqual(saved.compactMap(\.verb), [.copy, .copyAsSteps, .share, .showInFinder, .keep, .copyFile, .copyPath, .removeFromHistory])
        for actions in [unsaved, mixed, saved] { AOMActionChecks.follow(actions) }
        other.isPinned = true
        let all = try XCTUnwrap(try list([kept, other]).first { $0.verb == .keep })
        XCTAssertEqual(all.isOn, true)
        XCTAssertFalse(all.isEnabled, "of several nothing is let go")
    }

    func testKeysOfTheGalleryAreThoseOfTheMenu() throws {
        let unsaved = try list([try capture()])
        XCTAssertEqual(AOMActionChecks.verb("c", .command, in: unsaved), .copy)
        XCTAssertEqual(AOMActionChecks.verb("e", .command, in: unsaved), .annotate)
        XCTAssertEqual(AOMActionChecks.verb("s", .command, in: unsaved), .save)
        XCTAssertEqual(AOMActionChecks.verb("s", [.command, .shift], in: unsaved), .saveAs)
        XCTAssertEqual(AOMActionChecks.verb("p", .command, in: unsaved), .pinToScreen)
        XCTAssertEqual(AOMActionChecks.verb("y", .command, in: unsaved), .quickLook)
        XCTAssertEqual(AOMActionChecks.verb(.delete, in: unsaved), .removeFromHistory)
        let saved = try list([try capture(file: try file("Notes.png"))])
        XCTAssertNil(AOMActionChecks.verb("s", .command, in: saved), "it has its file")
        let movie = try list([try capture(.videoRecording, file: try file("Clip.mp4"))])
        XCTAssertEqual(AOMActionChecks.verb("e", .command, in: movie), .editRecording)
    }

    func testAnActionLooksAtTheCapturesAgain() throws {
        let one = try capture(), two = try capture()
        var now: [CaptureHistoryEntry]? = [one, two]
        let actions = try list([one, two], live: { now })
        actions.first { $0.verb == .copy }?.run()
        actions.first { $0.verb == .save }?.run()
        actions.first { $0.verb == .removeFromHistory }?.run()
        XCTAssertEqual(done, ["copy 2", "save 2", "remove 2"])
        done = []
        now = nil
        actions.forEach { $0.run() }
        XCTAssertEqual(done, [], "a menu that stayed open over a change does nothing")
    }

    func testPickedCapturesCanBeLeftOutFromTheMenu() throws {
        let entry = try capture()
        let action = try XCTUnwrap(try list([entry], isPicked: true).first { $0.verb == .choose })
        XCTAssertEqual(action.title, "Deselect")
        action.run()
        XCTAssertEqual(done, ["choose"])
        XCTAssertEqual(try list([entry]).first { $0.verb == .choose }?.title, "Select")
    }

    // MARK: What the bar says

    func testTheBarSaysWhatIsChosenTheMostImportantFirst() throws {
        let entry = try capture(.window, title: "Budget")
        let one = try XCTUnwrap(CaptureSelectionSnapshot([entry]))
        XCTAssertEqual(one.title, "Budget")
        XCTAssertEqual(one.details.prefix(2), ["Not saved", "2 × 2"])
        let several = try XCTUnwrap(CaptureSelectionSnapshot([entry, try capture()]))
        XCTAssertEqual(several.title, "2 captures")
        XCTAssertEqual(several.details, ["2 not saved"])
        let missing = try XCTUnwrap(CaptureSelectionSnapshot([entry, try capture(.videoRecording)]))
        XCTAssertEqual(missing.details, ["A recording file is unavailable"])
    }

    func testTheBarIsThereWhilePickingBeforeAnythingIsChosen() {
        XCTAssertFalse(AOMBarContext(title: "Select captures").isShown)
        XCTAssertTrue(AOMBarContext(title: "Select captures", end: {}).isShown)
        XCTAssertTrue(AOMBarContext(title: "Budget", actions: [AOMBarAction(.copy) {}]).isShown)
    }
}
