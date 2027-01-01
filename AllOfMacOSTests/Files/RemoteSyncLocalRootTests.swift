@testable import AOMCore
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

            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: "nested/report", expected: nil,
                                                         reviewedVersion: nil))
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
            let version = try preview(root, "document", in: folder)
            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: "document", expected: nil,
                                                         reviewedVersion: nil))
            XCTAssertEqual(try Data(contentsOf: document), Data([1]))
            let dated = Date(timeIntervalSince1970: 1_600_000_000.123_456)
            try FileManager.default.setAttributes([.modificationDate: dated], ofItemAtPath: staged.path)
            let landed = try root.commitDownload(staged, relativePath: "document", expected: original, reviewedVersion: version)
            XCTAssertEqual(landed.size, 1)
            // A URL of its own: `document` keeps the date it was asked for before.
            let there = try URL(fileURLWithPath: document.path).resourceValues(forKeys: [.contentModificationDateKey])
            XCTAssertEqual(landed.modified, there.contentModificationDate, "a sync remembers the very version it put there")
            XCTAssertEqual(try XCTUnwrap(landed.modified).timeIntervalSince(dated), 0, accuracy: 0.001)
            XCTAssertEqual(try Data(contentsOf: document), Data([2]))
            XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))

            try Data([3]).write(to: staged)
            let link = folder.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: document)
            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: "link", expected: nil,
                                                         reviewedVersion: nil))
            XCTAssertEqual(try Data(contentsOf: document), Data([2]))
            XCTAssertEqual(try Data(contentsOf: staged), Data([3]))
        }
    }

    func testDownloadRequiresTheReviewedFileEvenAtEqualSizeAndTime() throws {
        try withFolders { folder, sibling in
            let first = folder.appendingPathComponent("first")
            let second = folder.appendingPathComponent("second")
            let modified = Date(timeIntervalSince1970: 1_600_000_000)
            try Data([1]).write(to: first)
            try Data([2]).write(to: second)
            for url in [first, second] {
                try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            }
            let root = try RemoteSyncLocalRoot(folder)
            let entry = FileSyncPlanner.Entry(size: 1, modified: modified)
            let firstVersion = try preview(root, "first", in: folder)
            let secondVersion = try preview(root, "second", in: folder)
            XCTAssertNotEqual(firstVersion, secondVersion)
            let staged = sibling.appendingPathComponent("download")
            let newBytes = Data([9, 8, 7, 6])
            try newBytes.write(to: staged)
            let unapproved: [RemoteSyncLocalRoot.FileVersion?] = [secondVersion, nil]
            for version in unapproved {
                XCTAssertThrowsError(try root.checkDownloadDestination("first", expected: entry, reviewedVersion: version))
                XCTAssertThrowsError(try root.commitDownload(staged, relativePath: "first", expected: entry,
                                                             reviewedVersion: version))
                XCTAssertEqual(try Data(contentsOf: first), Data([1]))
                XCTAssertEqual(try Data(contentsOf: second), Data([2]))
                XCTAssertEqual(try Data(contentsOf: staged), newBytes)
            }
            try root.checkDownloadDestination("first", expected: entry, reviewedVersion: firstVersion)
            try root.commitDownload(staged, relativePath: "first", expected: entry, reviewedVersion: firstVersion)
            XCTAssertEqual(try Data(contentsOf: first), newBytes)
        }
    }

    func testDownloadToNewPathRequiresConsistentAbsenceAndCreatesOnlyOnce() throws {
        try withFolders { folder, sibling in
            let root = try RemoteSyncLocalRoot(folder)
            let other = folder.appendingPathComponent("other")
            try Data([1]).write(to: other)
            let otherVersion = try preview(root, "other", in: folder)
            let staged = sibling.appendingPathComponent("download")
            try Data([2]).write(to: staged)
            let path = "nested/new"
            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: path, expected: nil,
                                                         reviewedVersion: otherVersion))
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("nested").path))
            try root.checkDownloadDestination(path, expected: nil, reviewedVersion: nil)
            try root.commitDownload(staged, relativePath: path, expected: nil, reviewedVersion: nil)
            XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
            try Data([3]).write(to: staged)
            XCTAssertThrowsError(try root.commitDownload(staged, relativePath: path, expected: nil,
                                                         reviewedVersion: nil))
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(path)), Data([2]))
            XCTAssertEqual(try Data(contentsOf: staged), Data([3]))
        }
    }

    private func preview(_ root: RemoteSyncLocalRoot, _ path: String, in folder: URL) throws -> RemoteSyncLocalRoot.FileVersion {
        let url = folder.appendingPathComponent(path)
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let entry = FileSyncPlanner.Entry(size: Int64(try XCTUnwrap(values.fileSize)), modified: values.contentModificationDate)
        return try XCTUnwrap(root.previewVersions([path: entry])[path])
    }

    func testUploadUsesPrivateBytesAndRejectsAReplacedReviewedFile() throws {
        try withFolders { folder, sibling in
            let files = FileManager.default
            let report = folder.appendingPathComponent("report")
            try Data([1]).write(to: report)
            let root = try RemoteSyncLocalRoot(folder)
            let version = try preview(root, "report", in: folder)
            let snapshot = try root.snapshotForUpload("report", expected: version)
            defer { withExtendedLifetime(snapshot) {} }
            let modified = try report.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            try files.moveItem(at: report, to: sibling.appendingPathComponent("old"))
            try Data([2]).write(to: report)
            try files.setAttributes([.modificationDate: try XCTUnwrap(modified)], ofItemAtPath: report.path)
            XCTAssertThrowsError(try root.snapshotForUpload("report", expected: version))
            XCTAssertEqual(try Data(contentsOf: snapshot.file), Data([1]))
            XCTAssertEqual(try Data(contentsOf: report), Data([2]))
        }
    }

    func testFailedTrashRestoresTheSameFileAndLeavesNoRecoveryData() throws {
        try withFolders { folder, _ in
            let files = FileManager.default
            let report = folder.appendingPathComponent("report")
            try Data([8]).write(to: report)
            try files.setAttributes([.posixPermissions: 0o640], ofItemAtPath: report.path)
            let original = try files.attributesOfItem(atPath: report.path)
            let root = try RemoteSyncLocalRoot(folder)
            let version = try preview(root, "report", in: folder)
            XCTAssertThrowsError(try root.stageAndTrash("report", expected: version) { reference in
                let staged = try XCTUnwrap((reference as NSURL).filePathURL)
                XCTAssertFalse(files.fileExists(atPath: report.path))
                XCTAssertTrue(staged.deletingLastPathComponent().lastPathComponent.hasPrefix(".AOM Sync Recovery "))
                let stagedAttributes = try files.attributesOfItem(atPath: staged.path)
                XCTAssertEqual(stagedAttributes[.systemFileNumber] as? NSNumber, original[.systemFileNumber] as? NSNumber)
                XCTAssertEqual(try Data(contentsOf: staged), Data([8]))
                throw TestTrashFailure.unavailable
            }) { error in
                guard let failure = error as? RemoteSyncLocalRoot.Failure, case .trashRestored = failure else {
                    return XCTFail("Expected restored original, got \(error)")
                }
            }
            let restored = try files.attributesOfItem(atPath: report.path)
            XCTAssertEqual(restored[.systemFileNumber] as? NSNumber, original[.systemFileNumber] as? NSNumber)
            XCTAssertEqual(restored[.posixPermissions] as? NSNumber, original[.posixPermissions] as? NSNumber)
            XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path), ["report"])
        }
    }

    func testTrashFailureKeepsBothFilesIfOriginalPathWasReused() throws {
        try withFolders { folder, _ in
            let report = folder.appendingPathComponent("report")
            try Data([8]).write(to: report)
            let root = try RemoteSyncLocalRoot(folder)
            let version = try preview(root, "report", in: folder)
            XCTAssertThrowsError(try root.stageAndTrash("report", expected: version) { _ in
                try Data([9]).write(to: report)
                throw TestTrashFailure.unavailable
            }) { error in
                guard let failure = error as? RemoteSyncLocalRoot.Failure, case let .recovery(recovery) = failure else {
                    return XCTFail("Expected staged recovery, got \(error)")
                }
                do {
                    let preserved = try Data(contentsOf: recovery.appendingPathComponent("report"))
                    XCTAssertEqual(preserved, Data([8]))
                } catch {
                    XCTFail("Expected to read the staged original: \(error)")
                }
            }
            XCTAssertEqual(try Data(contentsOf: report), Data([9]))
        }
    }

    func testTrashFailureDoesNotRestoreIntoAChangedParent() throws {
        try withFolders { folder, sibling in
            let files = FileManager.default
            let parent = folder.appendingPathComponent("nested")
            try files.createDirectory(at: parent, withIntermediateDirectories: false)
            try Data([8]).write(to: parent.appendingPathComponent("report"))
            let root = try RemoteSyncLocalRoot(folder)
            let version = try preview(root, "nested/report", in: folder)
            let formerParent = sibling.appendingPathComponent("previous")
            XCTAssertThrowsError(try root.stageAndTrash("nested/report", expected: version) { _ in
                try files.moveItem(at: parent, to: formerParent)
                try files.createDirectory(at: parent, withIntermediateDirectories: false)
                throw TestTrashFailure.unavailable
            }) { error in
                guard let failure = error as? RemoteSyncLocalRoot.Failure, case let .recovery(recovery) = failure else {
                    return XCTFail("Expected staged recovery, got \(error)")
                }
                do {
                    let preserved = try Data(contentsOf: recovery.appendingPathComponent("report"))
                    XCTAssertEqual(preserved, Data([8]))
                } catch {
                    XCTFail("Expected to read the staged original: \(error)")
                }
            }
            XCTAssertTrue(try files.contentsOfDirectory(atPath: parent.path).isEmpty)
            XCTAssertTrue(try files.contentsOfDirectory(atPath: formerParent.path).isEmpty)
        }
    }

    private enum TestTrashFailure: Error { case unavailable }

}

extension RemoteSyncLocalRootTests {
    func testCombiningMarkCannotHideALocalSyncParent() throws {
        try withFolders { folder, sibling in
            let root = try RemoteSyncLocalRoot(folder)
            let file = sibling.appendingPathComponent("stage")
            try Data([5]).write(to: file)
            let path = "nested/\u{301}note"
            try root.commitDownload(file, relativePath: path, expected: nil, reviewedVersion: nil)
            XCTAssertEqual(try Data(contentsOf: root.file(path)), Data([5]))
            let link = folder.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("nested"))
            XCTAssertThrowsError(try root.file("alias/\u{301}note"))
        }
    }
}

extension RemoteSyncLocalRootTests {
    func testEmptyReplacementIsNotTheSyncReservation() throws {
        try withFolders { folder, _ in
            let directory = open(folder.path, O_RDONLY | O_DIRECTORY)
            XCTAssertGreaterThanOrEqual(directory, 0)
            defer { close(directory) }
            let url = folder.appendingPathComponent("reserved")
            let held = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            XCTAssertGreaterThanOrEqual(held, 0)
            defer { close(held) }
            XCTAssertTrue(RemoteSyncLocalRoot.ownsReservation(held, in: directory, name: "reserved"))
            try Data().write(to: url, options: .atomic)
            XCTAssertFalse(RemoteSyncLocalRoot.ownsReservation(held, in: directory, name: "reserved"))
        }
    }
}
