import XCTest
@testable import AOMCore

/// 9.3 (U2, U3): one rule for choosing in every list and gallery.
final class AOM93ListSelectionTests: XCTestCase {
    private typealias Selection = AOMListSelection<String>
    private let order = ["a", "b", "c", "d", "e"]

    // MARK: Pointer

    func testCommandClickAddsAndTakesAwayAndTheKeysStayOnAChosenOne() {
        var selection = Selection("a")
        selection.click("c", command: true, in: order)
        XCTAssertEqual(selection, Selection(["a", "c"], cursor: "c"))
        selection.click("c", command: true, in: order)
        XCTAssertEqual(selection, Selection("a"))
        selection.click("a", command: true, in: order)
        XCTAssertEqual(selection, Selection())
    }

    func testShiftClickTakesTheRunInEitherDirectionFromWhereItBegan() {
        var selection = Selection("c")
        selection.click("a", shift: true, in: order)
        XCTAssertEqual(selection.ids(in: order), ["a", "b", "c"])
        XCTAssertEqual(selection.cursor, "a")
        selection.click("e", shift: true, in: order)
        XCTAssertEqual(selection.ids(in: order), ["c", "d", "e"], "from the same start, not from the last click")
        selection.click("b", in: order)
        XCTAssertEqual(selection, Selection("b"), "a plain click takes only that one")
        selection.click("a", command: true, in: order)
        selection.click("c", command: true, shift: true, in: order)
        XCTAssertEqual(selection.ids(in: order), ["a", "b", "c"], "⌘⇧ adds the run")
    }

    func testShiftClickWithNothingChosenIsAPlainClick() {
        var selection = Selection()
        selection.click("c", shift: true, in: order)
        XCTAssertEqual(selection, Selection("c"))
    }

    // MARK: Keys

    func testArrowsMoveAndShiftArrowsTakeOrGiveBack() {
        var selection = Selection("b")
        selection.move(to: "c", in: order)
        XCTAssertEqual(selection, Selection("c"))
        selection.move(to: "d", extending: true, in: order)
        selection.move(to: "e", extending: true, in: order)
        XCTAssertEqual(selection.ids(in: order), ["c", "d", "e"])
        selection.move(to: "d", extending: true, in: order)
        XCTAssertEqual(selection.ids(in: order), ["c", "d"])
        XCTAssertEqual(selection.cursor, "d")
    }

    func testSpaceStartsPickingAndThenArrowsOnlyGoThere() {
        var selection = Selection("b")
        selection.pick(in: order)
        XCTAssertTrue(selection.isPicking)
        XCTAssertEqual(selection.ids(in: order), ["b"], "the first Space keeps what was chosen")
        selection.move(to: "d", in: order)
        XCTAssertEqual(selection.ids(in: order), ["b"])
        XCTAssertEqual(selection.cursor, "d")
        selection.pick(in: order)
        XCTAssertEqual(selection.ids(in: order), ["b", "d"])
        selection.pick(in: order)
        XCTAssertEqual(selection.ids(in: order), ["b"])
        selection.click("e", in: order)
        XCTAssertEqual(selection.ids(in: order), ["b", "e"], "a click takes or leaves too")
        selection.click("e", in: order)
        XCTAssertEqual(selection.ids(in: order), ["b"])
        XCTAssertEqual(selection.cursor, "e")
        XCTAssertTrue(selection.end())
        XCTAssertEqual(selection, Selection())
        XCTAssertFalse(selection.end(), "Esc is for something else now")
    }

    func testShiftSpaceTakesEverythingUpToTheKeys() {
        var selection = Selection("b")
        selection.pick(in: order)
        selection.move(to: "e", in: order)
        selection.pick(extending: true, in: order)
        XCTAssertEqual(selection.ids(in: order), ["b", "c", "d", "e"])
        XCTAssertTrue(selection.isPicking)
    }

    func testSpaceWithNothingChosenBeginsWithTheFirst() {
        var selection = Selection()
        selection.pick(in: order)
        XCTAssertEqual(selection.ids(in: order), ["a"])
        var nothing = Selection()
        nothing.pick(in: [])
        XCTAssertEqual(nothing, Selection())
    }

    func testPickingCanStartFromAMenuWithNoneOrWithOneMore() {
        var selection = Selection()
        selection.startPicking()
        XCTAssertTrue(selection.isPicking)
        XCTAssertTrue(selection.chosen.isEmpty)
        selection.startPicking(with: "c")
        XCTAssertEqual(selection.ids(in: order), ["c"])
        XCTAssertEqual(selection.cursor, "c")
        // Going on where nothing is chosen any more doesn't end it.
        selection.pick(in: order)
        XCTAssertTrue(selection.chosen.isEmpty)
        XCTAssertTrue(selection.isPicking)
    }

    func testAllAndAGroup() {
        var selection = Selection("c")
        selection.chooseAll(in: order)
        XCTAssertEqual(selection, Selection(Set(order), cursor: "c"))
        selection.toggleGroup(["a", "b"], in: order)
        XCTAssertEqual(selection.ids(in: order), ["c", "d", "e"], "the other groups stay")
        selection.toggleGroup(["a", "b"], in: order)
        XCTAssertEqual(selection.chosen, Set(order))
        selection = Selection("a")
        selection.toggleGroup(["a", "b"], in: order)
        XCTAssertEqual(selection.ids(in: order), ["a", "b"], "half a group is filled up first")
    }

    // MARK: The list changed

    func testWhatIsNotListedIsNotChosen() {
        var selection = Selection(["a", "b", "c"], cursor: "a")
        selection.reconcile(with: ["d", "c", "b"])
        XCTAssertEqual(selection, Selection(["b", "c"], cursor: "c"), "the keys go on at the first one that is still chosen")
        selection.reconcile(with: ["d", "e"])
        XCTAssertEqual(selection, Selection())
        selection.reconcile(with: ["d", "e"], keepsOne: true)
        XCTAssertEqual(selection, Selection("d"), "a page that always shows one")
        // Widening the search again brings nothing back.
        selection = Selection("a")
        selection.reconcile(with: ["b"])
        selection.reconcile(with: order)
        XCTAssertEqual(selection, Selection())
    }

    func testPickingGoesOnThroughASearchAndEndsWithTheList() {
        var selection = Selection("b")
        selection.pick(in: order)
        selection.reconcile(with: ["a", "c"])
        XCTAssertTrue(selection.isPicking)
        XCTAssertTrue(selection.chosen.isEmpty)
        selection.reconcile(with: [])
        XCTAssertFalse(selection.isPicking)
    }

    func testRemovingNeverAddsAnotherOneToWhatIsChosen() {
        func after(_ ids: Set<String>, from selection: Selection, in order: [String]) -> Selection {
            var selection = selection
            selection.remove(ids, from: order)
            return selection
        }
        XCTAssertEqual(after(["a"], from: Selection(["a", "c", "d"], cursor: "a"), in: order), Selection(["c", "d"], cursor: "c"))
        XCTAssertEqual(after(["c"], from: Selection(["a", "c", "d"], cursor: "a"), in: order), Selection(["a", "d"], cursor: "a"))
        XCTAssertEqual(after(["b"], from: Selection("b"), in: order), Selection("c"), "the row that takes its place")
        XCTAssertEqual(after(["e"], from: Selection("e"), in: order), Selection("d"))
        XCTAssertEqual(after(["b", "c"], from: Selection(["b", "c"], cursor: "b"), in: order), Selection("d"))
        XCTAssertEqual(after(["a"], from: Selection("a"), in: ["a"]), Selection())
        XCTAssertEqual(after(["d"], from: Selection("a"), in: order), Selection("a"), "one that wasn't chosen")
    }

    func testARangeGoesOnFromTheRowThatTookThePlace() {
        var selection = Selection("b")
        selection.remove(["b"], from: order)
        selection.move(to: "d", extending: true, in: ["a", "c", "d", "e"])
        XCTAssertEqual(selection.chosen, ["c", "d"])
    }

    // MARK: A native list

    func testTheKeysAreWhereANativeListGrew() {
        let order = Array(1...9)
        var selection = AOMListSelection(4)
        selection.adopt([4, 5], in: order)
        XCTAssertEqual(selection.cursor, 5, "⇧↓")
        selection.adopt([4, 5, 6], in: order)
        XCTAssertEqual(selection.cursor, 6)
        selection.adopt([4, 5], in: order)
        XCTAssertEqual(selection.cursor, 5, "⇧↑ goes back to the nearest")
        selection.adopt([3, 4], in: order)
        XCTAssertEqual(selection.cursor, 3)
        selection.adopt([8], in: order)
        XCTAssertEqual(selection, AOMListSelection(8), "a click")
        selection.adopt([2, 8], in: order)
        XCTAssertEqual(selection.cursor, 2, "⌘-click")
        selection.adopt(Set(order), in: order)
        XCTAssertEqual(selection.chosen, Set(order), "Select All")
        selection.adopt([], in: order)
        XCTAssertEqual(selection, AOMListSelection())
    }
}
