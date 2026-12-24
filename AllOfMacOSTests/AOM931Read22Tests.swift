import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 22: archives, the Drop Shelf, the file panels and the capture strip.
@MainActor
final class AOM931Read22Tests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-read22-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done(), what)
    }

    // MARK: Archives

    /// A ZIP with one empty file, its name in the bytes given.
    private func zip(named name: [UInt8]) -> Data {
        func little(_ value: UInt32, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(value >> (8 * UInt32($0)) & 0xff) } }
        let length = UInt32(name.count), date: UInt32 = 0x5a21
        // As the parts come: signature, version, flag to time, date, checksum and sizes, name's length, the rest.
        let file: [[UInt8]] = [little(0x0403_4b50, 4), little(20, 2), little(0, 6), little(date, 2), little(0, 12), little(length, 2), little(0, 2), name]
        let entry: [[UInt8]] = [little(0x0201_4b50, 4), little(20, 2), little(20, 2), little(0, 6), little(date, 2), little(0, 12),
                                little(length, 2), little(0, 16), name]
        let entryLength = UInt32(entry.joined().count), fileLength = UInt32(file.joined().count)
        let end: [[UInt8]] = [little(0x0605_4b50, 4), little(0, 4), little(1, 2), little(1, 2), little(entryLength, 4), little(fileLength, 4), little(0, 2)]
        return Data((file + entry + end).joined())
    }

    func testAKoreanWindowsArchiveKeepsItsNames() throws {
        let root = try folder(), archive = root.appendingPathComponent("windows.zip"), out = root.appendingPathComponent("out", isDirectory: true)
        // "한글.txt" as Korean Windows writes it.
        try zip(named: [0xC7, 0xD1, 0xB1, 0xDB] + Array(".txt".utf8)).write(to: archive)
        XCTAssertEqual(try AOMArchive.list(archive).map(\.path), ["한글.txt"])
        let result = try AOMArchive.extract(archive, to: out)
        XCTAssertEqual(result.skipped, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["한글.txt"])
    }

    func testKoreanNamesGoInAndComeOutWhole() throws {
        let root = try folder(), whole = "한글 파일.txt", apart = whole.decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(whole.utf8), Array(apart.utf8))
        let source = root.appendingPathComponent(apart)
        try Data("x".utf8).write(to: source)
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("korean." + format.pathExtension)
            try AOMArchive.create([source], format: format, to: archive)
            XCTAssertEqual(try AOMArchive.list(archive).map { Array($0.path.utf8) }, [Array(whole.utf8)], format.title)
            if format == .zip {
                XCTAssertNotNil(try Data(contentsOf: archive).range(of: Data(whole.utf8)), "Windows shows the letters as they are stored")
            }
            let out = root.appendingPathComponent("out-" + format.rawValue, isDirectory: true)
            let result = try AOMArchive.extract(archive, to: out)
            XCTAssertEqual(result.written.count, 1, format.title)
            XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent(whole)), Data("x".utf8), format.title)
        }
    }

    func testAnUnpackedFileKeepsItsDate() throws {
        let root = try folder(), source = root.appendingPathComponent("old.txt"), date = Date(timeIntervalSince1970: 1_600_000_000)
        try Data("old".utf8).write(to: source)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("old." + format.pathExtension)
            let out = root.appendingPathComponent("out-" + format.rawValue, isDirectory: true)
            try AOMArchive.create([source], format: format, to: archive)
            _ = try AOMArchive.extract(archive, to: out)
            let kept = try FileManager.default.attributesOfItem(atPath: out.appendingPathComponent("old.txt").path)[.modificationDate] as? Date
            XCTAssertEqual(kept, date, format.title)
        }
    }

    func testAChosenFolderComesWithWhatIsInIt() {
        func entry(_ path: String, folder: Bool = false) -> AOMArchive.Entry { .init(path: path, size: 1, isDirectory: folder, encrypted: false) }
        let entries = [entry("a/", folder: true), entry("a/1.txt"), entry("a/b", folder: true), entry("a/b/2.txt"), entry("ab.txt"), entry("c/3.txt")]
        XCTAssertEqual(ArchiveToolModel.picked(["a/"], in: entries), ["a/", "a/1.txt", "a/b", "a/b/2.txt"])
        XCTAssertEqual(ArchiveToolModel.picked(["a/b", "ab.txt"], in: entries), ["a/b", "a/b/2.txt", "ab.txt"])
        XCTAssertEqual(ArchiveToolModel.picked(["c/3.txt"], in: entries), ["c/3.txt"])
    }
}
