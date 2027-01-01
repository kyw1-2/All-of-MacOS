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
