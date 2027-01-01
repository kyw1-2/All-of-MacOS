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
