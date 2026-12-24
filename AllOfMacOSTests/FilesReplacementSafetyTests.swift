import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Operate only inside a unique temporary directory. All Trash calls are
/// intercepted, including when exercising the real transfer worker.
final class FilesReplacementSafetyTests: XCTestCase {
    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func directory(_ name: String, in root: URL) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func assertProtected(_ job: FilesTransferJob, file: StaticString = #filePath, line: UInt = #line) {
        let state = FilesTransferQueue.perform(job) { _ in
            XCTFail("Must stop before the Trash operation", file: file, line: line)
            throw CocoaError(.fileWriteNoPermission)
        }
        guard case .failed(let reason) = state else {
            return XCTFail("The user must be told this replacement is unsafe", file: file, line: line)
        }
        XCTAssertTrue(reason.contains("Keep Both"), file: file, line: line)
    }

    func testReplacingAnAncestorFailsBeforeTrashAndKeepBothStillWorks() throws {
        for move in [false, true] {
            try withRoot { root in
                let parent = try directory("Photos", in: root)
                let source = try directory("Photos", in: parent)
                let item = source.appendingPathComponent("selected")
                let contents = Data("selected".utf8)
                try contents.write(to: item)
                let reviewed = ["Photos": try XCTUnwrap(FileTools.anyIdentity(parent))]
                let job = try XCTUnwrap(FilesTransferQueue.batch([source], to: root, move: move,
                                                                choice: .replace, reviewed: reviewed).first)
                assertProtected(job)
                XCTAssertEqual(try Data(contentsOf: item), contents)
                XCTAssertEqual(FileTools.anyIdentity(parent), reviewed["Photos"])

                let keep = try XCTUnwrap(FilesTransferQueue.batch([source], to: root, move: move, choice: .keepBoth).first)
                let result = FilesTransferQueue.perform(keep) { _ in
                    XCTFail("Keep Both cannot trash either item")
                    throw CocoaError(.fileWriteNoPermission)
                }
                XCTAssertEqual(result, .done)
                XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Photos 2").appendingPathComponent("selected")), contents)
                XCTAssertEqual(FileManager.default.fileExists(atPath: source.path), !move)
                XCTAssertTrue(FileManager.default.fileExists(atPath: parent.path))
            }
        }
    }

    func testAnotherSelectedSourceIsProtectedAcrossOrderAndRetry() throws {
        try withRoot { root in
            let parent = try directory("Project", in: root)
            let nested = try directory("Archive", in: parent)
            let other = nested.appendingPathComponent("notes")
            let incoming = try directory("Project", in: directory("Incoming", in: root))
            try Data("fixture".utf8).write(to: other)
            let identity = try XCTUnwrap(FileTools.anyIdentity(parent))
            for sources in [[incoming, other], [other, incoming]] {
                for move in [false, true] {
                    let jobs = FilesTransferQueue.batch(sources, to: root, move: move, choice: .replace,
                                                       reviewed: ["Project": identity])
                    let job = try XCTUnwrap(jobs.first { $0.source == incoming })
                    assertProtected(job)
                    // A retry of one of them knows of the others.
                    let again = try XCTUnwrap(FilesTransferQueue.batch([incoming], to: root, move: move, choice: .replace,
                                                                       reviewed: ["Project": identity], sourceFolders: job.sourceFolders).first)
                    assertProtected(again)
                }
            }
            XCTAssertEqual(try Data(contentsOf: other), Data("fixture".utf8))
        }
    }

    func testCollisionNeverImplicitlyAuthorizesReplacement() throws {
        let source = URL(fileURLWithPath: "/test-fixture/in/item-0"), destination = URL(fileURLWithPath: "/test-fixture/out", isDirectory: true)
        let options: [FilesConflictChoice?] = [nil, .skip, .keepBoth]
        for choice in options {
            let job = try XCTUnwrap(FilesTransferQueue.batch([source], to: destination, move: false,
                                                            choice: choice, reviewed: ["item-0": "old"]).first)
            XCTAssertFalse(job.mayReplace(current: "old", sourceIdentity: "input"))
            XCTAssertFalse(job.mayReplace(current: "arrived later", sourceIdentity: "input"))
        }
    }

    func testReplaceCoversOnlyTheReviewedItemInAMixedDrop() throws {
        let sources = (0..<2).map { URL(fileURLWithPath: "/test-fixture/in/item-\($0)") }
        let jobs = FilesTransferQueue.batch(sources, to: URL(fileURLWithPath: "/test-fixture/out", isDirectory: true), move: true,
                                            choice: .replace, reviewed: ["item-0": "reviewed"])
        let first = try XCTUnwrap(jobs.first)
        let other = try XCTUnwrap(jobs.last)
        XCTAssertTrue(first.mayReplace(current: "reviewed", sourceIdentity: "source"))
        XCTAssertFalse(first.mayReplace(current: "changed", sourceIdentity: "source"))
        XCTAssertFalse(first.mayReplace(current: nil, sourceIdentity: "source"))
        XCTAssertFalse(first.mayReplace(current: "reviewed", sourceIdentity: nil))
        XCTAssertFalse(first.mayReplace(current: "reviewed", sourceIdentity: "reviewed"))
        XCTAssertFalse(other.mayReplace(current: "new conflict", sourceIdentity: "input"))
    }

    func testParentReachedThroughSymlinkCannotBeReplaced() throws {
        try withRoot { root in
            let parent = try directory("Archive", in: root)
            let nested = try directory("Inside", in: parent)
            let alias = root.appendingPathComponent("Shortcut", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: nested)
            let source = alias.appendingPathComponent("Archive", isDirectory: false)
            try Data("fixture".utf8).write(to: source)
            let reviewed = ["Archive": try XCTUnwrap(FileTools.anyIdentity(parent))]
            let job = try XCTUnwrap(FilesTransferQueue.batch([source], to: root, move: false,
                                                            choice: .replace, reviewed: reviewed).first)
            assertProtected(job)
            XCTAssertEqual(try Data(contentsOf: source), Data("fixture".utf8))
        }
    }

    func testSimilarSiblingDoesNotBlockAnOrdinaryReviewedReplacement() throws {
        try withRoot { root in
            let target = try directory("Photos", in: root)
            let sibling = try directory("Photos Backup", in: root)
            let source = try directory("Photos", in: sibling)
            let reviewed = ["Photos": try XCTUnwrap(FileTools.anyIdentity(target))]
            let job = try XCTUnwrap(FilesTransferQueue.batch([source], to: root, move: false,
                                                            choice: .replace, reviewed: reviewed).first)
            var attempts = [URL]()
            _ = FilesTransferQueue.perform(job) { url in
                attempts.append(url)
                throw CocoaError(.fileWriteNoPermission)
            }
            XCTAssertEqual(attempts.map(\.path), [target.path])
        }
    }
}
