import XCTest
@testable import AOMCore

final class SelectiveZIPDescriptor20270102Tests: XCTestCase {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testChosenRootSubstitutionInProgressDoesNotRedirectExtraction() throws {
        let fm = FileManager.default, root = try scratch()
        let input = root.appendingPathComponent("sample"), zip = root.appendingPathComponent("sample.zip")
        let destination = root.appendingPathComponent("out", isDirectory: true)
        let moved = root.appendingPathComponent("original", isDirectory: true)
        let substitute = root.appendingPathComponent("elsewhere", isDirectory: true)
        try Data([1, 2, 3]).write(to: input)
        try AOMArchive.create([input], format: .zip, to: zip)
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        try fm.createDirectory(at: substitute, withIntermediateDirectories: false)
        var swapped = false
        let result = ZipArchive.extract(try ZipArchive.entries(of: zip), from: zip, into: destination, report: { _ in
            guard !swapped else { return }
            do {
                try fm.moveItem(at: destination, to: moved)
                try fm.createSymbolicLink(at: destination, withDestinationURL: substitute)
                swapped = true
            } catch { XCTFail(error.localizedDescription) }
        })
        XCTAssertTrue(swapped)
        XCTAssertTrue(result.written.isEmpty)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: substitute.path).isEmpty)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: moved.path).isEmpty)
    }

    func testQuarantineComesFromTheArchiveActuallyOpenedThroughALink() throws {
        let fm = FileManager.default, root = try scratch()
        let input = root.appendingPathComponent("sample"), zip = root.appendingPathComponent("sample.zip")
        let link = root.appendingPathComponent("link.zip"), out = root.appendingPathComponent("out", isDirectory: true)
        try Data([3, 4, 5]).write(to: input)
        try AOMArchive.create([input], format: .zip, to: zip)
        let original = Data("00c3;65f0a1b2;Safari;".utf8)
        guard AOMQuarantine.apply(original, to: zip), let mark = AOMQuarantine.mark(of: zip) else {
            throw XCTSkip("Temporary volume doesn't support quarantine attributes")
        }
        try fm.createSymbolicLink(at: link, withDestinationURL: zip)
        try fm.createDirectory(at: out, withIntermediateDirectories: false)
        let result = ZipArchive.extract(try ZipArchive.entries(of: link), from: link, into: out)
        XCTAssertTrue(result.failures.isEmpty)
        let file = try XCTUnwrap(result.written.first)
        XCTAssertEqual(AOMQuarantine.mark(of: file), mark)
    }
}
