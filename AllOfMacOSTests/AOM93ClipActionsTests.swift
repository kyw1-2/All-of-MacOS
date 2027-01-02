import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3 (U2): what can be done to clips, on the Clipboard page and the shelf.
@MainActor
final class AOM93ClipActionsTests: XCTestCase {
    private var board: NSPasteboard!
    private var folder: URL!
    private var store: ClipboardStore!
    private var said: [(text: String, undo: ClipActionList.Undo?)] = []
    private var ran: [String] = []

    override func setUp() async throws {
        board = NSPasteboard(name: .init("AOMClips.\(UUID().uuidString)"))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        said = []
        ran = []
    }

    override func tearDown() async throws {
        await store.flush()
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    /// `pastes`: the shelf, which has an app to paste into.
    private func list(_ ids: [UUID], pastes: Bool = false) throws -> ClipActionList {
        let store = try XCTUnwrap(store)
        let find: @MainActor (UUID) -> ClipboardEntry? = { id in store.entries.first { $0.id == id } }
        let clips = try XCTUnwrap(ClipSelectionSnapshot(ids.compactMap(find)))
        let paste: @MainActor ([ClipboardEntry], ClipActionList.Form) -> Void = { [weak self] in self?.ran.append("paste \($0.count) \($1)") }
        return ClipActionList(store: store, clips: clips, page: .init(
            paste: pastes ? paste : nil, pasteTitle: pastes ? "Paste to Notes" : nil,
            copy: { [weak self] in self?.ran.append("copy \($0.count) \($1)") },
            look: { [weak self] _ in self?.ran.append("look") },
            edit: { [weak self] _ in self?.ran.append("edit") }, share: { _ in },
            open: { [weak self] _ in self?.ran.append("open") }, rename: { [weak self] _ in self?.ran.append("rename") },
            choose: { _ in }, newPinboard: { _ in },
            delete: { [weak self] in self?.ran.append("delete \($0.count)") },
            say: { [weak self] text, _, undo in self?.said.append((text, undo)) }),
            live: { clips.current(find) })
    }

    private func verbs(_ ids: [UUID], pastes: Bool = false) throws -> [AOMVerb] {
        let actions = try list(ids, pastes: pastes).actions
        AOMActionChecks.follow(actions)
        return actions.compactMap(\.verb)
    }

    func testEveryKindOfClipHasOneListInOneOrder() throws {
        let text = try XCTUnwrap(store.createTextItem("Fixture words"))
        let link = try XCTUnwrap(store.createTextItem("https://example.invalid/fixture"))
        XCTAssertEqual(try verbs([text.id]), [.copy, .copyPlain, .addToStack, .edit, .saveAs, .dragAsFile, .share, .quickLook, .pinboards, .pinAsCard, .tags,
                                              .rename, .duplicate, .expire, .choose, .copyAs, .delete])
        XCTAssertTrue(try verbs([link.id]).contains(.openLink))
        // Of several: what is done to all of them, and nothing that is for one.
        let several = try verbs([text.id, link.id])
        XCTAssertEqual(several, [.copy, .copyPlain, .addToStack, .saveAs, .dragAsFile, .share, .pinboards, .tags, .expire, .copyAs, .delete])
        XCTAssertEqual(try list([text.id, link.id]).actions.last?.title, "Delete 2 Items")
        // The shelf pastes, and rewrites what it pastes instead of what it copies.
        let shelf = try list([text.id], pastes: true).actions
        AOMActionChecks.follow(shelf)
        XCTAssertEqual(shelf.prefix(4).compactMap(\.verb), [.paste, .pastePlain, .pasteAs, .copy])
        XCTAssertEqual(shelf.first?.title, "Paste to Notes")
        XCTAssertFalse(shelf.contains { $0.verb == .copyAs })
        XCTAssertEqual(shelf[2].choices.last?.title, "Original")
    }

    func testTheKeysDoWhatTheMenuSays() throws {
        let text = try XCTUnwrap(store.createTextItem("Fixture words"))
        let actions = try list([text.id]).actions
        XCTAssertEqual(AOMActionChecks.verb("c", .command, in: actions), .copy)
        XCTAssertEqual(AOMActionChecks.verb("e", .command, in: actions), .edit)
        XCTAssertEqual(AOMActionChecks.verb("r", .command, in: actions), .rename)
        XCTAssertEqual(AOMActionChecks.verb("y", .command, in: actions), .quickLook)
        XCTAssertEqual(AOMActionChecks.verb(.delete, in: actions), .delete)
        XCTAssertNil(AOMActionChecks.verb("c", in: actions), "a letter alone is typing")
        for action in actions where [.copy, .copyPlain, .edit, .rename, .quickLook, .delete].contains(action.verb) { action.run() }
        XCTAssertEqual(ran, ["copy 1 full", "copy 1 plain", "edit", "look", "rename", "delete 1"])
    }

    func testAClipThatChangedIsNotActedOn() throws {
        let text = try XCTUnwrap(store.createTextItem("Fixture words"))
        let actions = try list([text.id]).actions
        store.editText(entryID: text.id, text: "Other words")
        for action in actions where action.choices.isEmpty { action.run() }
        XCTAssertEqual(ran, [])
        XCTAssertEqual(said.count, 0)
    }

    func testSeveralAreCopiedInTheirOrder() async throws {
        let first = try XCTUnwrap(store.createTextItem("One")), second = try XCTUnwrap(store.createTextItem("Two"))
        let store = try XCTUnwrap(store)
        let clips = [first, second].map(ClipboardLibraryIntent.init)
        let title = try await ClipboardLibraryIntent.write(clips, to: store, plainText: true, playSound: false) { id in
            store.entries.first { $0.id == id }
        }
        XCTAssertEqual(title, "2 items")
        XCTAssertEqual(board.string(forType: .string), "One\nTwo")
        store.editText(entryID: second.id, text: "Changed")
        do {
            _ = try await ClipboardLibraryIntent.write(clips, to: store, playSound: false) { id in store.entries.first { $0.id == id } }
            XCTFail("one of them changed")
        } catch is CancellationError {}
    }

    func testPinsAndTagsOfSeveralAreTakenBackAtOnce() throws {
        let first = try XCTUnwrap(store.createTextItem("One")), second = try XCTUnwrap(store.createTextItem("Two"))
        let work = store.createBoard(name: "Work"), home = store.createBoard(name: "Home")
        store.settings.onePinboardPerItem = true
        store.pin(entryID: first.id, boardID: home.id)
        let ids = [first.id, second.id]

        var boards = try XCTUnwrap(try list(ids).actions.first { $0.verb == .pinboards })
        XCTAssertEqual(boards.choices.map(\.title), ["Move to Work", "Move to Home", "New Pinboard…"])
        boards.choices[0].run()
        XCTAssertEqual(said.last?.text, "Moved 2 items to Work")
        XCTAssertTrue(ids.allSatisfy { id in store.entries.first { $0.id == id }?.pinboardIDs == [work.id] })
        boards = try XCTUnwrap(try list(ids).actions.first { $0.verb == .pinboards })
        XCTAssertEqual(boards.choices[0].isOn, true, "both are on it")
        said.last?.undo?.run()
        XCTAssertEqual(store.entries.first { $0.id == first.id }?.pinboardIDs, [home.id])
        XCTAssertEqual(store.entries.first { $0.id == second.id }?.pinboardIDs, [])

        _ = store.addTags(["receipt"], to: [first.id])
        var tags = try XCTUnwrap(try list(ids).actions.first { $0.verb == .tags })
        XCTAssertEqual(tags.choices[0].isOn, false, "one of them hasn't it")
        tags.choices[0].run()
        tags = try XCTUnwrap(try list(ids).actions.first { $0.verb == .tags })
        XCTAssertEqual(tags.choices[0].isOn, true)
        said.last?.undo?.run()
        XCTAssertEqual(store.entries.first { $0.id == second.id }?.tagList, [])
        XCTAssertEqual(store.entries.first { $0.id == first.id }?.tagList, ["receipt"])
    }

    func testUnpinningSeveralSaysWhatWasDeleted() {
        XCTAssertEqual(ClipWords.unpinned(1, from: "Work", deleted: 0), "Unpinned from Work")
        XCTAssertEqual(ClipWords.unpinned(3, from: "Work", deleted: 2),
                       "Unpinned 3 items from Work. 2 were older than the history limit, so they were deleted")
        XCTAssertEqual(ClipWords.pinned(1, to: "Work", moved: false), "Pinned to Work")
        XCTAssertEqual(ClipWords.delete(1), "Delete Item")
    }

    func testTheShelfAndThePageGiveTheSameWords() throws {
        let text = try XCTUnwrap(store.createTextItem("Fixture words"))
        let page = Dictionary(uniqueKeysWithValues: try list([text.id]).actions.map { ($0.verb, $0.title) })
        for action in try list([text.id], pastes: true).actions where page[action.verb] != nil {
            XCTAssertEqual(action.title, page[action.verb])
        }
    }
}
