import AOMCore
import AppKit
import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 9.3 (U5): the same kind of thing is taken away in the same way.
@MainActor
final class AOM93DeleteTests: XCTestCase {
    func testReturnDoesNotAnswerWhatCannotComeBack() {
        let forGood = AOMDelete.alert(.forGood, "Delete “Desk”?", "It can't come back.", button: "Delete Preset")
        XCTAssertEqual(forGood.buttons.map(\.title), ["Delete Preset", "Cancel"])
        XCTAssertEqual(forGood.buttons.map(\.keyEquivalent), ["", "\u{1b}"])
        XCTAssertTrue(forGood.buttons[0].hasDestructiveAction)
        let several = AOMDelete.alert(.several, "Move 3 Items to the Trash?", "", button: "Move to Trash")
        XCTAssertEqual(several.buttons.map(\.keyEquivalent), ["\r", "\u{1b}"])
    }

    func testWhatCanComeBackDoes() {
        let undo = UndoManager(), toast = AOMToastModel()
        var there = true
        func delete() {
            AOMDelete.now("Delete Menu", said: "Deleted “A”", undoManager: undo, toast: toast,
                          perform: { there = false }, revert: { there = true })
        }
        delete()
        XCTAssertFalse(there)
        XCTAssertEqual(toast.message, "Deleted “A”")
        XCTAssertEqual(undo.undoActionName, "Delete Menu")
        toast.action?()
        XCTAssertTrue(there, "Undo in the toast")
        undo.redo()
        XCTAssertFalse(there)
        undo.undo()
        XCTAssertTrue(there, "⌘Z")
    }

    /// Code says which kind of deletion it is; it doesn't build the question.
    func testNoScreenBuildsItsOwnQuestion() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        // Three answers: recover, later, or to the Trash.
        // 9.3.1: quitting with changes that aren't saved.
        let known: Set = ["AOMDelete.swift", "ScreenRecordingService.swift", "AOMQuitQuestion.swift"]
        var own: [String] = []
        for file in files where file.pathExtension == "swift" && !known.contains(file.lastPathComponent) {
            for part in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "NSAlert()").dropFirst() {
                let lines = part.components(separatedBy: "\n").prefix(14).filter { $0.contains("addButton(withTitle: \"") || $0.contains("hasDestructiveAction") }
                if let line = lines.first(where: { $0.range(of: #"Delete|Erase|Trash|"Remove|hasDestructiveAction"#, options: .regularExpression) != nil }) {
                    own.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        // Quitting a process and taking a PDF's password off aren't deletions.
        XCTAssertEqual(own.filter { !$0.hasPrefix("FilesTools.swift") }, [])
    }

    func testAMenuARunbookAndARecipeComeBackToTheirPlace() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AOM93DeleteTests"))
        defer { defaults.removePersistentDomain(forName: "AOM93DeleteTests") }

        var library = PasteRecipeLibrary()
        let recipes = ["A", "B", "C"].map { PasteRecipe(name: $0, steps: [PasteRecipeStep(.trimWhitespace)]) }
        library.recipes = recipes
        library.setRule(bundleID: "com.example.one", appName: "One", recipeID: recipes[1].id)
        library.setRule(bundleID: "com.example.two", appName: "Two", recipeID: recipes[1].id)
        let before = library
        library.deleteRecipe(recipes[1].id)
        XCTAssertTrue(library.appRules.isEmpty)
        library.setRule(bundleID: "com.example.two", appName: "Two", recipeID: recipes[0].id)
        library.restoreRecipe(recipes[1], from: before)
        XCTAssertEqual(library.recipes.map(\.name), ["A", "B", "C"])
        XCTAssertEqual(library.appRules.map(\.recipeID), [recipes[1].id, recipes[0].id], "Two has another recipe since.")
        library.restoreRecipe(recipes[1], from: before)
        XCTAssertEqual(library.recipes.count, 3)

        let steps = [PasteRunbook.Step(label: "1", text: "a")]
        let books = ["One", "Two"].map { PasteRunbook(name: $0, note: "", steps: steps) }
        let store = PasteRunbookStore(fileURL: nil)
        store.replaceAll(books)
        store.delete(books[0].id)
        store.restore(books[0], at: 0)
        store.restore(books[0], at: 0)
        XCTAssertEqual(store.runbooks.map(\.name), ["One", "Two"])
    }

    /// Going back is no new choice: it asked again, and went back again, every 15 seconds.
    func testTheFansGoBackOnce() {
        XCTAssertEqual(FanPreset.max.goesBack(from: .quiet, waiting: nil), .quiet)
        XCTAssertNil(FanPreset.quiet.goesBack(from: .max, waiting: .quiet), "Back where they were.")
        XCTAssertEqual(FanPreset.max.goesBack(from: .quiet, waiting: .auto), .auto, "Quiet was never kept.")
        XCTAssertNil(FanPreset.auto.goesBack(from: .max, waiting: .quiet))
        XCTAssertNil(FanPreset.curve.goesBack(from: .curve, waiting: nil), "A new curve, the same setting.")
        XCTAssertEqual(FanPreset.curve.goesBack(from: .curve, waiting: .auto), .auto)
    }

    func testTheCardSaysWhatHappensWithoutAnAnswer() {
        let card = AOMKeepCard(title: "Keep This Fan Setting?", symbol: "fanblades", line: { "The fans return to Auto in \($0) s" },
                               deadline: Date().addingTimeInterval(15), keep: {}, revert: {})
        XCTAssertEqual(card.line(12), "The fans return to Auto in 12 s")
        let size = NSHostingView(rootView: card).fittingSize
        XCTAssertEqual(size.width, 380, accuracy: 1)
        XCTAssertGreaterThan(size.height, 40)
    }
}
