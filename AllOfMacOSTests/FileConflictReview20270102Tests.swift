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
            // Same size and restored mtime is not the reviewed version.
            let date = try to.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
            try Data("two".utf8).write(to: to)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: to.path)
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
