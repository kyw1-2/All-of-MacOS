import Foundation
import XCTest
@testable import AllOfMacOS

/// Isolated, stationary fixtures. No restored user sets, mounted disks or
/// file-system changes from another process during a backup.
final class BackupLeafGuardTests: XCTestCase {
    private func withFolders(_ body: (URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        try body(source, destination)
    }

    func testCaseCollisionsAreRejectedBeforeBackupPlanning() throws {
        for names in [["Doc", "doc"], ["Reports/A", "Reports/a"], ["Pics/a", "pics/b"], ["Foo", "foo/x"]] {
            XCTAssertThrowsError(try BackupEngine.checkSourceNames(names, caseSensitive: false))
            XCTAssertThrowsError(try BackupEngine.checkSourceNames(names.reversed(), caseSensitive: nil))
            XCTAssertNoThrow(try BackupEngine.checkSourceNames(names, caseSensitive: true))
        }
        XCTAssertNoThrow(try BackupEngine.checkSourceNames(["Pics/a", "Pics/b", "Docs/A"], caseSensitive: false))
    }

    func testBackupDoesNotReplaceAFolderOrMoveItsChildrenOnEitherMode() throws {
        for mode in BackupSet.Mode.allCases {
            try withFolders { source, destination in
                let fm = FileManager.default
                let folder = destination.appendingPathComponent("reports", isDirectory: true)
                try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                let kept = folder.appendingPathComponent("summary")
                try Data([1, 2]).write(to: kept)
                try Data([3]).write(to: source.appendingPathComponent("reports"))
                let set = BackupSet(name: "Fixture", source: source.path, destination: destination.path, mode: mode)
                let result = try BackupEngine.run(set)
                XCTAssertTrue(result.failed)
                XCTAssertEqual(result.copied, 0)
                XCTAssertEqual(result.movedToSafetyNet, 0)
                XCTAssertEqual(result.heldDeletions, mode == .mirror ? 1 : 0)
                if mode == .mirror { XCTAssertTrue(result.summary.contains("removals held")) }
                XCTAssertFalse(BackupPlanner.mayPruneSafetyNet(after: result))
                XCTAssertEqual(try fm.contentsOfDirectory(atPath: destination.path), ["reports"])
                XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), ["summary"])
                XCTAssertEqual(try Data(contentsOf: kept), Data([1, 2]))
            }
        }
    }

    func testACopyCanOnlyStartWithALeafAndCannotReplaceEvenAnEmptyFolder() throws {
        try withFolders { source, destination in
            let fm = FileManager.default
            let file = source.appendingPathComponent("note")
            let empty = destination.appendingPathComponent("empty", isDirectory: true)
            try Data([3]).write(to: file)
            try fm.createDirectory(at: empty, withIntermediateDirectories: false)
            XCTAssertThrowsError(try BackupEngine.copy(file, to: empty))
            XCTAssertThrowsError(try BackupEngine.copy(source, to: destination.appendingPathComponent("unexpected")))
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: destination.path), ["empty"])
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: empty.path).isEmpty)
        }
    }

    func testLinkedDestinationSubfolderCannotRedirectCopies() throws {
        try withFolders { source, destination in
            let fm = FileManager.default
            let outside = destination.deletingLastPathComponent().appendingPathComponent("outside", isDirectory: true)
            try fm.createDirectory(at: outside, withIntermediateDirectories: false)
            try fm.createDirectory(at: source.appendingPathComponent("reports"), withIntermediateDirectories: false)
            try Data([1]).write(to: source.appendingPathComponent("reports/note"))
            try Data([2, 3]).write(to: outside.appendingPathComponent("note"))
            try fm.createSymbolicLink(at: destination.appendingPathComponent("reports"), withDestinationURL: outside)
            let set = BackupSet(name: "Fixture", source: source.path, destination: destination.path, mode: .mirror)
            let result = try BackupEngine.run(set)
            XCTAssertTrue(result.failed)
            XCTAssertEqual(result.movedToSafetyNet, 0)
            XCTAssertEqual(try Data(contentsOf: outside.appendingPathComponent("note")), Data([2, 3]))
        }
    }

    func testSourceCannotOverwriteReservedSafetyNetCopies() throws {
        try withFolders { source, destination in
            let relative = BackupEngine.safetyNetFolder + "/2001-01-01 0101/note"
            for root in [source, destination] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(relative).deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
            }
            try Data([1]).write(to: source.appendingPathComponent(relative))
            try Data([2, 3]).write(to: destination.appendingPathComponent(relative))
            try Data([4]).write(to: source.appendingPathComponent("ordinary"))
            let set = BackupSet(name: "Fixture", source: source.path, destination: destination.path, mode: .mirror)
            let result = try BackupEngine.run(set)
            XCTAssertTrue(result.failed)
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(relative)), Data([2, 3]))
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("ordinary")), Data([4]))
        }
    }

    func testSafetyNetDoesNotPruneThroughALink() throws {
        try withFolders { source, destination in
            let expired = source.appendingPathComponent("2001-01-01 0101")
            try Data([7]).write(to: expired)
            try FileManager.default.createSymbolicLink(at: destination.appendingPathComponent(BackupEngine.safetyNetFolder),
                                                       withDestinationURL: source)
            BackupEngine.pruneSafetyNet(destination, now: Date(), days: 7)
            XCTAssertEqual(try Data(contentsOf: expired), Data([7]))
        }
    }

    func testOrdinaryFileUpdateKeepsSourceBytesAndNoStagingFiles() throws {
        try withFolders { source, destination in
            let file = source.appendingPathComponent("note")
            let copy = destination.appendingPathComponent("note")
            try Data([1, 2, 3]).write(to: file)
            try Data([4]).write(to: copy)
            try BackupEngine.copy(file, to: copy)
            XCTAssertTrue(BackupEngine.sameContents(file, copy))
            XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["note"])
        }
    }
}

extension BackupLeafGuardTests {
    func testLeadingCombiningMarkCannotHideABackupParent() throws {
        try withFolders { source, destination in
            let fm = FileManager.default
            let name = "\u{301}note"
            let outside = destination.deletingLastPathComponent().appendingPathComponent("outside")
            try fm.createDirectory(at: outside, withIntermediateDirectories: false)
            try fm.createDirectory(at: source.appendingPathComponent("reports"), withIntermediateDirectories: false)
            try Data([1]).write(to: source.appendingPathComponent("reports/" + name))
            try fm.createSymbolicLink(at: destination.appendingPathComponent("reports"), withDestinationURL: outside)
            let set = BackupSet(name: "Fixture", source: source.path, destination: destination.path, mode: .mirror)
            XCTAssertTrue(try BackupEngine.run(set).failed)
            XCTAssertFalse(fm.fileExists(atPath: outside.appendingPathComponent(name).path))
            XCTAssertNotNil(BackupPlanner.problem(source: source.path, destination: source.path + "/" + name))
        }
    }
}

extension BackupLeafGuardTests {
    func testBackupKeepsItemsChangedBetweenScanAndAction() throws {
        for verb in ["Copying", "Moving"] {
            try withFolders { source, destination in
                let original = source.appendingPathComponent("note")
                let target = destination.appendingPathComponent("note")
                if verb == "Copying" { try Data([1]).write(to: original) }
                try Data([2, 3]).write(to: target)
                let set = BackupSet(name: "Fixture", source: source.path, destination: destination.path, mode: .mirror)
                let result = try BackupEngine.run(set, report: { progress in
                    if progress.verb == verb {
                        do { try Data([8, 9]).write(to: target, options: .atomic) } catch { XCTFail(error.localizedDescription) }
                    }
                })
                XCTAssertTrue(result.failed)
                XCTAssertEqual(try Data(contentsOf: target), Data([8, 9]))
                XCTAssertEqual(result.movedToSafetyNet, 0)
            }
        }
    }
}

extension BackupLeafGuardTests {
    func testAFileSavedAgainAfterTheScanIsBackedUpAsItIsNow() throws {
        try withFolders { source, destination in
            let original = source.appendingPathComponent("note")
            try Data([1]).write(to: original)
            try Data([2, 3]).write(to: destination.appendingPathComponent("note"))
            let set = BackupSet(name: "Fixture", source: source.path, destination: destination.path, mode: .mirror)
            var saved = false
            let result = try BackupEngine.run(set, report: { progress in
                if progress.verb == "Copying", !saved {
                    saved = true
                    do { try Data([8, 9]).write(to: original, options: .atomic) } catch { XCTFail(error.localizedDescription) }
                }
            })
            XCTAssertFalse(result.failed)
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("note")), Data([8, 9]))
        }
    }

    func testAFolderOrAnotherSpellingIsNotTheItem() throws {
        try withFolders { source, _ in
            try Data([1]).write(to: source.appendingPathComponent("note"))
            try FileManager.default.createDirectory(at: source.appendingPathComponent("folder"), withIntermediateDirectories: false)
            XCTAssertTrue(BackupEngine.hasItem(source.appendingPathComponent("note")))
            XCTAssertFalse(BackupEngine.hasItem(source.appendingPathComponent("Note")))
            XCTAssertFalse(BackupEngine.hasItem(source.appendingPathComponent("folder")))
            XCTAssertFalse(BackupEngine.hasItem(source.appendingPathComponent("gone")))
        }
    }
}

extension BackupLeafGuardTests {
    func testBackupPreservesTheLeafTypeAndLinkText() throws {
        try withFolders { source, dest in
            let fm = FileManager.default, left = source.appendingPathComponent("step"), right = dest.appendingPathComponent("step")
            let date = Date(timeIntervalSinceReferenceDate: 100)
            // The destination link happens to point at bytes identical to the regular source.
            try Data("data".utf8).write(to: left)
            try Data("data".utf8).write(to: dest.appendingPathComponent("same"))
            try fm.createSymbolicLink(atPath: right.path, withDestinationPath: "same")
            let regular = BackupEntry(size: 4, modified: date, leaf: try BackupEngine.CopyLeaf(left))
            let link = BackupEntry(size: 4, modified: date, leaf: try BackupEngine.CopyLeaf(right), linkTarget: Data("same".utf8))
            for (one, two) in [(regular, link), (link, regular)] {
                XCTAssertEqual(BackupPlanner.plan(source: ["step": one], destination: ["step": two], mode: .incremental).copies, ["step"])
            }
            XCTAssertFalse(BackupEngine.sameContents(left, right))
            XCTAssertFalse(BackupEngine.sameContents(right, left))
            var otherLink = link
            otherLink.linkTarget = Data("else".utf8)
            XCTAssertEqual(BackupPlanner.plan(source: ["step": link], destination: ["step": otherLink], mode: .incremental).copies, ["step"])
            let set = BackupSet(name: "Fixture", source: source.path, destination: dest.path)
            let result = try BackupEngine.run(set)
            XCTAssertFalse(result.failed)
            XCTAssertTrue(BackupEngine.sameContents(left, right))
            XCTAssertThrowsError(try fm.destinationOfSymbolicLink(atPath: right.path))
            XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent("same")), Data("data".utf8))
        }
    }
}
