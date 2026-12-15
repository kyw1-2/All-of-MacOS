import AOMCore
import Foundation
import XCTest

final class RemoteSyncLocalRootTests: XCTestCase {
    private func withFolders(_ body: (URL, URL) throws -> Void) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let chosen = base.appendingPathComponent("Sync", isDirectory: true)
        let sibling = base.appendingPathComponent("Sync sibling", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: chosen, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: base) }
        try files.createDirectory(at: sibling, withIntermediateDirectories: false)
        try body(chosen, sibling)
    }

    func testSyncRefusesLocalOutsideFolder() throws {
        try withFolders { folder, sibling in
            let link = folder.appendingPathComponent("shortcut")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: sibling)
            let root = try RemoteSyncLocalRoot(folder)
            XCTAssertThrowsError(try root.file("shortcut/document.txt", mayBeMissing: true))
            XCTAssertThrowsError(try root.file(sibling.appendingPathComponent("document.txt").path, mayBeMissing: true))
            XCTAssertEqual(try root.file("nested/document.txt", mayBeMissing: true).path,
                           root.folder.appendingPathComponent("nested/document.txt").path)
        }
    }

    func testCaseInsensitiveVolumeDoesNotMergeDifferentWireSpellings() {
        let paths = ["Work/a", "work/b", "Name", "name", "same/path"]
        XCTAssertEqual(RemoteSyncLocalRoot.ambiguousNames(paths, caseSensitive: false),
                       ["Work/a", "work/b", "Name", "name"])
        XCTAssertTrue(RemoteSyncLocalRoot.ambiguousNames(paths, caseSensitive: true).isEmpty)
        let composed = "Café/a"
        let decomposed = "Cafe\u{301}/b"
        XCTAssertEqual(RemoteSyncLocalRoot.ambiguousNames([composed, decomposed], caseSensitive: true),
                       [composed, decomposed])
        XCTAssertFalse(RemoteSyncLocalRoot.includesInPreview("photos/.local/file"))
        XCTAssertFalse(RemoteSyncLocalRoot.includesInPreview(".private"))
        XCTAssertTrue(RemoteSyncLocalRoot.includesInPreview("photos/file"))
    }

    func testDownloadRechecksParentBeforeFinalWrite() throws {
        try withFolders { folder, sibling in
            let files = FileManager.default
            let subfolder = folder.appendingPathComponent("nested")
            try files.createDirectory(at: subfolder, withIntermediateDirectories: false)
            let root = try RemoteSyncLocalRoot(folder)
            XCTAssertNoThrow(try root.matchingFile("nested/report", expected: nil))

            let report = sibling.appendingPathComponent("report")
            let staged = sibling.appendingPathComponent("stage")
            try Data([1]).write(to: report)
            try Data([2]).write(to: staged)
            try files.removeItem(at: subfolder)
            try files.createSymbolicLink(at: subfolder, withDestinationURL: sibling)

            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: "nested/report", expected: nil))
            XCTAssertEqual(try Data(contentsOf: report), Data([1]))
            XCTAssertEqual(try Data(contentsOf: staged), Data([2]))
        }
    }

    func testSyncRejectsDanglingAndInRootLinks() throws {
        try withFolders { folder, _ in
            let files = FileManager.default
            let file = folder.appendingPathComponent("regular")
            try Data([1]).write(to: file)
            try files.createSymbolicLink(at: folder.appendingPathComponent("internal"), withDestinationURL: file)
            try files.createSymbolicLink(at: folder.appendingPathComponent("dangling"),
                                         withDestinationURL: folder.appendingPathComponent("not-present"))
            let root = try RemoteSyncLocalRoot(folder)
            XCTAssertThrowsError(try root.file("internal"))
            XCTAssertThrowsError(try root.file("dangling", mayBeMissing: true))
            XCTAssertNoThrow(try root.file("regular"))
        }
    }

    func testSyncRequiresNewPreviewIfDirectoryWasReplaced() throws {
        try withFolders { folder, sibling in
            let files = FileManager.default
            let root = try RemoteSyncLocalRoot(folder)
            try files.moveItem(at: folder, to: sibling.appendingPathComponent("previous"))
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            XCTAssertThrowsError(try root.file("next.txt", mayBeMissing: true))
            XCTAssertNotEqual(try RemoteSyncLocalRoot(folder).baselineIdentity, root.baselineIdentity)
        }
    }

    func testAtomicDownloadCommitRechecksTheDestination() throws {
        try withFolders { folder, sibling in
            let root = try RemoteSyncLocalRoot(folder)
            let staged = sibling.appendingPathComponent("download")
            try Data([2]).write(to: staged)
            let document = folder.appendingPathComponent("document")
            try Data([1]).write(to: document)
            let original = FileSyncPlanner.Entry(size: 1, modified: try document.resourceValues(
                forKeys: [.contentModificationDateKey]).contentModificationDate)
            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: "document", expected: nil))
            XCTAssertEqual(try Data(contentsOf: document), Data([1]))
            XCTAssertNoThrow(try root.commitDownload(staged, relativePath: "document", expected: original))
            XCTAssertEqual(try Data(contentsOf: document), Data([2]))
            XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))

            try Data([3]).write(to: staged)
            let link = folder.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: document)
            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: "link", expected: nil))
            XCTAssertEqual(try Data(contentsOf: document), Data([2]))
            XCTAssertEqual(try Data(contentsOf: staged), Data([3]))
        }
    }
}
