import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Only the injected lister and simulated jobs are used. No filesystem
/// enumeration, file transfers, Finder launches or stored folder changes.
@MainActor
final class FilesTwoPaneWorkflowTests: XCTestCase {
    private func pane() -> FilesPaneModel {
        FilesPaneModel(side: UUID().uuidString) { folder in
            .success(["A", "B", "report.pdf"].map { name in
                let directory = name != "report.pdf"
                return FilesPaneModel.Item(url: folder.appendingPathComponent(name, isDirectory: directory),
                                           isFolder: directory, size: 0, modified: nil)
            })
        }
    }

    private func ready(_ models: FilesPaneModel...) async throws {
        let timeout = ContinuousClock.now + .seconds(5)
        while models.contains(where: { $0.loading }) {
            if ContinuousClock.now >= timeout { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testInspectChangesOnlyTheOppositePaneAndDoesNotRememberAPreview() async throws {
        let source = pane(), other = pane()
        try await ready(source, other)
        let child = try XCTUnwrap(source.items.first)
        let original = source.folder
        let rows = source.items
        source.selection = [child.id]
        other.selection = [try XCTUnwrap(other.items.last).id]
        XCTAssertTrue(source.inspect(child, in: other, expecting: other.folder))
        XCTAssertEqual(other.folder, child.url.standardizedFileURL)
        XCTAssertTrue(other.selection.isEmpty)
        XCTAssertTrue(other.items.isEmpty, "The previous listings cannot become transfer targets.")
        XCTAssertEqual(source.folder, original)
        XCTAssertEqual(source.items, rows)
        XCTAssertEqual(source.singleSelection, child)
        try await ready(other)
        XCTAssertEqual(other.listedFolder, other.folder)
        XCTAssertEqual(source.singleSelection, child)
        XCTAssertNil(UserDefaults.standard.object(forKey: "AOMFilesDualPane_\(other.side)"))
    }

    func testInspectRejectsFilesMultiSelectionRefreshAndStaleDestinations() async throws {
        let source = pane(), other = pane()
        try await ready(source, other)
        let a = try XCTUnwrap(source.items.first)
        let file = try XCTUnwrap(source.items.last)
        let target = other.folder
        source.selection = [file.id]
        XCTAssertFalse(source.inspect(file, in: other, expecting: target))
        XCTAssertFalse(source.inspect(a, in: other, expecting: target))
        source.selection = [a.id, file.id]
        XCTAssertFalse(source.inspect(a, in: other, expecting: target))
        source.selection = [a.id]
        XCTAssertFalse(source.inspect(a, in: source, expecting: source.folder))
        source.reload()
        XCTAssertFalse(source.inspect(a, in: other, expecting: target))
        try await ready(source)
        XCTAssertTrue(source.inspect(a, in: other, expecting: target))
        let b = try XCTUnwrap(source.items.first(where: { $0.url.lastPathComponent == "B" }))
        source.selection = [b.id]
        XCTAssertFalse(source.inspect(b, in: other, expecting: target))
        XCTAssertEqual(other.folder, a.url.standardizedFileURL)
        XCTAssertTrue(source.inspect(b, in: other, expecting: other.folder))
        try await ready(other)
        XCTAssertEqual(other.listedFolder, b.url.standardizedFileURL)
        XCTAssertEqual(source.singleSelection, b)
    }

    func testFailureFilterPreservesIdentityOrderAndAllUnfinishedJobs() throws {
        let input = URL(fileURLWithPath: "/fixture/in", isDirectory: true)
        let target = URL(fileURLWithPath: "/fixture/first/out", isDirectory: true)
        var jobs = FilesTransferQueue.batch(["A", "B", "C", "D"].map { input.appendingPathComponent($0) },
                                            to: target, move: false, choice: nil)
        XCTAssertEqual(jobs.count, 4)
        guard jobs.count == 4 else { return }
        jobs[0].state = .failed("offline")
        jobs[1].state = .running
        jobs[2].state = .done
        jobs[3].state = .failed("changed")
        let before = jobs
        XCTAssertEqual(FilesTransferList.visible(jobs, failuresOnly: true), [jobs[0], jobs[3]])
        XCTAssertEqual(FilesTransferList.visible(jobs, failuresOnly: false), before)
        XCTAssertEqual(jobs, before)
        jobs[0].state = .waiting
        jobs[3].state = .running
        XCTAssertEqual(FilesTransferList.visible(jobs, failuresOnly: true), jobs,
                       "The last retry must not strand the queue on a blank filter.")
    }

    func testRetryRequiresTheExactCurrentFailureNotAnotherSameNamedFolder() throws {
        let source = URL(fileURLWithPath: "/fixture/in/a.txt", isDirectory: false)
        func makeJob(_ parent: String) throws -> FilesTransferJob {
            let target = URL(fileURLWithPath: "/fixture/\(parent)/out", isDirectory: true)
            var job = try XCTUnwrap(FilesTransferQueue.batch([source], to: target, move: true, choice: nil).first)
            job.state = .failed("offline")
            return job
        }
        let first = try makeJob("a")
        let second = try makeJob("b")
        XCTAssertEqual(first.folder.lastPathComponent, second.folder.lastPathComponent)
        XCTAssertNotEqual(FolderRulesSafety.display(first.folder), FolderRulesSafety.display(second.folder))
        XCTAssertFalse(FilesTransferList.canRetry(first, in: [second]))
        XCTAssertTrue(FilesTransferList.canRetry(first, in: [second, first]))
        var changed = first
        changed.state = .failed("permission changed")
        XCTAssertFalse(FilesTransferList.canRetry(first, in: [changed]))
        changed.state = .waiting
        XCTAssertFalse(FilesTransferList.canRetry(changed, in: [changed]))
    }
}
