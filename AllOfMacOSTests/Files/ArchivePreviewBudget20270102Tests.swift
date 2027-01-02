import XCTest
import zlib
@testable import AOMCore

final class ArchivePreviewBudget20270102Tests: XCTestCase {
    private func header(_ name: String, size: Int, kind: Character = "0") -> [UInt8] {
        var block = [UInt8](repeating: 0, count: 512)
        func put(_ text: String, _ at: Int) {
            for (i, byte) in text.utf8.enumerated() { block[at + i] = byte }
        }
        put(name, 0)
        put("0000644", 100)
        put(String(format: "%011o", UInt32(size)), 124)
        put("ustar", 257)
        put(String(kind), 156)
        put("        ", 148)
        put(String(format: "%06o", UInt32(block.reduce(0) { $0 + Int($1) })) + "\0 ", 148)
        return block
    }

    private func write(_ bytes: [UInt8], ext: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ext)
        try Data(bytes).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func gzip(_ bytes: [UInt8]) throws -> URL {
        let raw = try (Data(bytes) as NSData).compressed(using: .zlib) as Data
        let crc = bytes.withUnsafeBufferPointer { UInt32(crc32(0, $0.baseAddress, uInt($0.count))) }
        let trailer = [crc.littleEndian, UInt32(bytes.count).littleEndian].flatMap { number in
            withUnsafeBytes(of: number) { Array($0) }
        }
        return try write([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3] + Array(raw) + trailer, ext: ".tar.gz")
    }

    func testDeadlineIsCheckedInsideACompressedMemberSkip() throws {
        let size = 1 << 20
        let data = header("large", size: size) + [UInt8](repeating: 65, count: size)
            + header("later", size: 0) + [UInt8](repeating: 0, count: 1024)
        let url = try gzip(data)
        var tick: TimeInterval = 0
        let partial = try ArchivePage.read(url, patience: 12, clock: { tick += 1; return tick })
        XCTAssertEqual(partial.rows.map(\.path), ["large"])
        XCTAssertTrue(partial.isUnfinished)
        XCTAssertTrue(partial.html(name: "test").contains("Partial list"))
        // Same file, unlimited synthetic time: no wall-clock scheduling dependency.
        let complete = try ArchivePage.read(url, patience: 1, clock: { 0 })
        XCTAssertEqual(complete.rows.map(\.path), ["large", "later"])
        XCTAssertFalse(complete.isUnfinished)
    }

    func testDeadlineAlsoAppliesBeforeAnyOrdinaryFileHeader() throws {
        let extensionHeader = header("pax", size: 0, kind: "g")
        let url = try gzip(Array(repeating: extensionHeader, count: 25).flatMap { $0 }
            + header("later", size: 0) + [UInt8](repeating: 0, count: 1024))
        var tick: TimeInterval = 0
        let partial = try ArchivePage.read(url, patience: 12, clock: { tick += 1; return tick })
        XCTAssertTrue(partial.rows.isEmpty)
        XCTAssertTrue(partial.isUnfinished)
        XCTAssertFalse(partial.html(name: "test").contains("Nothing is inside."))
        XCTAssertTrue(partial.html(name: "test").contains("No entries could be listed"))
    }

    func testTruncatedAndInvalidHeaderAreNotCompleteLists() throws {
        let valid = header("first", size: 0)
        let truncated = try write(valid, ext: ".tar")
        XCTAssertThrowsError(try ArchivePage.read(truncated))
        let corrupt = try write(valid + [UInt8](repeating: 1, count: 512), ext: ".tar")
        XCTAssertThrowsError(try ArchivePage.read(corrupt))
        let empty = try write([UInt8](repeating: 0, count: 1024), ext: ".tar")
        let complete = try ArchivePage.read(empty)
        XCTAssertTrue(complete.rows.isEmpty)
        XCTAssertFalse(complete.isUnfinished)
    }
}
