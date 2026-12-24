import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.3.1: what a full read of the shared services and controls put right.
@MainActor
final class AOM931Read05Tests: XCTestCase {
    /// Settings names the automations that share a key, by those that are on now.
    func testOnlyAutomationsThatAreOnHaveAKey() {
        let shortcut = KeyboardShortcut(keyCode: 9, modifiers: [.command, .shift])
        let on = Trigger(name: "Paste", input: .keyboardShortcut(shortcut))
        var off = Trigger(name: "Old", input: .keyboardShortcut(shortcut))
        off.isEnabled = false
        let other = Trigger(name: "Displays", input: .systemEvent(.displayChanged))
        XCTAssertEqual(AOMKey.automationKeys([on, off, other]), [.init(name: "Automation: Paste", shortcut: shortcut)])
        XCTAssertEqual(AOMKey.automationKeys([]), [])
    }

    /// Undo in a toast takes back what the toast is about, also after something else was done.
    func testAToastsUndoTakesBackItsOwnChangeOnce() {
        let manager = UndoManager(), toast = AOMToastModel()
        manager.groupsByEvent = false
        var there = true, typed = false
        manager.beginUndoGrouping()
        AOMDelete.now("Delete Menu", said: "Deleted “A”", undoManager: manager, toast: toast,
                      perform: { there = false }, revert: { there = true })
        manager.endUndoGrouping()
        manager.beginUndoGrouping()
        AOMUndo.perform("Typing", undoManager: manager, perform: { typed = true }, revert: { typed = false })
        manager.endUndoGrouping()
        toast.action?()
        XCTAssertTrue(there)
        XCTAssertTrue(typed, "What was done since stays.")
        there = false
        toast.action?()
        XCTAssertFalse(there, "Taken back once.")
        manager.undo()
        XCTAssertFalse(typed)
        XCTAssertFalse(there, "Its own step is gone from the Edit menu.")
    }

    func testAToastsUndoAfterTheMenusDoesNothing() {
        let manager = UndoManager(), toast = AOMToastModel()
        manager.groupsByEvent = false
        var count = 0
        manager.beginUndoGrouping()
        AOMDelete.now("Delete Menu", said: "Deleted “A”", undoManager: manager, toast: toast,
                      perform: { count -= 1 }, revert: { count += 1 })
        manager.endUndoGrouping()
        manager.undo()
        XCTAssertEqual(count, 0)
        toast.action?()
        XCTAssertEqual(count, 0)
        manager.redo()
        XCTAssertEqual(count, -1)
    }

    /// A window's undo manager held itself by each change, with all that the change kept.
    func testTheChangesOfAClosedWindowAreLetGo() {
        final class Clip {}
        weak var manager: UndoManager?
        weak var held: Clip?
        autoreleasepool {
            let made = UndoManager(), clip = Clip()
            made.groupsByEvent = false
            made.beginUndoGrouping()
            AOMUndo.perform("Delete Clip", undoManager: made, perform: {}, revert: { withExtendedLifetime(clip) {} })
            made.endUndoGrouping()
            manager = made
            held = clip
        }
        XCTAssertNil(manager)
        XCTAssertNil(held)
    }

    /// What was typed becomes tokens; what can't be one stays to be put right.
    func testTypedWordsBecomeTokensAndRefusedOnesStay() {
        let noSlash: (String) -> String? = { $0.contains("/") ? nil : $0.lowercased() }
        XCTAssertEqual(AOMTokenField.taking("PDF", into: ["zip"], normalize: noSlash).tokens, ["zip", "pdf"])
        let mixed = AOMTokenField.taking(" png, a/b ,, zip,c/d", into: ["zip"], normalize: noSlash)
        XCTAssertEqual(mixed.tokens, ["zip", "png"])
        XCTAssertEqual(mixed.left, "a/b c/d")
        let there = AOMTokenField.taking("zip", into: ["zip"], normalize: nil)
        XCTAssertEqual(there.tokens, ["zip"])
        XCTAssertEqual(there.left, "", "It is in the list already.")
        XCTAssertEqual(AOMTokenField.taking("  ", into: ["zip"], normalize: nil).left, "")
    }

    /// Return takes the row that is marked, and only that.
    func testReturnInTheAppListTakesTheMarkedRow() {
        typealias List = AOMAppCatalog
        let rows = [List.noApp, "b.arc", "b.notes"]
        XCTAssertNil(List.marked(nil, in: rows, query: " "), "Nothing was chosen yet.")
        XCTAssertEqual(List.marked(nil, in: ["b.notes", "b.arc"], query: "n"), "b.notes")
        XCTAssertEqual(List.marked("b.arc", in: rows, query: ""), "b.arc")
        XCTAssertEqual(List.marked("b.gone", in: ["b.notes"], query: "n"), "b.notes", "The marked one is no longer listed.")
        XCTAssertNil(List.marked(nil, in: [], query: "zzz"))

        XCTAssertEqual(List.next(nil, in: rows, by: 1), List.noApp, "“App in Front” is a row too.")
        XCTAssertEqual(List.next(nil, in: rows, by: -1), "b.notes")
        XCTAssertEqual(List.next("b.arc", in: rows, by: 1), "b.notes")
        XCTAssertEqual(List.next("b.notes", in: rows, by: 1), "b.notes")
        XCTAssertEqual(List.next(List.noApp, in: rows, by: -1), List.noApp)
        XCTAssertNil(List.next(nil, in: [], by: 1))
    }

    /// The mirror never waits for a camera that isn't there any more.
    func testTheMirrorFallsBackToACameraThatIsThere() {
        XCTAssertEqual(AOMMirror.camera(chosen: "b", usual: "a", among: ["a", "b"]), "b")
        XCTAssertEqual(AOMMirror.camera(chosen: "gone", usual: "a", among: ["c", "a"]), "a")
        XCTAssertEqual(AOMMirror.camera(chosen: nil, usual: "virtual", among: ["c", "a"]), "c")
        XCTAssertNil(AOMMirror.camera(chosen: "b", usual: "a", among: []))
    }

    /// A link whose target is gone is still in the way of a file.
    func testANameHeldByABrokenLinkIsTaken() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read05-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = folder.appendingPathComponent("Report.pdf")
        XCTAssertEqual(AOMPathPolicy.uniqueURL(name).lastPathComponent, "Report.pdf")
        try FileManager.default.createSymbolicLink(at: name, withDestinationURL: folder.appendingPathComponent("Gone.pdf"))
        XCTAssertEqual(AOMPathPolicy.uniqueURL(name).lastPathComponent, "Report 2.pdf")
    }
}
