import XCTest
@testable import AllOfMacOS

@MainActor
final class FilesPaneInteractionTests: XCTestCase {
    func testInitialReadRetryEmptyAndPopulatedRefreshStayDistinct() {
        XCTAssertEqual(FilesPaneContent(loading: true, hasItems: false, problem: nil), .reading)
        XCTAssertEqual(FilesPaneContent(loading: false, hasItems: false, problem: "offline"), .failed("offline"))
        XCTAssertEqual(FilesPaneContent(loading: true, hasItems: false, problem: "offline"), .reading)
        XCTAssertEqual(FilesPaneContent(loading: false, hasItems: false, problem: nil), .empty)
        XCTAssertEqual(FilesPaneContent(loading: true, hasItems: true, problem: nil), .list)
        XCTAssertEqual(FilesPaneContent(loading: false, hasItems: true, problem: nil), .list)
    }

    func testTransferChecksTheWholeSelectionNotJustTheFirstItem() {
        let root = URL(fileURLWithPath: "/test-fixture", isDirectory: true)
        let file = root.appendingPathComponent("report.pdf", isDirectory: false)
        let folder = root.appendingPathComponent("Brief", isDirectory: true)
        let nested = folder.appendingPathComponent("Assets", isDirectory: true)
        let sibling = root.appendingPathComponent("Briefs", isDirectory: true)
        XCTAssertEqual(FilesDualPanePlan.firstObstacle([file], into: root), .sameFolder)
        XCTAssertEqual(FilesDualPanePlan.firstObstacle([folder], into: folder), .insideSelection)
        XCTAssertEqual(FilesDualPanePlan.firstObstacle([file, folder], into: nested), .insideSelection)
        XCTAssertEqual(FilesDualPanePlan.firstObstacle([folder, file], into: nested), .insideSelection)
        let volume = URL(fileURLWithPath: "/", isDirectory: true)
        XCTAssertEqual(FilesDualPanePlan.firstObstacle([volume], into: nested), .insideSelection)
        XCTAssertNil(FilesDualPanePlan.firstObstacle([file, folder], into: sibling))
        XCTAssertNil(FilesDualPanePlan.firstObstacle([file], into: nested))
    }

    func testReturnAndContextActionsOnlyTargetCurrentlyListedItems() async throws {
        // No folder open/save or real directory reads: the injected lister
        // supplies all the rows; this unique side has no persisted state.
        let model = FilesPaneModel(side: UUID().uuidString) { folder in
            .success(["a", "b"].map { name in
                FilesPaneModel.Item(url: folder.appendingPathComponent(name, isDirectory: false),
                                    isFolder: false, size: 0, modified: nil)
            })
        }
        let deadline = Date().addingTimeInterval(5)
        while model.loading && Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        let a = try XCTUnwrap(model.items.first)
        let b = try XCTUnwrap(model.items.last)
        XCTAssertNotEqual(a, b)
        XCTAssertNil(model.singleSelection)
        model.selection = [b.id]
        XCTAssertEqual(model.singleSelection, b)
        XCTAssertEqual(model.urls(for: a), [a.url], "a context click outside the selection targets its own item")
        model.selection = [b.id, a.id]
        XCTAssertNil(model.singleSelection, "Return is not a batch-open command")
        XCTAssertEqual(model.selectedURLs, [a.url, b.url])
        XCTAssertEqual(model.urls(for: b), [a.url, b.url])

        let stale = FilesPaneModel.Item(url: URL(fileURLWithPath: "/test-fixture/missing", isDirectory: false),
                                        isFolder: false, size: 0, modified: nil)
        model.selection = [stale.id]
        XCTAssertNil(model.singleSelection)
        XCTAssertTrue(model.selectedURLs.isEmpty)
        XCTAssertTrue(model.urls(for: stale).isEmpty)
    }

    func testTheVisibleControlsUseTheGuardedPaths() throws {
        let file = AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views/Files/FilesDualPaneView.swift")
        let view = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(view.contains("switch model.content"))
        XCTAssertTrue(view.contains("AOMEmptyState(\"No visible items\""))
        XCTAssertTrue(view.contains("Button(\"Retry\") { model.reload() }"))
        XCTAssertTrue(view.contains("FilesDualPanePlan.firstObstacle(sources, into: folder)"))
        XCTAssertTrue(view.contains("FolderRulesSafety.display(destination)"))
        XCTAssertTrue(view.contains(".disabled(issue != nil)"))
        XCTAssertTrue(view.contains("let item = model.singleSelection"))
        XCTAssertTrue(view.contains("hasMarkedText() != true"))
        XCTAssertTrue(view.contains("LazyVStack(alignment: .leading"))
    }
}
