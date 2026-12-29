import AOMCore
import XCTest

final class ArchiveCommit913Tests: XCTestCase {
    private func files(bytes: Int) throws -> (source: URL, output: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("문서📘.txt")
        let output = folder.appendingPathComponent("old.zip")
        try Data(repeating: 65, count: bytes).write(to: source)
        try Data("old".utf8).write(to: output)
        return (source, output)
    }

    private func checkOriginal(_ url: URL) throws {
        XCTAssertEqual(try Data(contentsOf: url), Data("old".utf8))
        let contents = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertEqual(contents.sorted(), ["문서📘.txt", "old.zip"].sorted())
    }

    func testStopAfterLastArchiveWriteKeepsExistingDestination() throws {
        let pair = try files(bytes: 20)
        var reports = 0
        XCTAssertThrowsError(try AOMArchive.create([pair.source], format: .zip, to: pair.output,
                                                   isCancelled: { reports == 2 }, report: { progress in
            if progress.verb == "Packing" { reports += 1 }
        })) { error in
            guard case AOMArchive.Failure.cancelled = error else { return XCTFail("Wrong failure") }
        }
        XCTAssertEqual(reports, 2)
        try checkOriginal(pair.output)
    }

    func testAFileOnlyTouchedDuringPackingDoesNotFailTheArchive() throws {
        let pair = try files(bytes: 1_048_576)
        var reports = 0
        _ = try AOMArchive.create([pair.source], format: .zip, to: pair.output, report: { progress in
            guard progress.verb == "Packing" else { return }
            reports += 1
            if reports == 2 {
                try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: pair.source.path)
            }
        })
        XCTAssertGreaterThan(reports, 1)
        XCTAssertNotEqual(try Data(contentsOf: pair.output), Data("old".utf8))
    }

    func testSourceTruncatedDuringPackingCannotPublishAPaddedArchive() throws {
        let pair = try files(bytes: 1_048_576)
        let writer = try FileHandle(forWritingTo: pair.source)
        defer { try? writer.close() }
        var reports = 0
        XCTAssertThrowsError(try AOMArchive.create([pair.source], format: .zip, to: pair.output, report: { progress in
            guard progress.verb == "Packing" else { return }
            reports += 1
            if reports == 2 {
                do { try writer.truncate(atOffset: 262_144) }
                catch { XCTFail("Could not change fixture") }
            }
        }))
        XCTAssertEqual(reports, 2)
        try checkOriginal(pair.output)
    }
}
