@testable import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4: Korean file names that arrive whole.
final class WholeFileNamesTests: XCTestCase {
    private var folder: URL!
    private let korean = "한글 보고서.txt"
    private var pieces: String { korean.decomposedStringWithCanonicalMapping }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("aom-names-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A file named in just these bytes.
    @discardableResult
    private func file(_ name: String, in place: String? = nil, _ text: String = "x") throws -> String {
        let path = "\(place ?? folder.path)/\(name)"
        let descriptor = open(path, O_CREAT | O_WRONLY, 0o644)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        _ = text.withCString { Darwin.write(descriptor, $0, strlen($0)) }
        close(descriptor)
        return path
    }

    // MARK: Names

    func testNamesForWindows() {
        XCTAssertTrue(WindowsNames.isInPieces(pieces))
        XCTAssertFalse(WindowsNames.isInPieces(korean))
        XCTAssertFalse(WindowsNames.isInPieces("report.pdf"))
        XCTAssertTrue(WindowsNames.safe(pieces).unicodeScalars.elementsEqual(korean.unicodeScalars))
        XCTAssertEqual(WindowsNames.safe("2026:12:24 회의?.txt"), "2026-12-24 회의_.txt")
        XCTAssertEqual(WindowsNames.safe("끝에 점..."), "끝에 점")
        XCTAssertEqual(WindowsNames.safe("con.txt"), "con_.txt")
        XCTAssertEqual(WindowsNames.safe("NUL"), "NUL_")
        XCTAssertEqual(WindowsNames.safe("console.txt"), "console.txt")
        XCTAssertEqual(WindowsNames.safe(" . "), "_")
        XCTAssertEqual(WindowsNames.safe("..."), "_")
    }

    func testPathsForWindows() {
        var taken = Set<String>()
        XCTAssertEqual(WindowsNames.path("Folder/A.txt", taken: &taken), "Folder/A.txt")
        XCTAssertEqual(WindowsNames.path("Folder/a.txt", taken: &taken), "Folder/a 2.txt")
        XCTAssertEqual(WindowsNames.path("Folder/a?.txt", taken: &taken), "Folder/a_.txt")
        XCTAssertEqual(WindowsNames.path("Folder", isDirectory: true, taken: &taken), "Folder")
        XCTAssertEqual(WindowsNames.path("Folder/.gitignore", taken: &taken), "Folder/.gitignore")
        for left in ["Folder/.DS_Store", "Folder/._A.txt", "__MACOSX/x"] { XCTAssertNil(WindowsNames.path(left, taken: &taken), left) }
    }

    func testWhichNewFilesAreLookedAt() {
        let folders = ["/Users/a/Desktop", "/Users/a/Downloads"]
        func concerns(_ path: String) -> Bool { NewFileNamePolicy.concerns(path, folders: folders) }
        XCTAssertTrue(concerns("/Users/a/Desktop/한글.pdf"))
        XCTAssertTrue(concerns("/Users/a/Downloads/수업/자료.pdf"))
        XCTAssertTrue(concerns("/Users/a/Downloads/앱.app"), "a package's own name")
        for path in ["/Users/a/Desktop/.숨김", "/Users/a/Desktop/앱.app/Contents/한글.txt", "/Users/a/Downloads/한글.pdf.crdownload",
                     "/Users/a/Downloads/x/.git/한글", "/Users/a/Desktop2/한글.pdf", "/Users/a/Desktop"] { XCTAssertFalse(concerns(path), path) }
    }

    // MARK: On the disk

    func testAFileGetsItsNameInOnePiece() throws {
        let path = try file(pieces, "내용")
        XCTAssertEqual(WholeFileNames.storedName(path).map(WindowsNames.isInPieces), true)
        XCTAssertEqual(WholeFileNames.repair(path), .renamed)
        XCTAssertEqual(WholeFileNames.storedName(path)?.unicodeScalars.elementsEqual(korean.unicodeScalars), true)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "내용")
        XCTAssertEqual(WholeFileNames.repair(path), .wasWhole)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
        guard case .failed = WholeFileNames.repair(path + "x") else { return XCTFail("nothing there") }
    }

    func testAFolderAndEverythingInIt() throws {
        let outer = "\(folder.path)/\("바깥".decomposedStringWithCanonicalMapping)", inner = "\(outer)/\("안쪽".decomposedStringWithCanonicalMapping)"
        XCTAssertEqual(mkdir(outer, 0o755), 0)
        XCTAssertEqual(mkdir(inner, 0o755), 0)
        try file(pieces, in: inner)
        try file("plain.txt", in: outer)
        let result = WholeFileNames.repair([URL(fileURLWithPath: outer)])
        XCTAssertEqual(result.renamed, 3)
        XCTAssertEqual(result.failures, [])
        for path in [outer, inner, "\(inner)/\(korean)"] {
            XCTAssertEqual(WholeFileNames.storedName(path).map(WindowsNames.isInPieces), false, path)
        }
    }

    func testTwoByteDistinctNamesNeverCountAsOneEvenWhenCanonicallyEqual() {
        let from = "한글.txt".decomposedStringWithCanonicalMapping
        let to = "한글.txt".precomposedStringWithCanonicalMapping
        XCTAssertEqual(from, to)
        XCTAssertTrue(WholeFileNames.hasSingleSpelling([from, "other.txt"], from: from, to: to))
        XCTAssertFalse(WholeFileNames.hasSingleSpelling([from, to], from: from, to: to))
        XCTAssertFalse(WholeFileNames.hasSingleSpelling([to], from: from, to: to))
        XCTAssertFalse(WholeFileNames.hasSingleSpelling([], from: from, to: to))
    }

    func testSeparateHardLinkSpellingsAreNotRenamedOverOneAnother() throws {
        let original = try file(pieces, "내용")
        let whole = "\(folder.path)/\(korean)"
        // APFS normally aliases already-equivalent spellings; on a filesystem
        // that permits both entries, verify the two hard links are untouched.
        guard link(original, whole) == 0 else {
            throw XCTSkip("This filesystem does not permit both spellings")
        }
        guard case .failed = WholeFileNames.repair(original) else { return XCTFail("distinct hard link must not be replaced") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
        XCTAssertEqual(try String(contentsOfFile: original, encoding: .utf8), "내용")
        XCTAssertEqual(try String(contentsOfFile: whole, encoding: .utf8), "내용")
    }

    /// The names as they stand in the ZIP, with what says that they are UTF-8.
    private func names(in zip: URL) throws -> [(bytes: [UInt8], isUTF8: Bool)] {
        let data = [UInt8](try Data(contentsOf: zip))
        func number(_ at: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) } }
        var names: [(bytes: [UInt8], isUTF8: Bool)] = [], at = 0
        while at + 46 <= data.count {
            guard data[at...].starts(with: [0x50, 0x4B, 0x01, 0x02]) else { at += 1; continue }
            let length = number(at + 28, 2)
            names.append((Array(data[(at + 46)..<(at + 46 + length)]), number(at + 8, 2) & 0x800 != 0))
            at += 46 + length + number(at + 30, 2) + number(at + 32, 2)
        }
        return names
    }

    func testAZipForWindowsHoldsWholeNamesAndSaysSo() throws {
        let inside = "\(folder.path)/\("자료".decomposedStringWithCanonicalMapping)"
        XCTAssertEqual(mkdir(inside, 0o755), 0)
        try file(pieces, in: inside, "안녕")
        try file(".DS_Store", in: inside)
        try file("._숨김", in: inside)
        try file("plain.txt", in: inside)
        XCTAssertEqual(symlink("plain.txt", "\(inside)/link"), 0)
        let zip = folder.appendingPathComponent("out.zip")
        let left = try AOMArchive.create([URL(fileURLWithPath: inside)], format: .zip, forWindows: true, to: zip)
        XCTAssertEqual(left.count, 1, "the link is named")
        let names = try names(in: zip)
        XCTAssertEqual(Set(names.map { String(decoding: $0.bytes, as: UTF8.self) }), ["자료/", "자료/\(korean)", "자료/plain.txt"])
        for one in names {
            let text = String(decoding: one.bytes, as: UTF8.self)
            XCTAssertFalse(WindowsNames.isInPieces(text), text)
            XCTAssertTrue(one.isUTF8 || text.allSatisfy(\.isASCII), text)
        }
        let out = folder.appendingPathComponent("out")
        let result = try AOMArchive.extract(zip, to: out)
        XCTAssertEqual(result.skipped, [])
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("자료/\(korean)"), encoding: .utf8), "안녕")
    }
}
