import XCTest
@testable import AOMCore

final class FolderCompareDestination20270102Tests: XCTestCase {
    private func fixture() throws -> (root: URL, left: URL, right: URL, other: URL, comparison: FolderCompare.Comparison) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let left = root.appendingPathComponent("L"), right = root.appendingPathComponent("R"), other = root.appendingPathComponent("other")
        for folder in [left, right, other] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        addTeardownBlock { try? fm.removeItem(at: root) }
        try Data(repeating: 8, count: 1 << 20).write(to: left.appendingPathComponent("note"))
        return (root, left, right, other, try XCTUnwrap(FolderCompare.compare(left, right)))
    }

    func testDestinationIsNotReinterpretedWhenItsNameBecomesALink() throws {
        let f = try fixture(), fm = FileManager.default
        try fm.moveItem(at: f.right, to: f.root.appendingPathComponent("previous"))
        try fm.createSymbolicLink(at: f.right, withDestinationURL: f.other)
        let result = FolderCompare.copyMissing(f.comparison.items, direction: .leftToRight)
        XCTAssertTrue(result.copied.isEmpty)
        XCTAssertEqual(result.skipped["note"], "The destination folder changed since the comparison; compare again")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: f.other.path), [])
    }

    func testDestinationIsRecheckedAfterCopyProgressAndDoesNotPublishIntoReplacement() throws {
        let f = try fixture(), fm = FileManager.default
        var changed = false
        let result = FolderCompare.copyMissing(f.comparison.items, direction: .leftToRight, report: { progress in
            guard progress.verb == "Copying", let part = progress.part, part > 0, !changed else { return }
            do {
                try fm.moveItem(at: f.right, to: f.root.appendingPathComponent("previous"))
                try fm.createSymbolicLink(at: f.right, withDestinationURL: f.other)
                changed = true
            } catch { XCTFail("Could not replace fixture folder: \(error)") }
        })
        XCTAssertTrue(changed)
        XCTAssertTrue(result.copied.isEmpty)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: f.other.path), [])
    }

    func testAnotherChildInTheSameDestinationDoesNotInvalidateComparison() throws {
        let f = try fixture()
        try Data("keep".utf8).write(to: f.right.appendingPathComponent("unrelated"))
        let result = FolderCompare.copyMissing(f.comparison.items, direction: .leftToRight)
        XCTAssertEqual(result.copied, ["note"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.right.path).sorted(), ["note", "unrelated"])
    }
}
