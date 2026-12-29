import AppKit
import Combine
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Only private fixtures. These tests never use the system Trash or pasteboard.
@MainActor
final class ShelfAndRuleReviewTests: XCTestCase {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("ShelfAndRuleReview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                        windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                        isARepeat: repeating, keyCode: code))
    }

    func testShelfDeleteOnlyRemovesAnExplicitSelection() throws {
        let dir = try scratch()
        let store = FilesShelfStore(directory: dir)
        let items = store.add([dir.appendingPathComponent("absent-A"), dir.appendingPathComponent("absent-B")])
        let controller = FilesShelfPanelController(store: store)
        XCTAssertTrue(controller.handleKey(try key(51)))
        XCTAssertTrue(controller.handleKey(try key(117)))
        XCTAssertEqual(store.items, items)
        XCTAssertTrue(controller.handleKey(try key(125)))
        XCTAssertEqual(controller.model.selection, [items[0].id])
        XCTAssertFalse(controller.handleKey(try key(51, flags: .option)))
        XCTAssertTrue(controller.handleKey(try key(51, flags: .command, repeating: true)))
        XCTAssertTrue(controller.handleKey(try key(51, repeating: true)))
        XCTAssertEqual(store.items, items)
        XCTAssertTrue(controller.handleKey(try key(117)))
        XCTAssertEqual(store.items, [items[1]])
        XCTAssertTrue(controller.handleKey(try key(51)))
        XCTAssertEqual(store.items, [items[1]])
        controller.model.undo?()
        XCTAssertEqual(store.items, items)
        // 9.3: ⌘⌫ too, as in every list.
        XCTAssertTrue(controller.handleKey(try key(125)))
        XCTAssertTrue(controller.handleKey(try key(51, flags: .command)))
        XCTAssertEqual(store.items.count, 1)
    }

    func testPinSurvivesBulkClearAndStaleMenuCannotRemoveNewTargets() throws {
        let dir = try scratch()
        let store = FilesShelfStore(directory: dir)
        let items = store.add([dir.appendingPathComponent("a"), dir.appendingPathComponent("b")])
        let controller = FilesShelfPanelController(store: store)
        let old = Set(items.map(\.id))
        store.toggleItemPin(items[0].id)
        controller.clearUnpinned(old)
        XCTAssertEqual(store.items.count, 2)
        controller.clearUnpinned([items[1].id])
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(item.id, items[0].id)
        XCTAssertTrue(try JSONDecoder().decode(FilesShelfItem.self, from: JSONEncoder().encode(item)).isPinned)
        XCTAssertFalse(try JSONDecoder().decode(FilesShelfItem.self, from: JSONEncoder().encode(items[0])).isPinned)
    }

    func testShelfUndoKeepsTheReaddedRowOnce() throws {
        let dir = try scratch(), url = dir.appendingPathComponent("계획.txt")
        let store = FilesShelfStore(directory: dir), page = AOMToastModel()
        let controller = FilesShelfPanelController(store: store)
        let old = store.add([url, dir.appendingPathComponent("other")])
        controller.remove(Set(old.map(\.id)), page: page)
        let current = try XCTUnwrap(store.add([url]).first)
        store.toggleItemPin(current.id)
        page.performAction()
        XCTAssertEqual(store.items.map(\.id), [current.id, old[1].id])
        XCTAssertTrue(store.items.first?.isPinned == true)
    }

    func testPageUndoDoesNotInvokeALaterPanelAction() throws {
        let dir = try scratch()
        let store = FilesShelfStore(directory: dir)
        let items = store.add([dir.appendingPathComponent("a"), dir.appendingPathComponent("b")])
        let controller = FilesShelfPanelController(store: store)
        let page = AOMToastModel()
        controller.remove([items[0].id], page: page)
        let panelUndo = try XCTUnwrap(controller.model.undo)
        controller.remove([items[1].id])
        page.performAction()
        XCTAssertEqual(store.items, [items[0]])
        store.remove([items[0].id])
        panelUndo()
        XCTAssertTrue(store.items.isEmpty, "The same Undo must not run twice")
        controller.model.undo?()
        XCTAssertEqual(store.items, [items[1]])
    }

    func testReceivedReviewRejectsReplacementAndOutsideFolder() throws {
        let dir = try scratch()
        let original = dir.appendingPathComponent("original.txt")
        try Data("fixture".utf8).write(to: original)
        let review = try XCTUnwrap(FilesShelfPanelController.ReceivedReview(urls: [original]))
        XCTAssertTrue(review.stillMatches(original, in: dir))
        XCTAssertFalse(review.stillMatches(original, in: dir.appendingPathComponent("different")))
        try FileManager.default.moveItem(at: original, to: dir.appendingPathComponent("kept.txt"))
        try Data("other".utf8).write(to: original)
        XCTAssertFalse(review.stillMatches(original, in: dir))
    }

    private func ruleModel() throws -> FolderRulesPageModel {
        let dir = try scratch()
        let folder = FolderRuleFolder(path: dir.appendingPathComponent("missing-watch-folder").path)
        let rule = FolderRule(folderID: folder.id, name: "Test", isEnabled: true,
                              conditions: [.name(.is, ["fixture.txt"])], actions: [.init(kind: .moveToTrash)])
        let store = FolderRulesStore(directory: dir)
        try store.save(FolderRulesConfig(isEnabled: false, folders: [folder], rules: [rule]))
        let engine = FolderRulesEngine(store: store, environment: .live, publishesStatus: false)
        engine.gateIsOpen = { false }
        let model = FolderRulesPageModel(engine: engine)
        model.selection = .rule(rule.id)
        return model
    }

    func testPauseAfterReviewKeepsChecksAndNeverQueuesTheSelection() async throws {
        let model = try ruleModel()
        let loaded = expectation(description: "Initial preview finished")
        let token = model.$previewLoading.filter { !$0 }.prefix(1).sink { _ in loaded.fulfill() }
        await fulfillment(of: [loaded], timeout: 5)
        token.cancel()
        let rule = try XCTUnwrap(model.draft)
        let url = try scratch().appendingPathComponent("fixture.txt")
        let item = FolderRulePreviewItem(id: "sample", info: FolderRuleFileInfo(url: url),
                                         state: .willRun, steps: [], conditionResults: [true])
        model.preview = FolderRulePreview(ruleID: rule.id, folderState: .ok(items: 1),
                                          items: [item], inProgress: 0, scanned: 1)
        model.engine.gateIsOpen = { true }
        XCTAssertNil(model.reviewPicked())
        let all = try XCTUnwrap(model.reviewPicked(allWhenEmpty: true))
        XCTAssertEqual(all.items, [item])
        XCTAssertTrue(model.pickedItems.isEmpty)
        model.pickAll(true)
        let review = try XCTUnwrap(model.reviewPicked())
        model.engine.gateIsOpen = { false }
        model.runPicked(review)
        XCTAssertEqual(model.pickedItems, [item])
        XCTAssertEqual(model.engine.message?.text, "AOM is paused. Resume it to run the rule.")
        XCTAssertFalse(model.engine.isRunning)
        model.engine.gateIsOpen = { true }
        XCTAssertEqual(model.reviewPicked()?.items, [item])
    }

    func testDraftAuthorityDoesNotReachSavedTrashActionBeforeApply() throws {
        let model = try ruleModel()
        let saved = try XCTUnwrap(model.selectedRule)
        model.edit { $0.actions = [.init(kind: .rename, pattern: "new-name")] }
        model.binding(\.runWithoutAsking, fallback: false).wrappedValue = true
        XCTAssertTrue(model.hasUnappliedChanges)
        XCTAssertEqual(model.selectedRule, saved)
        XCTAssertTrue(saved.needsApproval)
        model.revertChanges()
        XCTAssertEqual(model.draft, saved)
        model.binding(\.runWithoutAsking, fallback: false).wrappedValue = true
        XCTAssertTrue(FolderRulesPreviewFreshness.isStale(previewFor: saved, draft: model.draft))
        model.applyChanges()
        XCTAssertEqual(model.selectedRule?.runWithoutAsking, true)
        XCTAssertFalse(model.hasUnappliedChanges)
    }

    func testChangedSavedPolicyCannotAuthorizeUnreviewedDraftSteps() throws {
        let model = try ruleModel()
        var external = try XCTUnwrap(model.selectedRule)
        model.edit { $0.actions = [.init(kind: .compress)] }
        external.runWithoutAsking = true
        model.engine.update(external)
        XCTAssertTrue(model.hasConflict)
        model.applyChanges()
        XCTAssertEqual(model.selectedRule, external)
        XCTAssertEqual(model.draft?.runWithoutAsking, false)
        model.revertChanges()
        XCTAssertEqual(model.draft, external)
        XCTAssertFalse(model.hasConflict)
    }
}
