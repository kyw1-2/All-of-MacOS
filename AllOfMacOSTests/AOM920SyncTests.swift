import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AOM920SyncTests: XCTestCase {
    func testFirstPreviewAfterExpiryCannotInferDeletion() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RemoteSyncBaselines(folder: folder), id = UUID(), key = "sync-v2:ab"
        let file = FileSyncPlanner.Entry(size: 5, modified: Date(timeIntervalSince1970: 100))
        store.save(["한": .init(local: file, remote: file)], key, connection: id)
        let path = folder.appendingPathComponent(id.uuidString + "/ab.json").path
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-RemoteSyncBaselines.retention - 60)],
                                              ofItemAtPath: path)
        let baseline = store.load(key, connection: id)
        let plan = FileSyncPlanner.plan(local: ["한": file], remote: [:], baseline: baseline, direction: .twoWay, policy: .newer)
        XCTAssertEqual(plan.operations, [.upload("한")])
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }
}

extension AOM920SyncTests {
    func testUnequalDownloadSizesNeverProveADeletion() {
        let here = FileSyncPlanner.Entry(size: 8, modified: Date(timeIntervalSince1970: 100))
        let there = FileSyncPlanner.Entry(size: 0, modified: Date(timeIntervalSince1970: 300))
        let old = ["x": FileSyncPlanner.Baseline(local: here, remote: there)]
        for policy in FileSyncPlanner.ConflictPolicy.allCases {
            for localMissing in [true, false] {
                let plan = FileSyncPlanner.plan(local: localMissing ? [:] : ["x": here], remote: localMissing ? ["x": there] : [:],
                                                baseline: old, direction: .twoWay, policy: policy)
                XCTAssertEqual(plan.held, ["x"])
                XCTAssertTrue(plan.operations.isEmpty)
            }
        }
        let down = FileSyncPlanner.plan(local: [:], remote: ["x": there], direction: .download, policy: .newer)
        XCTAssertTrue(FileSyncPlanner.nextBaseline(old: [:], plan: down, local: [:], remote: ["x": there], complete: true,
                                                   done: ["x"], landed: ["x": here], after: [:]).isEmpty)
    }
}

extension AOM920SyncTests {
    func testConcurrentEditsWithinOneMinuteDoNotAuthorizeLaterDeletion() {
        func version(_ seconds: Double) -> FileSyncPlanner.Entry {
            .init(size: 5, modified: Date(timeIntervalSince1970: seconds))
        }
        let old = ["a": FileSyncPlanner.Baseline(local: version(1), remote: version(21))]
        let here = ["a": version(45)], there = ["a": version(50)]
        for policy in [FileSyncPlanner.ConflictPolicy.skip, .newer] {
            let plan = FileSyncPlanner.plan(local: here, remote: there, baseline: old, direction: .twoWay, policy: policy)
            XCTAssertEqual(plan.conflicts, ["a"])
            XCTAssertTrue(plan.operations.isEmpty)
            let next = FileSyncPlanner.nextBaseline(old: old, plan: plan, local: here, remote: there, complete: true,
                                                    done: [], landed: [:], after: there)
            XCTAssertEqual(next, old)
            let retry = FileSyncPlanner.plan(local: here, remote: [:], baseline: next, direction: .twoWay, policy: policy)
            XCTAssertEqual(retry.operations, [.upload("a")])
        }
        for policy in [FileSyncPlanner.ConflictPolicy.local, .remote] {
            let plan = FileSyncPlanner.plan(local: here, remote: there, baseline: old, direction: .twoWay, policy: policy)
            XCTAssertEqual(plan.operations, [policy == .local ? .upload("a") : .download("a")])
        }
    }
}

extension AOM920SyncTests {
    @MainActor func testRemoteProgressAcceptsExtremeAdvertisedSizes() {
        let meter = RemoteMeter("Syncing", [.max, .max], AOMJobLine())
        meter.next("a", .max)
        meter.moved(.max)
        meter.next("b", .max)
        meter.moved(.max)
    }
}

extension AOM920SyncTests {
    func testRecheckRequiresTheSameVersionBeforeReplacingOrDeleting() {
        let t = Date(timeIntervalSince1970: 10_000)
        let original = FileSyncPlanner.Entry(size: 10, modified: t)
        let later = FileSyncPlanner.Entry(size: 10, modified: t.addingTimeInterval(0.125))
        let unknown = FileSyncPlanner.Entry(size: 10, modified: nil)
        XCTAssertTrue(RemoteSync.isAsCompared(original, original))
        XCTAssertTrue(RemoteSync.isAsCompared(nil, nil))
        XCTAssertFalse(RemoteSync.isAsCompared(nil, original))
        XCTAssertFalse(RemoteSync.isAsCompared(original, nil))
        XCTAssertFalse(RemoteSync.isAsCompared(later, original))
        XCTAssertFalse(RemoteSync.isAsCompared(unknown, original))
        XCTAssertFalse(RemoteSync.isAsCompared(original, unknown))
        XCTAssertTrue(RemoteSync.isAsCompared(unknown, unknown), "a server that gives no dates")
        XCTAssertFalse(RemoteSync.isAsCompared(unknown, FileSyncPlanner.Entry(size: 11, modified: nil)))
    }
}

extension AOM920SyncTests {
    func testOneWayMirrorDoesNotCertifyTwoDifferentEditsAsAlreadySynced() {
        func version(_ seconds: Double) -> FileSyncPlanner.Entry {
            .init(size: 12, modified: Date(timeIntervalSince1970: seconds))
        }
        let base = ["note": FileSyncPlanner.Baseline(local: version(1), remote: version(20))]
        let here = ["note": version(60)], there = ["note": version(61)]
        for direction in [FileSyncPlanner.Direction.upload, .download] {
            let plan = FileSyncPlanner.plan(local: here, remote: there, baseline: base,
                                            direction: direction, policy: .skip)
            XCTAssertEqual(plan.unchanged, 0)
            XCTAssertEqual(plan.operations, [direction == .upload ? .upload("note") : .download("note")])
            XCTAssertEqual(FileSyncPlanner.nextBaseline(old: base, plan: plan, local: here, remote: there,
                                                        complete: true, done: [], landed: [:], after: there), base)
        }
    }
}
