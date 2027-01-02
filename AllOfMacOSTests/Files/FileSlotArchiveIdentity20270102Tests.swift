import Darwin
import XCTest
@testable import AOMCore

final class FileSlotArchiveIdentity20270102Tests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testSameSizeEditWithRestoredMtimeDoesNotAuthorizeOverwrite() throws {
        let root = try folder(), target = root.appendingPathComponent("file")
        let oldTime = Date(timeIntervalSince1970: 1_000_000_000)
        try Data("aaa".utf8).write(to: target)
        try FileManager.default.setAttributes([.modificationDate: oldTime], ofItemAtPath: target.path)
        let slot = AOMFileSlot(target)
        let stage = slot.staged()
        try Data("new".utf8).write(to: stage)
        let update = try FileHandle(forWritingTo: target)
        try update.write(contentsOf: Data("bbb".utf8))
        try update.close()
        try FileManager.default.setAttributes([.modificationDate: oldTime], ofItemAtPath: target.path)
        let before = try XCTUnwrap(slot.stamp), after = try XCTUnwrap(AOMFileSlot(target).stamp)
        XCTAssertEqual(before.file, after.file)
        XCTAssertEqual(before.size, after.size)
        XCTAssertEqual(before.seconds, after.seconds)
        XCTAssertEqual(before.nanoseconds, after.nanoseconds)
        try XCTSkipIf(before.changedSeconds == after.changedSeconds && before.changedNanos == after.changedNanos,
                      "This fixture's filesystem cannot distinguish the two change timestamps.")
        XCTAssertThrowsError(try slot.publish(stage))
        XCTAssertEqual(try Data(contentsOf: target), Data("bbb".utf8))
        XCTAssertEqual(try Data(contentsOf: stage), Data("new".utf8))
    }

    func testArchiveOpenerRefusesAChangedPathWithoutFollowingLinksOrWaitingOnPipes() throws {
        let root = try folder(), source = root.appendingPathComponent("source"), alternate = root.appendingPathComponent("other")
        try Data("aaa".utf8).write(to: source)
        try Data("bbb".utf8).write(to: alternate)
        let expected = try XCTUnwrap(AOMFileSlot(source).stamp)
        let file = try AOMArchive.openPackedRegular(source, expected: expected)
        XCTAssertEqual(try file.readToEnd(), Data("aaa".utf8))
        try file.close()

        try FileManager.default.removeItem(at: source)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: alternate)
        XCTAssertThrowsError(try AOMArchive.openPackedRegular(source, expected: expected))
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(mkfifo(source.path, 0o600), 0)
        XCTAssertThrowsError(try AOMArchive.openPackedRegular(source, expected: expected))
    }

    func testReplacingArchiveInputWhilePackingCannotPublishTheOldDescriptorAsTheNewFile() throws {
        let root = try folder(), input = root.appendingPathComponent("input"), output = root.appendingPathComponent("output.zip")
        try Data(repeating: 1, count: 1 << 20).write(to: input)
        try Data("old archive".utf8).write(to: output)
        var replaced = false
        XCTAssertThrowsError(try AOMArchive.create([input], format: .zip, to: output, report: { progress in
            guard progress.verb == "Packing", let part = progress.part, part > 0, !replaced else { return }
            do {
                try Data(repeating: 2, count: 1 << 20).write(to: input, options: .atomic)
                replaced = true
            } catch { XCTFail("Could not replace fixture: \(error)") }
        }))
        XCTAssertTrue(replaced)
        XCTAssertEqual(try Data(contentsOf: output), Data("old archive".utf8))
    }
}
