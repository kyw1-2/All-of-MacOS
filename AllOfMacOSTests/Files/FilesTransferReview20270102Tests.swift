import XCTest
@testable import AOMCore

final class FilesTransferReview20270102Tests: XCTestCase {
    private func fixture() throws -> (root: URL, source: URL, to: URL, target: URL) {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let from = root.appendingPathComponent("from"), to = root.appendingPathComponent("to")
        for folder in [from, to] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let source = from.appendingPathComponent("note"), target = to.appendingPathComponent("note")
        try Data("new".utf8).write(to: source)
        try Data("old".utf8).write(to: target)
        return (root, source, to, target)
    }

    func testConflictAnswerDoesNotRebindAChangedSourceToTheOldApproval() throws {
        let f = try fixture()
        let review = FilesDualPanePlan.review([f.source], in: f.to)
        try Data("unknown replacement".utf8).write(to: f.source, options: .atomic)
        let job = try XCTUnwrap(FilesTransferQueue.reviewedBatch([f.source], to: f.to, move: true, choice: .replace,
                                                                 review: review, reviewed: review.reviewed).first)
        let result = FilesTransferQueue.perform(job) { _ in XCTFail("Must not trash the destination") }
        guard case .failed = result else { return XCTFail("Unreviewed source was transferred") }
        XCTAssertEqual(try Data(contentsOf: f.source), Data("unknown replacement".utf8))
        XCTAssertEqual(try Data(contentsOf: f.target), Data("old".utf8))
    }

    func testReviewedDirectoryCannotBeRetargetedBeforeTheTransfer() throws {
        let f = try fixture(), fm = FileManager.default
        let other = f.root.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let review = FilesDualPanePlan.review([f.source], in: f.to)
        try fm.moveItem(at: f.to, to: f.root.appendingPathComponent("previous"))
        try fm.createSymbolicLink(at: f.to, withDestinationURL: other)
        let job = try XCTUnwrap(FilesTransferQueue.reviewedBatch([f.source], to: f.to, move: true, choice: .keepBoth,
                                                                 review: review, reviewed: review.reviewed).first)
        guard case .failed = FilesTransferQueue.perform(job) else { return XCTFail("Destination selection was retargeted") }
        XCTAssertEqual(try Data(contentsOf: f.source), Data("new".utf8))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: other.path), [])
    }

    func testFailedTrashDoesNotRestoreAnUnrelatedReplacementAtTheStagingName() throws {
        let f = try fixture(), fm = FileManager.default
        let job = try XCTUnwrap(FilesTransferQueue.batch([f.source], to: f.to, move: true, choice: .replace,
                                                         reviewed: ["note": try XCTUnwrap(FileTools.anyIdentity(f.target))]).first)
        let retained = f.root.appendingPathComponent("retained-source")
        var foreign: URL?
        let result = FilesTransferQueue.transfer(job, trash: { _ in
            let stage = try XCTUnwrap(fm.contentsOfDirectory(at: f.to, includingPropertiesForKeys: nil)
                .first { $0.lastPathComponent.hasPrefix(".aom-replacing-") })
            try fm.moveItem(at: stage, to: retained)
            try Data("someone else's".utf8).write(to: stage)
            foreign = stage
            throw CocoaError(.fileWriteNoPermission)
        })
        guard case .failed = result.outcome else { return XCTFail("Unexpected success") }
        XCTAssertFalse(fm.fileExists(atPath: f.source.path))
        XCTAssertEqual(try Data(contentsOf: retained), Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(foreign)), Data("someone else's".utf8))
        XCTAssertEqual(try Data(contentsOf: f.target), Data("old".utf8))
    }

    func testDirectoryMovedDuringCopyRecoversPreparedItemWithoutTouchingNewFolder() throws {
        let f = try fixture(), fm = FileManager.default
        let old = f.root.appendingPathComponent("previous"), other = f.root.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let job = try XCTUnwrap(FilesTransferQueue.batch([f.source], to: f.to, move: false, choice: .keepBoth).first)
        var changed = false
        let result = FilesTransferQueue.transfer(job, copied: { _ in
            guard !changed else { return }
            do {
                try fm.moveItem(at: f.to, to: old)
                try fm.createSymbolicLink(at: f.to, withDestinationURL: other)
                changed = true
            } catch { XCTFail(error.localizedDescription) }
        })
        XCTAssertTrue(changed)
        guard case .failed = result.outcome else { return XCTFail("Published into a different folder") }
        XCTAssertEqual(try Data(contentsOf: f.source), Data("new".utf8))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: other.path), [])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: old.path), ["note"])
    }
}
