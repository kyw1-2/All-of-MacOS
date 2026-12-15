import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherActionContextTests: XCTestCase {
    private typealias Palette = QuickCommandPalette
    private typealias Plan = LauncherActionPanel
    private typealias Action = Palette.PaletteAction
    private typealias Choice = Palette.QuickChoice
    private typealias Key = PaletteResultsCache.Key

    private let source = Key(query: "report", refresh: 4, generation: 7, scope: .files)

    private func item(_ secondary: [Action], id: String = "files.latestDownload",
                      title: String = "Latest Download", disabled: Bool = false) -> Palette.PaletteItem {
        Palette.PaletteItem(id: id, title: title, subtitle: "Report.pages", icon: "doc", section: .recentFiles,
                            primary: Action(title: "Open") { XCTFail("Do not execute the row") },
                            secondaries: secondary, isDimmed: disabled)
    }

    func testSecondaryIsOptInAndNeverPromotesADifferentKeyOrDestructiveAction() {
        let reveal = Action(title: "Show in Finder", quickRole: .reveal) { XCTFail("Presentation only") }
        let unmarked = Action(title: "Show in Finder") { XCTFail("Not an eligible implementation") }
        let danger = Action(title: "Quit", isDestructive: true, quickRole: .reveal) { XCTFail("Forbidden") }
        let edit = Action(title: "Edit", inlineEditor: .alias, quickRole: .copy) { XCTFail("Forbidden") }
        XCTAssertEqual(Choice(item([reveal]), source: source)?.role, .reveal)
        XCTAssertNil(Choice(item([unmarked, reveal]), source: source))
        XCTAssertNil(Choice(item([danger]), source: source))
        XCTAssertNil(Choice(item([edit]), source: source))
        XCTAssertNil(Choice(item([reveal], disabled: true), source: source))
        XCTAssertNil(Choice(item([reveal]), source: nil))
        XCTAssertNil(Choice(item([reveal]), source: Key(query: "report", refresh: 4, generation: 7, route: "confirm")))
    }

    func testQuickButtonValidatesCurrentResultAndFetchesOnlyTheLiveCallback() throws {
        let old = Action(title: "Show in Finder", quickRole: .reveal) { XCTFail("Stale callback") }
        var invoked = 0
        let current = Action(title: "Show in Finder", quickRole: .reveal) { invoked += 1 }
        let choice = try XCTUnwrap(Choice(item([old]), source: source))
        for key in [
            Key(query: "reports", refresh: 4, generation: 7, scope: .files),
            Key(query: "report", refresh: 5, generation: 7, scope: .files),
            Key(query: "report", refresh: 4, generation: 8, scope: .files),
            Key(query: "report", refresh: 4, generation: 7, scope: .all)
        ] {
            XCTAssertNil(choice.resolve(item([current]), source: key))
        }
        XCTAssertNil(choice.resolve(item([current], id: "files.other"), source: source))
        XCTAssertNil(choice.resolve(item([current], title: "Different"), source: source))
        XCTAssertNil(choice.resolve(item([current], disabled: true), source: source))
        XCTAssertNil(choice.resolve(item([]), source: source))
        XCTAssertNil(choice.resolve(item([Action(title: old.title, quickRole: .copy) {}]), source: source))
        XCTAssertEqual(invoked, 0)
        let live = try XCTUnwrap(choice.resolve(item([current]), source: source))
        live.run()
        XCTAssertEqual(invoked, 1)
    }

    func testActionHeaderKeepsAVisibleTargetEvenWhenTheActionsReplaceTheList() {
        for width: CGFloat in [360, 420, 599] {
            let editor = Plan.fieldWidth(in: width)
            XCTAssertGreaterThanOrEqual(editor, 192)
            XCTAssertGreaterThanOrEqual(width - editor, 150)
        }
        for width: CGFloat in [600, 640, 760, 920] {
            XCTAssertEqual(Plan.fieldWidth(in: width), Palette.Inspector.actions.width(in: width))
        }
    }

    func testOneActionListingSuppliesTheHeaderRowsAndReturnWithoutReindexing() {
        let actions = [Action(title: "Open") {}, Action(title: "Show in Finder") {}, Action(title: "Copy Path") {}]
        let listing = Plan.Listing(actions, query: "copy")
        XCTAssertEqual(listing.rows.map(\.index), [2])
        XCTAssertFalse(listing.contains(0))
        XCTAssertTrue(listing.contains(2))
        XCTAssertEqual(listing.actions[2].title, "Copy Path")
        XCTAssertTrue(Plan.Listing(actions, query: "missing").rows.isEmpty)
    }

    func testEscapeUnwindsOneEditorFilterOrPanelAndLeavesCompositionAlone() {
        for editor: Plan.Editor? in [.alias, .hotkey, nil] {
            XCTAssertNil(Plan.escape(editor: editor, query: "필터", composing: true))
        }
        XCTAssertEqual(Plan.escape(editor: .alias, query: "set", composing: false), .finishEditor)
        XCTAssertEqual(Plan.escape(editor: .hotkey, query: "", composing: false), .finishEditor)
        XCTAssertEqual(Plan.escape(editor: nil, query: "set", composing: false), .clearFilter)
        XCTAssertEqual(Plan.escape(editor: nil, query: "", composing: false), .returnToResults)
    }
}
