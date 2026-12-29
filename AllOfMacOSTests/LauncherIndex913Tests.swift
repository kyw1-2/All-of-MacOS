import XCTest
@testable import AOMCore

final class LauncherIndex913Tests: XCTestCase {
    func testChangedFoldersCannotConsumeTheResultLimitOrInflateTheCount() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let a = root.appendingPathComponent("a")
        try fm.createDirectory(at: a, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let later = root.appendingPathComponent("long-directory-name")
        try fm.createDirectory(at: later, withIntermediateDirectories: true)
        for folder in [a, later] {
            for i in 0..<5 { try Data().write(to: folder.appendingPathComponent("note-\(i).txt")) }
        }
        let built = try XCTUnwrap(FileNameIndex.build(root: root.path, sparing: [], event: 1))
        // The mapped index uses a Data slice after its header.
        let file = root.appendingPathComponent("test.index")
        try built.write(to: file)
        let mapped = try XCTUnwrap(FileNameIndex(contentsOf: file))
        let index = FileNameIndex(root: root.path, folders: mapped.folders, names: mapped.names,
                                  event: 1, made: mapped.made, count: mapped.count, closed: 0)
        var changes = FileNameChanges()
        let term = try XCTUnwrap(FileNameTerm("note"))
        XCTAssertTrue(changes.read([a.path], in: index, sparing: []))
        func search() -> (hits: [FileNameHit], total: Int) {
            changes.search(term, in: index, limit: 2)
        }
        XCTAssertEqual(search().total, 10)
        for i in 0..<5 { try fm.removeItem(at: a.appendingPathComponent("note-\(i).txt")) }
        XCTAssertTrue(changes.read([a.path], in: index, sparing: []))
        XCTAssertEqual(search().total, 5)
        XCTAssertEqual(search().hits.count, 2)
        XCTAssertTrue(search().hits.allSatisfy { $0.path.hasPrefix(later.path + "/") })
    }
}
