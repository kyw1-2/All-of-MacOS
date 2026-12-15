import Foundation
import XCTest
@testable import AllOfMacOS

final class BackupFolderListingTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AOMBackupVisit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func addRow(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("preset_backup_same.json")
        try Data("{}".utf8).write(to: url)
        return url
    }

    func testChangingFolderClearsRowsAndInvalidatesRestoreEvenWhenNameAndIndexMatch() throws {
        let a = try folder(), b = try folder()
        let old = try addRow(in: a), new = try addRow(in: b)
        var listing = BackupFolderListing()
        let first = listing.begin(in: a)
        listing.finish(try PresetManager.readBackups(in: a), for: first, current: a)
        XCTAssertTrue(listing.allows(old, from: first, current: a))
        // The choice changed while a confirmation was open, even before
        // the view's change observer has been called.
        XCTAssertFalse(listing.allows(old, from: first, current: b))
        let second = listing.begin(in: b)
        XCTAssertEqual(listing.phase, .loading)
        XCTAssertTrue(listing.rows.isEmpty)
        XCTAssertFalse(listing.allows(old, from: first, current: a))
        listing.finish(try PresetManager.readBackups(in: b), for: second, current: b)
        XCTAssertEqual(listing.rows.map(\.url), [new])
        XCTAssertTrue(listing.allows(new, from: second, current: b))
        XCTAssertFalse(listing.allows(old, from: second, current: b))
    }

    func testResetAndRevisitIgnoreLateResultsAndActionsFromBothEarlierVisits() throws {
        let a = try folder(), b = try folder()
        let backup = try addRow(in: a)
        let rows = try PresetManager.readBackups(in: a)
        var listing = BackupFolderListing()
        let first = listing.begin(in: a)
        let second = listing.begin(in: b)
        let third = listing.begin(in: a)
        listing.finish(rows, for: first, current: a)
        listing.finish(nil, for: second, current: a)
        XCTAssertEqual(listing.phase, .loading)
        XCTAssertTrue(listing.rows.isEmpty)
        listing.finish(rows, for: third, current: a)
        XCTAssertFalse(listing.allows(backup, from: first, current: a))
        XCTAssertTrue(listing.allows(backup, from: third, current: a))
    }

    func testReadFailureIsNotEmptyAndRetryCanRecover() throws {
        let a = try folder()
        let missing = a.appendingPathComponent("missing", isDirectory: true)
        var listing = BackupFolderListing()
        let bad = listing.begin(in: missing)
        listing.finish(try? PresetManager.readBackups(in: missing), for: bad, current: missing)
        XCTAssertEqual(listing.phase, .unavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: false)
        let retry = listing.begin(in: missing)
        listing.finish(try PresetManager.readBackups(in: missing), for: retry, current: missing)
        XCTAssertEqual(listing.phase, .ready)
        XCTAssertTrue(listing.rows.isEmpty)
    }

    func testWrongFolderResultAndChangedFileNeverAuthorizeAnAction() throws {
        let a = try folder(), b = try folder()
        let backup = try addRow(in: a)
        let rows = try PresetManager.readBackups(in: a)
        var listing = BackupFolderListing()
        let wrong = listing.begin(in: b)
        listing.finish(rows, for: wrong, current: b)
        XCTAssertEqual(listing.phase, .unavailable)
        XCTAssertTrue(listing.rows.isEmpty)
        let visit = listing.begin(in: a)
        listing.finish(rows, for: visit, current: a)
        try Data("changed".utf8).write(to: backup)
        XCTAssertFalse(listing.allows(backup, from: visit, current: a))
        try FileManager.default.removeItem(at: backup)
        XCTAssertFalse(listing.allows(backup, from: visit, current: a))
    }
}
