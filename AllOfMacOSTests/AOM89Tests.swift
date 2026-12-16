import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.9: the rest of the external reference spec
/// (docs/AOM-UIUX-외부레퍼런스-조사-명세서.md).
@MainActor
final class AOM89Tests: XCTestCase {
    // MARK: R-13 row hover

    func testListRowsHaveNoHoverFillButTilesDo() {
        XCTAssertEqual(AOMRowButtonStyle.fillOpacity(pressed: false, hovering: true, enabled: true, dips: false), 0)
        XCTAssertEqual(AOMRowButtonStyle.fillOpacity(pressed: false, hovering: true, enabled: true, dips: true), 0.05)
        XCTAssertEqual(AOMRowButtonStyle.fillOpacity(pressed: true, hovering: false, enabled: true, dips: false), 0.10)
        XCTAssertEqual(AOMRowButtonStyle.fillOpacity(pressed: false, hovering: true, enabled: false, dips: true), 0)
    }

    // MARK: R-02 glass contrast, R-04 press

    func testLauncherGlassKeepsALegibleTint() {
        XCTAssertEqual(AOMLauncherAppearance.legibleOpacity(0.3, glass: true), AOMLauncherAppearance.glassMinimumOpacity)
        XCTAssertEqual(AOMLauncherAppearance.legibleOpacity(0.9, glass: true), 0.9)
        XCTAssertEqual(AOMLauncherAppearance.legibleOpacity(0.3, glass: false), 0.3)
    }

    func testGlassButtonsUseTheSystemPressFrom27() {
        XCTAssertFalse(AOMMotion.usesSystemGlassPress(onMajorVersion: 26))
        XCTAssertTrue(AOMMotion.usesSystemGlassPress(onMajorVersion: 27))
    }

    // MARK: R-191 permission recovery

    func testPermissionRefusalIsRecognised() {
        XCTAssertTrue(AudioPermissionRecovery.isRefusal("Audio capture was refused (-1). Check Screen & System Audio Recording permission."))
        XCTAssertFalse(AudioPermissionRecovery.isRefusal("Output device disappeared"))
        XCTAssertFalse(AudioPermissionRecovery.isRefusal(nil))
    }

    func testRelaunchWaitsForThisProcess() {
        let args = AOMRelaunch.arguments(pid: 42, bundlePath: "/Applications/All of MacOS.app")
        XCTAssertEqual(args.first, "-c")
        XCTAssertEqual(Array(args.suffix(2)), ["42", "/Applications/All of MacOS.app"])
        XCTAssertTrue(args[1].contains("kill -0"))
    }

    // MARK: R-242 locked pinboards

    func testOlderPinboardsDecodeUnlocked() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Work","color":"blue"}"#
        let board = try JSONDecoder().decode(ClipboardPinboard.self, from: Data(json.utf8))
        XCTAssertNil(board.isLocked)
    }

    func testLockedPinboardItemsStayOutOfHistoryAndMCP() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = ClipboardStore(directory: path)
        await store.ready()
        let open = try XCTUnwrap(store.createTextItem("visible note"))
        let secret = try XCTUnwrap(store.createTextItem("locked note"))
        let board = store.createBoard(name: "Private")
        store.pin(entryID: secret.id, boardID: board.id)
        store.setBoardLocked(id: board.id, locked: true)

        XCTAssertFalse(store.visibleEntries().contains { $0.id == secret.id })
        XCTAssertTrue(store.visibleEntries().contains { $0.id == open.id })
        XCTAssertFalse(store.filtered().contains { $0.id == secret.id })
        XCTAssertFalse(store.filtered(query: "locked").contains { $0.id == secret.id })
        XCTAssertTrue(store.filtered(board: board.id).isEmpty, "closed until unlocked")

        store.markBoardUnlocked(id: board.id)
        XCTAssertEqual(store.filtered(board: board.id).map(\.id), [secret.id])
        XCTAssertFalse(store.filtered().contains { $0.id == secret.id }, "history still leaves it out")
        XCTAssertTrue(store.filtered(board: board.id, revealOpenBoard: false).isEmpty, "MCP never sees it")

        store.relockBoards()
        XCTAssertTrue(store.filtered(board: board.id).isEmpty)
        store.setBoardLocked(id: board.id, locked: false)
        XCTAssertTrue(store.filtered().contains { $0.id == secret.id })
    }
}

@MainActor
final class AOM89MoreTests: XCTestCase {
    // MARK: R-232

    func testControlClickOpensTheStatusMenu() {
        XCTAssertTrue(AppDelegate.statusClickWantsMenu(rightClick: false, modifiers: .control))
        XCTAssertTrue(AppDelegate.statusClickWantsMenu(rightClick: true, modifiers: []))
        XCTAssertTrue(AppDelegate.statusClickWantsMenu(rightClick: false, modifiers: .option))
        XCTAssertFalse(AppDelegate.statusClickWantsMenu(rightClick: false, modifiers: []))
    }

    // MARK: R-240

    func testShowInHistoryClearsFiltersAndSelectsTheItem() {
        let state = ClipboardPanelState()
        let id = UUID()
        state.query = "invoice"
        state.kind = .text
        state.recentDays = 7
        XCTAssertTrue(state.isFiltering)
        state.showInHistory(id)
        XCTAssertFalse(state.isFiltering)
        XCTAssertEqual(state.selected, [id])
        XCTAssertEqual(state.focusedID, id)
        XCTAssertEqual(state.keyboardScrollTarget, id)
    }
}
