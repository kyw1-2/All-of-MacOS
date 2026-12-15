import AOMCore
import Combine
import XCTest
@testable import AllOfMacOS

final class WorkbenchDock8Tests: XCTestCase {
    @MainActor
    func testContextAndRevisionPublishAsOneChangeAndIgnoreLateClear() {
        let store = AOMBarContexts()
        var publications = 0
        let observation = store.objectWillChange.sink { publications += 1 }
        defer { observation.cancel() }

        let first = UUID(), second = UUID()
        store.set(AOMBarContext(title: "First"), for: .files, writer: first)
        store.set(AOMBarContext(title: "Second"), for: .files, writer: second)
        store.clear(.files, writer: first)
        XCTAssertEqual(publications, 2)
        XCTAssertEqual(store.revision, 2)
        XCTAssertEqual(store.contexts[.files]?.title, "Second")
        store.clear(.files, writer: second)
        store.clear(.files, writer: second)
        XCTAssertEqual(publications, 3)
        XCTAssertEqual(store.revision, 3)
        XCTAssertNil(store.contexts[.files])
    }

    func testReturnNeverChoosesBetweenTwoCommandsWithTheSameIdentity() {
        let commands = ["run", "open", "run"]
        XCTAssertNil(AOMActionPanelSelection.resolve(nil, in: commands))
        XCTAssertNil(AOMActionPanelSelection.resolve("run", in: commands))
        XCTAssertEqual(AOMActionPanelSelection.resolve("open", in: commands), "open")
        XCTAssertNil(AOMActionPanelSelection.resolve("missing", in: commands))
        XCTAssertEqual(AOMActionPanelSelection.step("run", by: 1, in: commands), "open")
        XCTAssertNil(AOMActionPanelSelection.step("run", by: -1, in: ["run", "run"]))
    }

    @MainActor
    func testNarrowDockKeepsPrimaryAndMakesOtherCommandsReachable() {
        let ids = ["copy", "stack", "inspect", "clip.delete", "reveal"]
        let actions = ids.map { AOMBarAction(id: $0, title: $0, identity: .neutral("bolt"), run: {}) }
        XCTAssertEqual(AOMActionBarModel.directLimit(width: 435), 1)
        XCTAssertEqual(AOMActionBarModel.directLimit(width: 600), 2)
        XCTAssertEqual(AOMActionBarModel.directLimit(width: 700), 3)
        XCTAssertEqual(AOMActionBarModel.overflowActions(actions, directLimit: 1).map(\.id),
                       ["stack", "inspect", "reveal", "clip.delete"])
    }
}
