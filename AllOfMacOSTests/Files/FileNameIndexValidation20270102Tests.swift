import Foundation
import XCTest
@testable import AOMCore

final class FileNameIndexValidation20270102Tests: XCTestCase {
    /// Same binary layout as the index writer, all paths invented in memory.
    private func bytes(_ folders: [FileNameIndex.Folder], _ names: Data, count: UInt64 = 5, closed: UInt64 = 0) -> Data {
        var data = Data("AOMNAME1".utf8)
        let fields: [UInt64] = [7, 1_700_000_000, count, closed, UInt64(folders.count), UInt64(names.count)]
        for value in fields {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        folders.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(names)
        return data
    }

    func testLengthCorrectMalformedCachesAreRejectedBeforeSearch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let rootNames = Data("docs/twin/note\0".utf8)
        let docsNames = Data("report.txt\0".utf8)
        let twinNames = Data("x\0".utf8)
        let names = rootNames + docsNames + twinNames
        let folders: [FileNameIndex.Folder] = [
            .init(start: 0, parent: FileNameIndex.none, name: 0),
            .init(start: UInt32(rootNames.count), parent: 0, name: 0),
            .init(start: UInt32(rootNames.count + docsNames.count), parent: 0, name: 5)
        ]
        try bytes(folders, names).write(to: url)
        let valid = try XCTUnwrap(FileNameIndex(contentsOf: url))
        XCTAssertEqual(valid.search(try XCTUnwrap(FileNameTerm("report"))).hits.first?.path, "/docs/report.txt")
        let variants: [(String, Data)] = [
            ("integer overflow", bytes(folders, names, count: .max)),
            ("closed count overflow", bytes(folders, names, closed: .max)),
            ("unterminated final name", bytes(folders, Data(names.dropLast()) + Data([120]))),
            ("row starts within name", bytes([folders[0], .init(start: folders[1].start + 1, parent: 0, name: 0), folders[2]], names)),
            ("folder name belongs to different directory", bytes([folders[0], .init(start: folders[1].start, parent: 0, name: folders[1].start), folders[2]], names)),
            ("folder actually points to a file", bytes([folders[0], .init(start: folders[1].start, parent: 0, name: 10), folders[2]], names)),
            ("duplicate child name offset", bytes([folders[0], folders[1], .init(start: folders[2].start, parent: 0, name: 0)], names))
        ]
        for (label, damaged) in variants {
            try damaged.write(to: url, options: .atomic)
            XCTAssertNil(FileNameIndex(contentsOf: url), label)
        }
    }

    func testQuerySeparatorsAndUnterminatedInternalSnapshotNeverCrossNames() throws {
        XCTAssertNil(FileNameTerm("alpha\0beta"))
        let term = try XCTUnwrap(FileNameTerm("docs/\u{0301}x"))
        XCTAssertEqual(term.path, "docs/")
        XCTAssertEqual(String(decoding: term.words[0].spellings[0], as: UTF8.self), "\u{0301}x")
        let partial = FileNameIndex(root: "", folders: [.init(start: 0, parent: FileNameIndex.none, name: 0)],
                                    names: Data("report".utf8), event: 0, made: .distantPast, count: 1, closed: 0)
        XCTAssertTrue(partial.search(try XCTUnwrap(FileNameTerm("report")), readers: 1).hits.isEmpty)
    }
}
