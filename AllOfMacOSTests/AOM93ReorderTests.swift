import AOMCore
import AppKit
import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 9.3 (U3): one way to change an order, one way to sort.
@MainActor
final class AOM93ReorderTests: XCTestCase {
    // Four rows of 20 with 4 between them: they begin at 0, 24, 48 and 72.
    private func plan(_ from: Int, heights: [CGFloat] = [20, 20, 20, 20]) throws -> AOMReorderPlan {
        try XCTUnwrap(AOMReorderPlan(from: from, heights: heights, spacing: 4))
    }

    func testARowTakesThePlaceOfThoseItHasPassed() throws {
        let first = try plan(0)
        XCTAssertEqual(first.target(0), 0)
        XCTAssertEqual(first.target(13), 0, "Its edge is above the middle of the next one.")
        XCTAssertEqual(first.target(15), 1)
        XCTAssertEqual(first.target(400), 3)
        XCTAssertEqual(first.target(-50), 0)
        let last = try plan(3)
        XCTAssertEqual(last.target(-13), 3)
        XCTAssertEqual(last.target(-15), 2)
        XCTAssertEqual(last.target(-400), 0)
    }

    func testTheOthersMakeRoom() throws {
        let plan = try plan(1)
        XCTAssertEqual((0..<4).map { plan.shift($0, offset: 30) }, [0, 30, -24, 0])
        XCTAssertEqual((0..<4).map { plan.shift($0, offset: -20) }, [24, -20, 0, 0])
        XCTAssertEqual(plan.clamped(-100), -24, "It stays in its list.")
        XCTAssertEqual(plan.clamped(100), 48)
    }

    func testRowsNeedNotBeOfOneHeight() throws {
        let plan = try plan(0, heights: [20, 80, 20])
        XCTAssertEqual(plan.target(40), 0)
        XCTAssertEqual(plan.target(46), 1)
        XCTAssertEqual(plan.clamped(500), 108)
        XCTAssertNil(AOMReorderPlan(from: 3, heights: [20, 20, 20]))
    }

    func testMovedPutsItWhereItWasDropped() {
        XCTAssertEqual(AOMReorderPlan.moved(["a", "b", "c", "d"], from: 0, to: 2), ["b", "c", "a", "d"])
        XCTAssertEqual(AOMReorderPlan.moved(["a", "b", "c", "d"], from: 3, to: 0), ["d", "a", "b", "c"])
        XCTAssertEqual(AOMReorderPlan.moved(["a", "b"], from: 1, to: 2), ["a", "b"])
    }

    func testALayerGoesSeveralPlacesInOneStep() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var document = AnnotationDocument(baseImage: try XCTUnwrap(context.makeImage()))
        for x in 0..<4 {
            document.add(AnnotationObject(kind: .rectangle, rect: CGRect(x: CGFloat(x) * 10, y: 0, width: 8, height: 8)))
        }
        let before = document.objects.map(\.id)
        document.reorder(before[0], offset: 3)
        XCTAssertEqual(document.objects.map(\.id), [before[1], before[2], before[3], before[0]])
        document.undo()
        XCTAssertEqual(document.objects.map(\.id), before)
        document.reorder(before[0], offset: -1)
        XCTAssertEqual(document.objects.map(\.id), before)
    }

    func testTheMenuMovesARowWithoutAPointer() {
        var moves: [[Int]] = []
        func handle(_ index: Int, of count: Int) -> AOMReorderHandle {
            AOMReorderHandle(name: "Row", index: index, count: count, move: { moves.append([$0, $1]) }, held: { _ in }, drop: { _ in })
        }
        XCTAssertEqual(handle(0, of: 3).actions.map(\.isEnabled), [false, true])
        XCTAssertEqual(handle(2, of: 3).actions.map(\.isEnabled), [true, false])
        handle(1, of: 3).actions.forEach { $0.run() }
        XCTAssertEqual(moves, [[1, 0], [1, 2]])
        XCTAssertTrue(handle(0, of: 1).actions.isEmpty)
        XCTAssertEqual(handle(0, of: 1).actions(remove: "Remove") {}.map(\.title), ["Remove"])
        XCTAssertEqual(handle(1, of: 3).actions(remove: "Remove") {}.map(\.title), ["Move Up", "Move Down", "Remove"])
    }

    /// The buttons are gone, so the drag has to be there.
    func testNoListHasArrowsOfItsOwn() throws {
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS/Views")
        for path in ["Capture/TextCaptureSettingsView", "Workspace/WorkspaceCustomization", "Recording/RecordingExportEditor", "Clipboard/PasteRecipeStudio",
                     "Launcher/LauncherFavoritesRow", "FolderRules/FolderRulesRuleEditor", "Annotation/AnnotationEditor+Properties",
                     "MenuBar/MenuBarScenesSheet", "MenuBar/MenuBarSettingsPanes"] {
            let text = try String(contentsOf: views.appendingPathComponent(path + ".swift"), encoding: .utf8)
            XCTAssertTrue(text.contains("AOMReorderStack("), path)
            XCTAssertFalse(text.contains("swapAt("), path)
        }
    }

    // MARK: Sorting

    func testAThirdPressGivesTheOwnOrderBack() {
        var sort = AOMColumnSort<AOMFileColumn>()
        sort.press(.size)
        XCTAssertEqual(sort.column, .size)
        XCTAssertFalse(sort.isDescending)
        sort.press(.size)
        XCTAssertTrue(sort.isDescending)
        sort.press(.name)
        XCTAssertEqual(sort.column, .name)
        XCTAssertFalse(sort.isDescending)
        sort.press(.name)
        sort.press(.name)
        XCTAssertNil(sort.column)
    }

    func testFoldersStayInFront() {
        typealias Row = AOMFileColumn.Facts
        let rows = [Row(name: "b", isFolder: true, size: 0, modified: nil),
                    Row(name: "a", isFolder: true, size: 0, modified: Date(timeIntervalSince1970: 5)),
                    Row(name: "img10", isFolder: false, size: 5, modified: nil),
                    Row(name: "img2", isFolder: false, size: 9, modified: Date(timeIntervalSince1970: 9)),
                    Row(name: "c", isFolder: false, size: 5, modified: Date(timeIntervalSince1970: 1))]
        func names(_ presses: AOMFileColumn...) -> [String] {
            var sort = AOMColumnSort<AOMFileColumn>()
            presses.forEach { sort.press($0) }
            return AOMFileColumn.sorted(rows, by: sort) { $0 }.map(\.name)
        }
        XCTAssertEqual(names(), ["b", "a", "img10", "img2", "c"])
        XCTAssertEqual(names(.name), ["a", "b", "c", "img2", "img10"])
        XCTAssertEqual(names(.size, .size), ["b", "a", "img2", "img10", "c"], "Equal ones keep their order.")
        XCTAssertEqual(names(.modified), ["b", "a", "img10", "c", "img2"])
    }

    func testATableGoesBackToItsOwnOrderToo() {
        typealias Order = KeyPathComparator<FolderCompare.Item>
        let up = Order(\.path), down = Order(\.path, order: .reverse), other = Order(\.leftSize)
        XCTAssertEqual(AOMTableOrder.next(after: [], asked: [up]), [up])
        XCTAssertEqual(AOMTableOrder.next(after: [up], asked: [down]), [down])
        XCTAssertEqual(AOMTableOrder.next(after: [down], asked: [up]), [])
        XCTAssertEqual(AOMTableOrder.next(after: [down], asked: [other, down]), [other])
    }

    func testConnectionsSortByWhatIsShown() {
        func row(_ name: String, _ pid: Int) -> ConnectionMap.ProcessRow { .init(name: name, pid: pid, connections: []) }
        var sort = AOMColumnSort<ConnectionsView.Column>()
        let rows = [row("b", 3), row("a", 9), row("c", 1)]
        XCTAssertEqual(ConnectionsView.sorted(rows, by: sort).map(\.pid), [3, 9, 1])
        sort.press(.app)
        XCTAssertEqual(ConnectionsView.sorted(rows, by: sort).map(\.pid), [9, 3, 1])
        sort.press(.id)
        XCTAssertEqual(ConnectionsView.sorted(rows, by: sort).map(\.pid), [1, 3, 9])
    }

    func testReorderedRowsAreDrawn() {
        struct Row: Identifiable { let id: String }
        let host = NSHostingView(rootView: AOMReorderStack(items: ["One", "Two", "Three"].map(Row.init), spacing: 4,
                                                           name: { $0.id }, move: { _, _ in }) { row, _, handle in
            HStack { handle; Text(row.id) }.frame(height: 30)
        })
        XCTAssertEqual(host.fittingSize.height, 98, accuracy: 1)
    }
}
