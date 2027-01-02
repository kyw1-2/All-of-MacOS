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

    func testAnotherItemAtTheNameIsNotReplacedButATagOrALookStopsNothing() throws {
        let root = try folder(), target = root.appendingPathComponent("file")
        try Data("aaa".utf8).write(to: target)
        let slot = AOMFileSlot(target)
        // What opening, tagging or Spotlight does: the change time moves, the file doesn't.
        XCTAssertEqual(chmod(target.path, 0o600), 0)
        XCTAssertEqual(slot.stamp, AOMFileSlot(target).stamp)
        let stage = slot.staged()
        try Data("new".utf8).write(to: stage)
        try slot.publish(stage)
        XCTAssertEqual(try Data(contentsOf: target), Data("new".utf8))

        let second = AOMFileSlot(target), other = second.staged()
        try Data("two".utf8).write(to: other)
        try FileManager.default.removeItem(at: target)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: root.appendingPathComponent("gone"))
        XCTAssertThrowsError(try second.publish(other))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: target.path), root.appendingPathComponent("gone").path)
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

    func testAFileThatGrowsOrIsSavedAgainWhilePackingStopsNoArchive() throws {
        for saves in [false, true] {
            let root = try folder(), input = root.appendingPathComponent("input.log"), output = root.appendingPathComponent("output.zip")
            try Data(repeating: 1, count: 1 << 20).write(to: input)
            var touched = false
            try AOMArchive.create([input], format: .zip, to: output, report: { progress in
                guard progress.verb == "Packing", let part = progress.part, part > 0, !touched else { return }
                touched = true
                do {
                    if saves {
                        try Data(repeating: 2, count: 1 << 20).write(to: input, options: .atomic)
                    } else {
                        let log = try FileHandle(forWritingTo: input)
                        try log.seekToEnd()
                        try log.write(contentsOf: Data("one more line".utf8))
                        try log.close()
                    }
                } catch { XCTFail("Could not change the fixture: \(error)") }
            })
            XCTAssertTrue(touched)
            XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        }
    }
}
