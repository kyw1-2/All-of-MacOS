import XCTest
@testable import AOMCore

final class AOM920ArchiveTests: XCTestCase {
    func testZip64LocatorAtSignedLimitThrows() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var bytes = Data([0x50, 0x4b, 0x06, 0x07, 0, 0, 0, 0])
        bytes.append(contentsOf: [255, 255, 255, 255, 255, 255, 255, 127, 1, 0, 0, 0])
        bytes.append(contentsOf: [0x50, 0x4b, 0x05, 0x06])
        bytes.append(Data(count: 18))
        try bytes.write(to: url)
        XCTAssertThrowsError(try ZipArchive.entries(of: url))
    }
}

extension AOM920ArchiveTests {
    func testArchiveCannotReplaceAnExplicitInput() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Report.zip")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: url)
        XCTAssertThrowsError(try AOMArchive.create([url], format: .zip, to: url, over: AOMFileSlot(url)))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}

extension AOM920ArchiveTests {
    func testCombiningMarkCannotConcealAPathSeparator() {
        let path = String(decoding: [46, 46, 47, 0xcc, 0x81, 120], as: UTF8.self)
        XCTAssertNil(AOMArchive.safeRelativePath(path))
        XCTAssertNil(ZipArchive.safeComponents(path))
        XCTAssertFalse(AOMArchive.linkStaysInside(path, from: []))
        XCTAssertFalse(AOMArchive.linkStaysInside("/\u{301}x", from: ["folder"]))
        XCTAssertEqual(ZipArchive.safeComponents("한/\u{301}x"), ["한", "\u{301}x"])
    }
}

extension AOM920ArchiveTests {
    func testRememberedArchiveFolderCannotBecomeALink() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        var known = Set<String>()
        let dir = try XCTUnwrap(AOMArchive.makeFolders(["docs"], in: root, mark: nil, known: &known))
        let other = root.appendingPathComponent("other")
        try fm.moveItem(at: dir, to: other)
        try fm.createSymbolicLink(at: dir, withDestinationURL: other)
        XCTAssertNil(AOMArchive.makeFolders(["docs", "sub"], in: root, mark: nil, known: &known))
        XCTAssertFalse(fm.fileExists(atPath: other.appendingPathComponent("sub").path))
    }

    func testCancelledExtractionKeepsAReplacementAtThePartialPath() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let input = root.appendingPathComponent("input"), zip = root.appendingPathComponent("input.zip")
        let output = root.appendingPathComponent("out"), target = output.appendingPathComponent("input")
        try Data(repeating: 7, count: 4096).write(to: input)
        try AOMArchive.create([input], format: .zip, to: zip)
        var stopped = false
        let result = AOMArchive.unpack(zip, to: output, isCancelled: { stopped }) { _ in
            guard !stopped, fm.fileExists(atPath: target.path) else { return }
            do { try Data([9]).write(to: target, options: .atomic); stopped = true } catch { XCTFail(error.localizedDescription) }
        }
        XCTAssertEqual(result.problem, .cancelled)
        XCTAssertEqual(try Data(contentsOf: target), Data([9]))
    }
}

extension AOM920ArchiveTests {
    func testSelectiveZipNeverPublishesOrDeletesASubstitutedTemporary() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let input = root.appendingPathComponent("input"), zip = root.appendingPathComponent("test.zip")
        try Data(repeating: 7, count: 4096).write(to: input)
        try AOMArchive.create([input], format: .zip, to: zip)
        let entries = try ZipArchive.entries(of: zip)
        let out = root.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: false)
        var replaced: URL?
        let result = ZipArchive.extract(entries, from: zip, into: out, report: { _ in
            guard replaced == nil else { return }
            do {
                let files = try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
                if let partial = files.first(where: { $0.lastPathComponent.hasPrefix(".aom-unzip-") }) {
                    try Data([9]).write(to: partial, options: .atomic)
                    replaced = partial
                }
            } catch { XCTFail(error.localizedDescription) }
        })
        XCTAssertTrue(result.written.isEmpty)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(replaced)), Data([9]))
    }
}
