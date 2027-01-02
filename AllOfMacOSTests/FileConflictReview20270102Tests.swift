import XCTest
@testable import AOMCore

final class FileConflictReview20270102Tests: XCTestCase {
    private func fixture(_ work: (URL, URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let from = root.appendingPathComponent("From"), to = root.appendingPathComponent("To")
        try FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        try work(from.appendingPathComponent("report.txt"), to.appendingPathComponent("report.txt"), to)
    }

    func testExactContentsAndStaleReview() throws {
        try fixture { from, to, folder in
            try Data("one".utf8).write(to: from)
            try Data("one".utf8).write(to: to)
            let first = FileConflictReview(sources: [from], folder: folder, review: FilesDualPanePlan.review([from], in: folder))
            let item = try XCTUnwrap(first.items.first)
            let checked = first.inspect(item)
            XCTAssertEqual(checked.status, .sameBytes)
            XCTAssertEqual(checked.sourcePreview, Data("one".utf8))
            XCTAssertTrue(first.stillMatches(item))
            // Saved again with the same size is not the reviewed version.
            try Data("two".utf8).write(to: to)
            XCTAssertFalse(first.stillMatches(item))
            guard case .unknown = first.inspect(item).status else { return XCTFail("review must not compare the new version") }
            let fresh = FileConflictReview(sources: [from], folder: folder, review: FilesDualPanePlan.review([from], in: folder))
            XCTAssertEqual(fresh.inspect(try XCTUnwrap(fresh.items.first)).status, .different)
        }
    }

    func testCancellationLimitAndLinkRefusal() throws {
        try fixture { from, to, folder in
            try Data("abc".utf8).write(to: from)
            try Data("abc".utf8).write(to: to)
            let review = FileConflictReview(sources: [from], folder: folder, review: FilesDualPanePlan.review([from], in: folder))
            let item = try XCTUnwrap(review.items.first)
            for result in [review.inspect(item, byteLimit: 1), review.inspect(item, isCancelled: { true })] {
                guard case .unknown = result.status else { return XCTFail("unsupported or cancelled read") }
                XCTAssertNil(result.sourcePreview)
            }
            try FileManager.default.removeItem(at: to)
            try FileManager.default.createSymbolicLink(at: to, withDestinationURL: from)
            let linked = FileConflictReview(sources: [from], folder: folder, review: FilesDualPanePlan.review([from], in: folder))
            guard case .unknown = linked.inspect(try XCTUnwrap(linked.items.first)).status else { return XCTFail("link must not be read") }
        }
    }

    @MainActor func testInspectionBelongsOnlyToPendingJobQuestion() {
        let jobs = AOMJobs(now: { 0 }, wakes: false)
        let job = jobs.start(.transfer, "Synthetic")
        let folder = URL(fileURLWithPath: "/fixture/destination")
        let source = URL(fileURLWithPath: "/fixture/source/report.txt")
        let raw = FilesDualPanePlan.Review(taken: ["report.txt"], reviewed: [:], sources: [:], destinations: [:], folderIdentity: nil)
        let review = FileConflictReview(sources: [source], folder: folder, review: raw)
        let question = AOMJobQuestion("Conflict", choices: [.init("keepBoth", "Keep Both")])
        job.ask(question, conflictReview: review) { _ in }
        XCTAssertEqual(job.conflictReview, review)
        job.answer("keepBoth", for: question)
        XCTAssertNil(job.conflictReview)
        job.ask(question, conflictReview: review) { _ in }
        job.ask(question) { _ in }
        XCTAssertNil(job.conflictReview)
        job.ask(question, conflictReview: review) { _ in }
        job.stop()
        XCTAssertNil(job.conflictReview)
    }
}

extension FileConflictReview20270102Tests {
    private func approved(_ from: URL, to folder: URL, review: FilesDualPanePlan.Review,
                          choice: FilesConflictChoice = .replace) throws -> FilesTransferJob {
        try XCTUnwrap(FilesTransferQueue.batch([from], to: folder, move: false, choice: choice,
                                               reviewed: review.reviewed, conflictReview: review).first)
    }

    func testApprovalNeverRebasesComparedSourceWhenEnqueued() throws {
        try fixture { from, to, folder in
            try Data("old".utf8).write(to: from)
            try Data("target".utf8).write(to: to)
            let observed = FilesDualPanePlan.review([from], in: folder)
            // The queue builds its job after the user answers the question.
            try Data("new source".utf8).write(to: from, options: .atomic)
            let job = try approved(from, to: folder, review: observed)
            guard case .failed = FilesTransferQueue.perform(job, trash: { _ in XCTFail("Must not trash reviewed destination") }) else {
                return XCTFail("A replaced source must not be approved by its old comparison")
            }
            XCTAssertEqual(try Data(contentsOf: from), Data("new source".utf8))
            XCTAssertEqual(try Data(contentsOf: to), Data("target".utf8))
        }
    }

    func testRestoredMTimeIsNotAnApprovalAndSkipRemainsASkip() throws {
        try fixture { from, to, folder in
            let fm = FileManager.default
            try Data("src".utf8).write(to: from)
            try Data("old".utf8).write(to: to)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: to.path)
            let observed = FilesDualPanePlan.review([from], in: folder)
            let prior = try XCTUnwrap(observed.destinations[to.lastPathComponent])
            // Preserve the old bytes count and ordinary slot mtime.
            try Data("new".utf8).write(to: to)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: to.path)
            XCTAssertNotEqual(FileConflictReview.Version.read(to), prior)
            let job = try approved(from, to: folder, review: observed)
            guard case .failed = FilesTransferQueue.perform(job, trash: { _ in XCTFail("Changed comparison must not be replaced") }) else {
                return XCTFail("Destination changed after comparison")
            }
            XCTAssertEqual(try Data(contentsOf: to), Data("new".utf8))
            try fm.removeItem(at: to)
            let skip = try approved(from, to: folder, review: observed, choice: .skip)
            XCTAssertEqual(FilesTransferQueue.perform(skip), .skipped)
            XCTAssertFalse(fm.fileExists(atPath: to.path), "Skip is not permission to create a formerly conflicted item")
        }
    }

    func testFolderSubstitutionAndUnchangedApproval() throws {
        try fixture { from, to, folder in
            let fm = FileManager.default
            try Data("src".utf8).write(to: from)
            try Data("old".utf8).write(to: to)
            let observed = FilesDualPanePlan.review([from], in: folder)
            let moved = folder.deletingLastPathComponent().appendingPathComponent("Original")
            try fm.moveItem(at: folder, to: moved)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            // Preserve basename and data, but not the approved directory.
            try Data("old".utf8).write(to: to)
            let stale = try approved(from, to: folder, review: observed)
            guard case .failed = FilesTransferQueue.perform(stale, trash: { _ in XCTFail("Wrong folder must not be changed") }) else {
                return XCTFail("Substituted folder must not be accepted")
            }
            XCTAssertEqual(try Data(contentsOf: to), Data("old".utf8))
            XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent(to.lastPathComponent)), Data("old".utf8))
            // A fresh real question and its unchanged objects still work.
            let fresh = FilesDualPanePlan.review([from], in: folder)
            let accepted = try approved(from, to: folder, review: fresh)
            XCTAssertEqual(FilesTransferQueue.perform(accepted, trash: { try fm.removeItem(at: $0) }), .done)
            XCTAssertEqual(try Data(contentsOf: to), Data("src".utf8))
        }
    }
}
