import XCTest
@testable import AOMCore

final class CrossVolumeVerification20270102Tests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testCrossVolumeMoveKeepsSourceWhenPublishedFileHasSameSizeButDifferentBytes() throws {
        let root = try fixture(), fm = FileManager.default
        let from = root.appendingPathComponent("from"), to = root.appendingPathComponent("to")
        for dir in [from, to] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let src = from.appendingPathComponent("note"), dest = to.appendingPathComponent("note")
        try Data("abc".utf8).write(to: src)
        let job = try XCTUnwrap(FilesTransferQueue.batch([src], to: to, move: true, choice: nil).first)
        let result = FilesTransferQueue.transfer(job, rename: { staged, final in
            if staged.path == src.path { return false } // force the cross-volume path using a local fixture
            try fm.moveItem(at: staged, to: final)
            let modified = try XCTUnwrap(fm.attributesOfItem(atPath: final.path)[.modificationDate] as? Date)
            let handle = try FileHandle(forWritingTo: final)
            try handle.write(contentsOf: Data("xyz".utf8))
            try handle.close()
            try fm.setAttributes([.modificationDate: modified], ofItemAtPath: final.path)
            return true
        })
        guard case .failed = result.outcome else { return XCTFail("The source was deleted without matching bytes") }
        XCTAssertEqual(try Data(contentsOf: src), Data("abc".utf8))
        XCTAssertEqual(try Data(contentsOf: dest), Data("xyz".utf8))
        XCTAssertEqual(result.made?.path, dest.path)
    }

    func testCrossVolumeMoveCanBeCancelledDuringVerificationWithoutLosingOriginal() throws {
        let root = try fixture(), fm = FileManager.default
        let from = root.appendingPathComponent("from"), to = root.appendingPathComponent("to")
        for dir in [from, to] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let src = from.appendingPathComponent("note"), dest = to.appendingPathComponent("note")
        try Data("abc".utf8).write(to: src)
        let job = try XCTUnwrap(FilesTransferQueue.batch([src], to: to, move: true, choice: nil).first)
        var stopped = false
        let result = FilesTransferQueue.transfer(job, isCancelled: { stopped }, verifying: { stopped = true }, rename: { staged, final in
            if staged.path == src.path { return false }
            try fm.moveItem(at: staged, to: final)
            return true
        })
        XCTAssertEqual(result.outcome, .stopped)
        XCTAssertEqual(try Data(contentsOf: src), Data("abc".utf8))
        XCTAssertEqual(try Data(contentsOf: dest), Data("abc".utf8))
    }

    func testTreeContentVerificationReadsRegularFilesAndComparesButDoesNotFollowLinks() throws {
        let root = try fixture(), fm = FileManager.default
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for folder in [a, b] {
            try fm.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: true)
            try Data("abc".utf8).write(to: folder.appendingPathComponent("nested/.hidden"))
            try fm.createSymbolicLink(atPath: folder.appendingPathComponent("link").path, withDestinationPath: "does-not-exist")
        }
        XCTAssertTrue(try AOMFileCopy.verifyContents(of: a, and: b, isCancelled: { false }))
        try Data("xyz".utf8).write(to: b.appendingPathComponent("nested/.hidden"))
        XCTAssertFalse(try AOMFileCopy.verifyContents(of: a, and: b, isCancelled: { false }))
    }
}
