import XCTest
@testable import AOMCore

final class FileNameTreeChanges20270102Tests: XCTestCase {
    private func withTree(_ test: (URL, FileNameIndex) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let old = root.appendingPathComponent("a")
        let sibling = root.appendingPathComponent("a-long-name")
        let deep = old.appendingPathComponent("deep")
        try fm.createDirectory(at: deep, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        for n in 0..<5 {
            try Data().write(to: deep.appendingPathComponent("note-\(n).txt"))
            try Data().write(to: sibling.appendingPathComponent("note-\(n).txt"))
        }
        let index = try XCTUnwrap(FileNameIndex.build(root: root.path, sparing: [], event: 1))
        try test(root, index)
    }

    func testRemovingDirectoryInvalidatesDescendantsBeforeCountingAndRanking() throws {
        try withTree { root, index in
            let fm = FileManager.default
            let old = root.appendingPathComponent("a")
            let overlay = old.appendingPathComponent("deep")
            // This part of the tree already had an overlay when it disappeared.
            try Data().write(to: overlay.appendingPathComponent("note-extra.txt"))
            var changes = FileNameChanges()
            XCTAssertTrue(changes.read([overlay.path], in: index, sparing: []))
            let term = try XCTUnwrap(FileNameTerm("note"))
            XCTAssertEqual(changes.search(term, in: index).total, 11)

            try fm.removeItem(at: old)
            // A new ordinary file occupies the directory's former name.
            try Data().write(to: old)
            XCTAssertTrue(changes.read([root.path], in: index, sparing: []))
            let result = changes.search(term, in: index, limit: 2)
            XCTAssertEqual(result.total, 5)
            XCTAssertEqual(result.hits.count, 2)
            XCTAssertTrue(result.hits.allSatisfy { $0.path.hasPrefix(root.path + "/a-long-name/") })
        }
    }

    func testMovingDirectoryDoesNotCountBothTreesAndRecreationDoesNotReviveOldNames() throws {
        try withTree { root, index in
            let fm = FileManager.default
            let old = root.appendingPathComponent("a")
            let moved = root.appendingPathComponent("new")
            try fm.moveItem(at: old, to: moved)
            var changes = FileNameChanges()
            XCTAssertTrue(changes.read([root.path], in: index, sparing: []))
            let term = try XCTUnwrap(FileNameTerm("note"))
            let result = changes.search(term, in: index)
            XCTAssertEqual(result.total, 10)
            XCTAssertFalse(result.hits.contains { $0.path.hasPrefix(old.path + "/") })
            XCTAssertEqual(result.hits.filter { $0.path.hasPrefix(moved.path + "/") }.count, 5)

            try fm.createDirectory(at: old, withIntermediateDirectories: true)
            try Data().write(to: old.appendingPathComponent("note-new.txt"))
            XCTAssertTrue(changes.read([root.path], in: index, sparing: []))
            let next = changes.search(term, in: index)
            XCTAssertEqual(next.total, 11)
            XCTAssertEqual(next.hits.filter { $0.path.hasPrefix(old.path + "/") }.map(\.path),
                           [old.path + "/note-new.txt"])
        }
    }
}
