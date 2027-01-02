import AppKit
import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 04-5, 14-3): what Text Actions did to the clipboard on the
/// way to a selection.
@MainActor
final class AOM92PasteboardTests: XCTestCase {
    private func board(_ items: [[String: Data]]) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("AOM92-\(UUID().uuidString)"))
        addTeardownBlock { @MainActor in board.releaseGlobally() }
        PasteboardSnapshot(items: items).restore(to: board)
        return board
    }

    func testPrivateClipboardTransformAndRestoreKeepExpiry() async {
        let board = board([])
        ClipboardMCPSettings.copyPrivately("fixture", seconds: 0.5, pasteboard: board)
        let original = PasteboardSnapshot.capture(board)
        XCTAssertTrue(ParityActions.transformClipboard(board, using: .uppercase))
        XCTAssertEqual(board.string(forType: .string), "FIXTURE")
        XCTAssertTrue(AOMPasteboardPrivacy.isMarkedPrivate(board))
        let transformed = PasteboardSnapshot.capture(board)
        XCTAssertEqual(original.items.first?[PasteboardSnapshot.expiryType], transformed.items.first?[PasteboardSnapshot.expiryType])
        board.clearContents()
        XCTAssertTrue(transformed.restore(to: board))
        try? await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertNil(board.string(forType: .string))
        XCTAssertTrue(original.restore(to: board))
        XCTAssertNil(board.string(forType: .string))
    }

    func testBackgroundSnapshotRejectsOversizeAndNewerCopies() async {
        let board = board([[NSPasteboard.PasteboardType.string.rawValue: Data("original".utf8)]])
        let limited = await withCheckedContinuation { done in
            PasteboardSnapshot.capture(board, limit: 2) { done.resume(returning: $0) }
        }
        XCTAssertNil(limited)
        let stale = await withCheckedContinuation { done in
            PasteboardSnapshot.capture(board) { done.resume(returning: $0) }
            board.clearContents()
            board.setString("newer", forType: .string)
        }
        XCTAssertNil(stale)
        XCTAssertEqual(board.string(forType: .string), "newer")
    }

    /// Office and some browsers offer types they don't deliver.
    func testATypeThatIsNotDeliveredDoesNotStopTheRest() async {
        final class Empty: NSObject, NSPasteboardItemDataProvider {
            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
        }
        let board = board([]), item = NSPasteboardItem(), provider = Empty()
        item.setString("kept", forType: .string)
        item.setDataProvider(provider, forTypes: [NSPasteboard.PasteboardType("com.allofmacos.test.promised")])
        board.clearContents()
        XCTAssertTrue(board.writeObjects([item]))
        let copy = PasteboardSnapshot.bounded(board, limit: .max)
        XCTAssertEqual(copy?.items.first?[NSPasteboard.PasteboardType.string.rawValue], Data("kept".utf8))
        XCTAssertNil(PasteboardSnapshot.whole(board))
        var pressed = false
        let pasted = await withCheckedContinuation { done in
            ExtendedActions.pasteString("text", pasteboard: board, press: { pressed = true; return true }, restoreDelay: 0.05) { done.resume(returning: $0) }
        }
        XCTAssertTrue(pasted && pressed)
        XCTAssertEqual(board.string(forType: .string), "kept")
    }

    func testCancelledPasteRestoresWithoutPressing() async {
        let board = board([[NSPasteboard.PasteboardType.string.rawValue: Data("previous".utf8)]])
        var cancelled = false
        let ok: Bool = await withCheckedContinuation { done in
            ExtendedActions.pasteString("replacement", pasteboard: board, isCancelled: { cancelled },
                                        press: { XCTFail("Paste was cancelled"); return true }, restoreDelay: 0) {
                done.resume(returning: $0)
            }
            XCTAssertEqual(board.string(forType: .string), "replacement")
            cancelled = true
        }
        XCTAssertFalse(ok)
        XCTAssertEqual(board.string(forType: .string), "previous")
    }

    func testAClipboardIsPutAsideUpToALimit() {
        let text = NSPasteboard.PasteboardType.string.rawValue, custom = "com.example.aom-test"
        let board = board([[text: Data("hello".utf8), custom: Data(count: 1_000)], [text: Data("again".utf8)]])
        let whole = PasteboardSnapshot.capture(board)
        XCTAssertEqual(whole.items.count, 2)
        XCTAssertEqual(whole.items[0][custom]?.count, 1_000)
        XCTAssertEqual(PasteboardSnapshot.bounded(board), whole)
        XCTAssertEqual(PasteboardSnapshot.whole(board), whole)
        XCTAssertNil(PasteboardSnapshot.bounded(board, limit: 500), "larger than that isn't copied aside")
        let other = self.board([])
        XCTAssertTrue(whole.restore(to: other))
        XCTAssertEqual(PasteboardSnapshot.capture(other), whole)
    }

    func testOnlyADragThatBeganOnTextPressesCopy() {
        func mayCopy(_ gesture: TextSelectionMonitor.Gesture.Kind?, automatic: Bool = true, text: Bool = false, role: String? = "AXWindow",
                     optedIn: Bool = false) -> Bool {
            TextActionsGate.mayUseCopyFallback(automatic: automatic, gesture: gesture, bundleID: "com.openai.codex",
                                               startedOnText: text, startRole: role, optedIn: optedIn)
        }
        XCTAssertFalse(mayCopy(.drag), "a window was moved")
        XCTAssertFalse(mayCopy(.drag, role: "AXScrollBar", optedIn: true))
        XCTAssertTrue(mayCopy(.drag, text: true, role: "AXStaticText"))
        XCTAssertFalse(mayCopy(.drag, role: nil), "the app doesn't say, and nobody asked for Copy")
        XCTAssertTrue(mayCopy(.drag, role: nil, optedIn: true))
        XCTAssertTrue(mayCopy(.keyboard))
        XCTAssertTrue(mayCopy(nil, automatic: false), "the shortcut asks by hand")
        XCTAssertFalse(mayCopy(.doubleClick, text: true))
    }

    /// 13-15: the copy made in the background is the same one.
    func testAClipboardIsCopiedInTheBackground() async {
        let board = board([[NSPasteboard.PasteboardType.string.rawValue: Data("hello".utf8), "com.example.aom-test": Data(count: 1_000)]])
        let copy = await withCheckedContinuation { continuation in PasteboardSnapshot.capture(board) { continuation.resume(returning: $0) } }
        XCTAssertEqual(copy, PasteboardSnapshot.capture(board))
        XCTAssertEqual(copy?.size, 1_005)
    }

    /// 14-2: a press on a control of the app's own is the end of the look.
    func testAPressOnAControlSelectsNothing() {
        XCTAssertTrue(TextActionsGate.isControl(role: "AXButton", inPage: false))
        XCTAssertTrue(TextActionsGate.isControl(role: "AXScrollBar", inPage: false))
        XCTAssertFalse(TextActionsGate.isControl(role: "AXButton", inPage: true), "a page's button can be a card of text")
        for role in TextActionsGate.textRoles.union(["AXWebArea", "AXGroup", "AXWindow", "AXComboBox", "AXLink", "AXCell"]) {
            XCTAssertFalse(TextActionsGate.isControl(role: role, inPage: false), role)
        }
        XCTAssertFalse(TextActionsGate.isControl(role: nil, inPage: false))
    }

    func testOnlyADragAsksForTheDragPasteboard() {
        var asked = 0
        func gesture(_ clicks: Int, _ distance: CGFloat, dragged: Bool = false,
                     _ options: TextSelectionMonitor.Options = .init(drag: true, clicks: true)) -> TextSelectionMonitor.Gesture.Kind? {
            TextSelectionMonitor.gesture(clickCount: clicks, distance: distance, flags: [], dragged: { asked += 1; return dragged }(),
                                         options: options)
        }
        XCTAssertNil(gesture(1, 0))
        XCTAssertEqual(gesture(2, 1), .doubleClick)
        XCTAssertNil(gesture(1, 200, .init(drag: false, clicks: true)))
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(gesture(1, 200), .drag)
        XCTAssertNil(gesture(1, 200, dragged: true), "a file was dragged")
        XCTAssertEqual(asked, 2)
    }

    func testTextActionsSettingsAreReadAgainOnlyWhenTheyChanged() throws {
        let suite = "AOM92TextActions-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = TextActionsPreferences(defaults: defaults)
        var told = 0
        let watch = preferences.$settings.dropFirst().sink { _ in told += 1 }
        defer { watch.cancel() }
        preferences.settings.isOn.toggle()
        let saved = preferences.settings
        preferences.reload()
        XCTAssertEqual(told, 1)
        XCTAssertEqual(TextActionsPreferences(defaults: defaults).settings, saved)
        defaults.removeObject(forKey: TextActionsSettings.defaultsKey)
        preferences.reload()
        XCTAssertEqual(preferences.settings, TextActionsSettings(), "Reset Preferences")
    }

    /// 14-19: a limit is looked at, not the whole text.
    func testATextIsCountedNoFurtherThanItsLimit() {
        XCTAssertFalse("".isLonger(than: 0))
        XCTAssertTrue("a".isLonger(than: 0))
        XCTAssertFalse("four".isLonger(than: 4))
        XCTAssertTrue("four".isLonger(than: 3))
        XCTAssertFalse("👩‍👩‍👧".isLonger(than: 1), "one character")
        XCTAssertFalse("four".isLonger(than: .max))
    }
}
