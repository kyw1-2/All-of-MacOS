import XCTest
@testable import AOMCore

@MainActor
final class ShelfNames913Tests: XCTestCase {
    func testRestoringShelfAfterNameReusePreservesBothAndTheirPins() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FilesShelfStore(directory: folder)
        let original = store.createShelf(named: "자료📘")
        store.togglePinned(original.id)
        let entry = try XCTUnwrap(store.deleteShelf(original.id))
        let new = store.createShelf(named: "자료📘".decomposedStringWithCanonicalMapping)
        store.restoreShelf(entry)
        FilesAtomicWriter.flush()
        let reopened = FilesShelfStore(directory: folder)
        XCTAssertEqual(reopened.shelf(new.id)?.name, "자료📘")
        XCTAssertEqual(reopened.shelf(original.id)?.name, "자료📘 2")
        XCTAssertEqual(reopened.shelf(original.id)?.pinned, true)
        XCTAssertEqual(reopened.shelf(new.id)?.pinned, false)
    }
}
