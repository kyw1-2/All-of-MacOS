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
