import XCTest
@testable import AOMCore

final class ArchiveWindowsNames20270102Tests: XCTestCase {
    func testAllocatorDoesNotConflateFileDirectoryOrCanonicalAliases() {
        var names = WindowsNames.ArchivePaths()
        XCTAssertEqual(names.path("Report", isDirectory: false, selection: 0), "Report")
        XCTAssertEqual(names.path("report/note.txt", isDirectory: false, selection: 1), "report 2/note.txt")
        XCTAssertEqual(names.path("report", isDirectory: true, selection: 1), "report 2")
        XCTAssertEqual(names.path("report/Note.txt", isDirectory: false, selection: 1), "report 2/Note 2.txt")
        XCTAssertEqual(names.path("report", isDirectory: true, selection: 2), "report 3")
        XCTAssertEqual(names.path("report/note.txt", isDirectory: false, selection: 2), "report 3/note.txt")

        let a = "한글", b = a.decomposedStringWithCanonicalMapping
        XCTAssertEqual(names.path("root/\(a)", isDirectory: true, selection: 3), "root/\(a)")
        XCTAssertEqual(names.path("root/\(b)/child", isDirectory: false, selection: 3), "root/\(a) 2/child")
        XCTAssertEqual(names.path("root/\(a)/child", isDirectory: false, selection: 3), "root/\(a)/child")
    }

    func testZipForWindowsPreservesConflictingSelectedRootsAndRestoresEveryFile() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let first = root.appendingPathComponent("one/Report")
        let second = root.appendingPathComponent("two/report")
        let third = root.appendingPathComponent("three/report")
        try fm.createDirectory(at: first.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: second, withIntermediateDirectories: true)
        try fm.createDirectory(at: third, withIntermediateDirectories: true)
        try Data("file".utf8).write(to: first)
        try Data("two".utf8).write(to: second.appendingPathComponent("note.txt"))
        try Data("three".utf8).write(to: third.appendingPathComponent("note.txt"))

        let zip = root.appendingPathComponent("export.zip")
        let skipped = try AOMArchive.create([first, second, third], format: .zip, forWindows: true, to: zip)
        XCTAssertTrue(skipped.isEmpty)
        let out = root.appendingPathComponent("out")
        let extracted = try AOMArchive.extract(zip, to: out)
        XCTAssertTrue(extracted.skipped.isEmpty)
        for (path, contents) in [("Report", "file"), ("report 2/note.txt", "two"), ("report 3/note.txt", "three")] {
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(path), encoding: .utf8), contents)
        }
    }
}
