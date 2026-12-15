import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherWorkbenchTests: XCTestCase {
    private typealias Palette = QuickCommandPalette
    private typealias Item = Palette.PaletteItem
    private typealias Action = Palette.PaletteAction
    private typealias Target = Palette.ActionTarget

    private func make(_ id: String, title: String = "Notes") -> Item {
        Item(id: id, title: title, subtitle: "Notes.app", icon: "app", section: .applications,
             primary: Action(title: "Open") { XCTFail("Presenting a choice must not run it") },
             secondaries: [
                Action(title: "Reveal") { XCTFail("No side effects") },
                Action(title: "Force Quit…", effect: .stay, isDestructive: true) { XCTFail("No side effects") }
             ])
    }

    func testInlineActionsTakeThePreviewSlotButNeverLeaveANarrowList() {
        typealias Panel = Palette.Inspector
        XCTAssertEqual(Panel.resolve(actions: false, details: false), .none)
        XCTAssertEqual(Panel.resolve(actions: false, details: true), .details)
        XCTAssertEqual(Panel.resolve(actions: true, details: true), .actions)
        XCTAssertEqual(Panel.resolve(actions: true, details: false), .actions)
        for width in [360, 420, 599] {
            XCTAssertEqual(Panel.actions.width(in: CGFloat(width)), CGFloat(width))
            XCTAssertEqual(Panel.details.width(in: CGFloat(width)), 0)
        }
        for width in [600, 680, 760] {
            XCTAssertGreaterThanOrEqual(CGFloat(width) - Panel.actions.width(in: CGFloat(width)) - 1, 300)
            XCTAssertGreaterThanOrEqual(CGFloat(width) - Panel.details.width(in: CGFloat(width)) - 1, 250)
            XCTAssertEqual(Panel.none.width(in: CGFloat(width)), 0)
        }
    }

    func testFooterFollowsTheChosenActionWithoutArmingDestructiveShiftReturn() {
        let item = make("app.notes")
        let list = item.actions
        let target = Target(item: item, actions: list)
        XCTAssertNil(item.shiftReturnAction)
        XCTAssertEqual(Palette.footerAction(for: item, presented: nil, index: 2, actions: [])?.title, "Open")
        for index in list.indices {
            let current = Palette.footerAction(for: item, presented: target, index: index, actions: list)
            XCTAssertEqual(current?.title, list[index].title)
            XCTAssertEqual(current?.isDestructive, list[index].isDestructive)
        }
        for index in [-1, list.count] {
            XCTAssertNil(Palette.footerAction(for: item, presented: target, index: index, actions: list))
        }
    }

    func testNoFallbackWhenTheSelectionOrAnActionChangesUnderTheInspector() {
        let item = make("app.notes")
        let list = item.actions
        let target = Target(item: item, actions: list)
        func rejected(_ current: Item?, _ actions: [Action]) {
            XCTAssertNil(Palette.footerAction(for: current, presented: target, index: 1, actions: actions))
        }
        rejected(nil, list)
        rejected(make("app.other"), list)
        rejected(make(item.id, title: "Other window"), list)
        var unavailable = item
        unavailable.isDimmed = true
        rejected(unavailable, list)
        XCTAssertNil(Palette.footerAction(for: unavailable, presented: nil, index: 0, actions: []))
        rejected(item, [list[0], list[2], list[1]])
        rejected(item, Array(list.dropLast()))
        rejected(item, [list[0], Action(title: "Reveal", effect: .push(.clipboard)) {}, list[2]])
        rejected(item, [list[0], Action(title: "Reveal", isDestructive: true) {}, list[2]])
    }

    func testListKeepsIdentityWhenRerankedAndUsesPositionForQuickRunOnly() {
        let a = make("a"), b = make("b")
        let before = Palette.IndexedResults(items: [a, b])
        let after = Palette.IndexedResults(items: [b, a])
        XCTAssertEqual(before[0].id, after[1].id)
        XCTAssertEqual(before[1].id, after[0].id)
        XCTAssertEqual(after.map(\.index), [0, 1])
        XCTAssertEqual(before.reversed().map(\.id), after.map(\.id))
        XCTAssertTrue(Palette.IndexedResults(items: []).isEmpty)
    }
}
