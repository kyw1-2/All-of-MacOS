import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.3 (U7): apps are picked from a list, and a step's fields offer what the
/// steps before it found.
final class AOM93PickerTests: XCTestCase {
    private typealias App = AOMAppCatalog.Choice

    func testOpenAppsComeFirstAndEachAppOnce() {
        let open = [App(bundleID: "b.notes", name: "Notes", isOpen: true), App(bundleID: "b.arc", name: "Arc", isOpen: true)]
        let installed = [App(bundleID: "B.Notes", name: "Notes"), App(bundleID: "b.zoom", name: "Zoom"), App(bundleID: "b.figma", name: "Figma")]
        XCTAssertEqual(AOMAppCatalog.merged(open: open, installed: installed).map(\.name), ["Arc", "Notes", "Figma", "Zoom"])
        XCTAssertEqual(AOMAppCatalog.merged(open: open, installed: installed, without: ["b.ARC", "b.zoom"]).map(\.name), ["Notes", "Figma"])
        XCTAssertEqual(AOMAppCatalog.matching(installed, " fig ").map(\.name), ["Figma"])
        XCTAssertEqual(AOMAppCatalog.matching(installed, " ").count, 3)
    }

    func testChosenAppsAreCountedAndNotTakenTwice() {
        XCTAssertEqual(AOMAppsField.adding(["b.One", "B.TWO", "b.two"], to: ["b.one"]), ["b.one", "B.TWO"])
        XCTAssertEqual(AOMAppsField.adding(["B.Two"], to: [], normalize: { $0.lowercased() }), ["b.two"])
        XCTAssertEqual(AOMAppsField.line(0, empty: "No apps excluded."), "No apps excluded.")
        XCTAssertEqual(AOMAppsField.line(1, empty: ""), "Applies to 1 app")
        XCTAssertEqual(AOMAppsField.line(4, empty: ""), "Applies to 4 apps")
        XCTAssertFalse(AOMAppCatalog.isMissing("Safari"), "A name from before 9.3 can't be looked up.")
        XCTAssertTrue(AOMAppCatalog.isMissing("com.example.not-on-this-mac"))
        XCTAssertFalse(AOMAppCatalog.isMissing("com.apple.finder"))
    }

    /// Nobody has to type an identifier.
    func testNoFieldAsksForABundleID() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        let field = try NSRegularExpression(pattern: #"(TextField|placeholder:|prompt:)[^\n]*bundle (ID|identifier)"#, options: .caseInsensitive)
        for file in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertEqual(field.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)), 0, file.lastPathComponent)
        }
    }

    private func step(_ type: ActionType, _ change: (inout ActionParameters) -> Void = { _ in }) -> TriggerAction {
        var action = TriggerAction(actionType: type)
        change(&action.parameters)
        return action
    }

    func testAStepIsOfferedWhatTheStepsBeforeItSet() throws {
        let ask = step(.askForInput) { $0.variableName = "answer" }
        let script = step(.runAppleScript) { $0.scriptResultVariable = "out" }
        let inside = step(.showHUD)
        let branch = step(.ifElse) { $0.variableName = "answer"; $0.children = [script, inside] }
        let after = step(.setVariable) { $0.variableName = "answer" }
        let last = step(.showHUD)
        let steps = [ask, branch, after, last]
        XCTAssertEqual(WorkflowValues.before(ask.id, in: steps), [])
        XCTAssertEqual(WorkflowValues.before(inside.id, in: steps).map(\.name), ["out_timedOut", "out_exitCode", "out", "answer"])
        let values = WorkflowValues.before(last.id, in: steps, saved: ["answer", "city"])
        XCTAssertEqual(values.first, .init(name: "answer", from: "Step 5 · \(ActionType.setVariable.rawValue)"), "The one that set it last.")
        XCTAssertEqual(values.last, .init(name: "city", from: "Saved variable"))
        XCTAssertEqual(values.filter { $0.name == "answer" }.count, 1)
        XCTAssertEqual(values.first?.token, "{{var:answer}}")
    }

    func testAValueNothingSetsAnyMoreIsNamed() {
        let values = [WorkflowValues.Value(name: "a", from: "")]
        XCTAssertEqual(WorkflowValues.missing(in: "{{var:a}} {{var:b}} {{var:b}} {{date}}", values: values), ["b"])
        XCTAssertEqual(WorkflowValues.missing(in: "plain", values: values), [])
    }

    func testASlashAsksForTheListOnlyWhereAWordBegins() {
        XCTAssertTrue(WorkflowValues.asksForList("", "/"))
        XCTAssertTrue(WorkflowValues.asksForList("Hello ", "Hello /"))
        XCTAssertFalse(WorkflowValues.asksForList("https:", "https:/"))
        XCTAssertFalse(WorkflowValues.asksForList("a", "/a"))
        XCTAssertFalse(WorkflowValues.asksForList("a /", "a "))
    }
}
