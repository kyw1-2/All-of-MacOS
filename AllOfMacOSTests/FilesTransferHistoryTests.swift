import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// The fixtures are just URLs. Never enqueue on the live queue, read a file,
/// or call perform: we supply the worker's completion states ourselves.
final class FilesTransferHistoryTests: XCTestCase {
    private let source = URL(fileURLWithPath: "/test-fixture/in", isDirectory: true)
    private let destination = URL(fileURLWithPath: "/test-fixture/out", isDirectory: true)

    private func names(_ range: Range<Int>) -> [URL] {
        range.map { source.appendingPathComponent("item-\($0)", isDirectory: false) }
    }

    func testLargeBatchesNeverDiscardUnfinishedWork() {
        var jobs = FilesTransferQueue.batch(names(0..<3), to: destination, move: false, choice: nil)
        jobs[0].state = .failed("offline")
        jobs[1].state = .running
        let earlier = jobs
        let sources = names(3..<410)
        let more = FilesTransferQueue.batch(sources, to: destination, move: true, choice: .keepBoth)
        jobs.append(contentsOf: more)
        XCTAssertEqual(Array(jobs.prefix(3)), earlier)
        XCTAssertEqual(more.map(\.source), sources)
        XCTAssertTrue(more.allSatisfy { $0.move && $0.choice == .keepBoth && $0.state == .waiting })
        XCTAssertEqual(Set(jobs.map(\.id)).count, 410)

        FilesTransferQueue.record(.done, for: earlier[1].id, in: &jobs)
        XCTAssertEqual(jobs.filter { $0.state == .waiting }.map(\.source), names(2..<410))
        XCTAssertEqual(jobs.first, earlier.first, "the retry action still points at its failed job")
    }

    func testOnlyExpendableHistoryIsCappedAndRetryKeepsItsID() {
        var jobs = FilesTransferQueue.batch(names(0..<415), to: destination, move: false, choice: nil)
        let ids = jobs.map(\.id)
        FilesTransferQueue.record(.failed("offline"), for: ids[1], in: &jobs)
        for index in 0..<211 where index != 1 {
            FilesTransferQueue.record(index.isMultiple(of: 2) ? .done : .skipped, for: ids[index], in: &jobs)
        }
        // 210 finished: drop 0 and 2...10, not failed job 1 or any newer work.
        XCTAssertEqual(jobs.filter(\.canClear).count, 200)
        XCTAssertEqual(jobs.map(\.id), [ids[1]] + Array(ids[11...]))
        XCTAssertEqual(jobs.first?.state, .failed("offline"))
        XCTAssertEqual(jobs.filter { $0.state == .waiting }.map(\.id), Array(ids[211...]))

        // A retry goes back to waiting, then running. If the new attempt fails,
        // clearing completed history still leaves the retry and pending batch.
        jobs[0].state = .waiting
        jobs[0].state = .running
        FilesTransferQueue.record(.failed("still offline"), for: ids[1], in: &jobs)
        jobs.removeAll(where: \.canClear)
        XCTAssertEqual(jobs.map(\.id), [ids[1]] + Array(ids[211...]))
        XCTAssertEqual(jobs.first?.state, .failed("still offline"))
    }

    func testCollisionNeverImplicitlyAuthorizesReplacement() throws {
        let options: [FilesConflictChoice?] = [nil, .skip, .keepBoth]
        for choice in options {
            let job = try XCTUnwrap(FilesTransferQueue.batch(names(0..<1), to: destination, move: false,
                                                            choice: choice, reviewed: ["item-0": "old"]).first)
            XCTAssertFalse(job.mayReplace(current: "old", sourceIdentity: "input"))
            XCTAssertFalse(job.mayReplace(current: "arrived later", sourceIdentity: "input"))
        }
    }

    func testReplaceCoversOnlyTheReviewedItemInAMixedBatch() throws {
        let jobs = FilesTransferQueue.batch(names(0..<2), to: destination, move: true,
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

    func testRetryRequiresFailureAndDoesNotInheritOldReplaceApproval() throws {
        var job = try XCTUnwrap(FilesTransferQueue.batch(names(0..<1), to: destination, move: true,
                                                        choice: .replace, reviewed: ["item-0": "old"]).first)
        let id = job.id
        for state in [FilesTransferJob.State.waiting, .running, .done, .skipped] {
            job.state = state
            XCTAssertFalse(job.retry(choice: nil, reviewedDestination: nil))
            XCTAssertEqual(job.state, state)
        }
        job.state = .failed("offline")
        XCTAssertTrue(job.retry(choice: nil, reviewedDestination: nil))
        XCTAssertEqual(job.state, .waiting)
        XCTAssertEqual(job.id, id)
        XCTAssertFalse(job.mayReplace(current: "old", sourceIdentity: "source"))
        job.state = .failed("new conflict")
        XCTAssertTrue(job.retry(choice: .replace, reviewedDestination: "new"))
        XCTAssertFalse(job.mayReplace(current: "old", sourceIdentity: "source"))
        XCTAssertTrue(job.mayReplace(current: "new", sourceIdentity: "source"))
        XCTAssertEqual(job.id, id)
    }

    func testTheQueueUsesTheBatchAndHistoryPolicies() throws {
        let file = AOMSourceTree.repository.appendingPathComponent("AOMCore/Services/Files/FilesDualPane.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains("jobs.append(contentsOf: planned)"))
        XCTAssertTrue(source.contains("Self.record(state, for: job.id, in: &self.jobs)"))
        XCTAssertFalse(source.contains("jobs.removeFirst("))
    }
}
