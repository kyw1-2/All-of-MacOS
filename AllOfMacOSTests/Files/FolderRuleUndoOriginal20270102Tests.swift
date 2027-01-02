import XCTest
@testable import AOMCore

final class FolderRuleUndoOriginal20270102Tests: XCTestCase {
    private func fixture() throws -> (root: URL, trashed: URL, original: URL, optimized: URL, step: FolderRuleStepRecord) {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let trashed = root.appendingPathComponent("trashed")
        let original = root.appendingPathComponent("original.png"), optimized = root.appendingPathComponent("optimized.png")
        try Data("original".utf8).write(to: trashed)
        try Data("optimized".utf8).write(to: optimized)
        let step = FolderRuleStepRecord(action: .optimizeImage, result: .done, summary: "",
            undo: .restoreOriginal(trashed: trashed.path, original: original.path, replacement: optimized.path,
                                   identity: try XCTUnwrap(FolderRulesSafety.identity(optimized)),
                                   trashedIdentity: try XCTUnwrap(FolderRulesSafety.identity(trashed))))
        return (root, trashed, original, optimized, step)
    }

    func testUndoRefusesAnotherFileAtTheOriginalTrashNameBeforeMovingOptimizedCopy() throws {
        let f = try fixture(), fm = FileManager.default
        let retained = f.root.appendingPathComponent("retained-original")
        try fm.moveItem(at: f.trashed, to: retained)
        try Data("unrelated".utf8).write(to: f.trashed)
        var env = FolderRulesEnvironment.live
        env.trash = { _ in XCTFail("The optimized copy must not be trashed"); throw FolderRuleFailure("Unexpected") }
        let result = FolderRuleExecutor(environment: env).undo([f.step])
        XCTAssertNotNil(result.failure)
        XCTAssertFalse(result.steps[0].undone)
        XCTAssertEqual(try Data(contentsOf: f.optimized), Data("optimized".utf8))
        XCTAssertEqual(try Data(contentsOf: f.trashed), Data("unrelated".utf8))
        XCTAssertEqual(try Data(contentsOf: retained), Data("original".utf8))
        XCTAssertFalse(fm.fileExists(atPath: f.original.path))
    }

    func testOriginalIsCheckedAgainAfterParkingReplacement() throws {
        let f = try fixture(), fm = FileManager.default
        let parked = f.root.appendingPathComponent("parked"), retained = f.root.appendingPathComponent("retained-original")
        var env = FolderRulesEnvironment.live
        env.trash = { url in
            try fm.moveItem(at: url, to: parked)
            try fm.moveItem(at: f.trashed, to: retained)
            try Data("unrelated".utf8).write(to: f.trashed)
            return parked
        }
        let result = FolderRuleExecutor(environment: env).undo([f.step])
        XCTAssertNotNil(result.failure)
        XCTAssertFalse(result.steps[0].undone)
        XCTAssertEqual(try Data(contentsOf: f.optimized), Data("optimized".utf8), "parked result was put back")
        XCTAssertEqual(try Data(contentsOf: f.trashed), Data("unrelated".utf8))
        XCTAssertEqual(try Data(contentsOf: retained), Data("original".utf8))
        XCTAssertFalse(fm.fileExists(atPath: f.original.path))
    }

    func testAnEarlierUndoWithoutIdentityRequiresManualRecovery() throws {
        let f = try fixture()
        let legacy = FolderRuleStepRecord(action: .optimizeImage, result: .done, summary: "",
            undo: .restoreOriginal(trashed: f.trashed.path, original: f.original.path, replacement: f.optimized.path))
        var env = FolderRulesEnvironment.live
        env.trash = { _ in XCTFail("An unverified undo must not move the optimized file"); throw FolderRuleFailure("Unexpected") }
        let result = FolderRuleExecutor(environment: env).undo([legacy])
        XCTAssertTrue(try XCTUnwrap(result.failure).contains("manually"))
        XCTAssertEqual(try Data(contentsOf: f.optimized), Data("optimized".utf8))
        XCTAssertEqual(try Data(contentsOf: f.trashed), Data("original".utf8))
    }

    func testUndoRecordRoundTripsAndStillReadsEarlierRecordWithoutTrashIdentity() throws {
        let f = try fixture()
        let encoded = try JSONEncoder().encode(f.step)
        XCTAssertEqual(try JSONDecoder().decode(FolderRuleStepRecord.self, from: encoded), f.step)
        let legacy = Data("""
        {"restoreOriginal":{"trashed":"/fixture/trash","original":"/fixture/old","replacement":"/fixture/new","identity":"1:2"}}
        """.utf8)
        XCTAssertEqual(try JSONDecoder().decode(FolderRuleUndo.self, from: legacy),
                       .restoreOriginal(trashed: "/fixture/trash", original: "/fixture/old", replacement: "/fixture/new", identity: "1:2"))
    }
}
