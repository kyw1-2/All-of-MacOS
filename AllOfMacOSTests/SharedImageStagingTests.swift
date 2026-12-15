import AppKit
import XCTest
@testable import AOMCore

/// The real staging and handoff code, with a private scratch directory instead
/// of a user's extension container. No app is opened by these tests.
@MainActor
final class SharedImageStagingTests: XCTestCase {
    private typealias Request = AOMSharedImageStaging.Request
    private let fm = FileManager.default

    private func fixture() throws -> (URL, Data) {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        return (root.appendingPathComponent("AOMSharedImages", isDirectory: true), bytes)
    }

    func testOldPhotosSurviveTheWholeBatchAndASecondShare() throws {
        let (folder, png) = try fixture()
        let batch = try Request(directory: folder)
        var expected: [URL] = []
        for index in 1...2 {
            let source = folder.deletingLastPathComponent().appendingPathComponent("Old photo \(index)")
            try png.write(to: source)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000),
                                  .posixPermissions: 0o400], ofItemAtPath: source.path)
            let copy = try XCTUnwrap(batch.stage(source as NSURL))
            XCTAssertEqual(copy.pathExtension, "png")
            XCTAssertEqual(try Data(contentsOf: source), png)
            XCTAssertEqual(try source.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate?.timeIntervalSince1970, 1_600_000_000)
            expected.append(copy)
            _ = try Request(directory: folder) // another request between provider callbacks
        }
        try batch.handOff { files in
            XCTAssertEqual(files, expected)
            return files.allSatisfy { AOMSharedImages.isStaged($0.path, in: folder) }
        }
        batch.cancel()
        for file in expected { XCTAssertEqual(try Data(contentsOf: file), png) }
    }

    func testFailedHandoffOrCancelReclaimsOnlyThisBatch() throws {
        let (folder, png) = try fixture()
        let other = try XCTUnwrap(AOMSharedImageStaging.stage(png as NSData, in: folder))
        let batch = try Request(directory: folder)
        XCTAssertNil(try batch.stage(Data("not an image".utf8) as NSData))
        let mine = try XCTUnwrap(batch.stage(png as NSData))
        XCTAssertThrowsError(try batch.handOff { _ in false })
        batch.cancel()
        batch.cancel()
        XCTAssertFalse(fm.fileExists(atPath: mine.path))
        XCTAssertEqual(try Data(contentsOf: other), png)
        XCTAssertThrowsError(try batch.handOff { _ in XCTFail("Cancelled batch"); return true })
    }

    func testReplacementBlocksTheWholeHandoffAndSurvivesCancellation() throws {
        let (folder, png) = try fixture()
        let batch = try Request(directory: folder)
        let original = try XCTUnwrap(batch.stage(png as NSData))
        let second = try XCTUnwrap(batch.stage(png as NSData))
        let moved = folder.appendingPathComponent("kept.png")
        try fm.moveItem(at: original, to: moved)
        try fm.copyItem(at: moved, to: original) // same bytes and name; new inode
        XCTAssertThrowsError(try batch.handOff { _ in XCTFail("Replacement"); return true })
        batch.cancel()
        XCTAssertEqual(try Data(contentsOf: original), png)
        XCTAssertEqual(try Data(contentsOf: moved), png)
        XCTAssertFalse(fm.fileExists(atPath: second.path))
    }

    func testPendingBatchCannotExpireAndGetsAFullDayAfterAcceptance() throws {
        let (folder, png) = try fixture()
        let batch = try Request(directory: folder)
        let pending = try XCTUnwrap(batch.stage(png as NSData))
        let delayed = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded() + 3 * 86_400)
        _ = try Request(directory: folder, now: delayed)
        XCTAssertEqual(try Data(contentsOf: pending), png)
        try batch.handOff(at: delayed) { _ in
            // A second request before the first open has returned success.
            XCTAssertNotNil(try? Request(directory: folder, now: delayed.addingTimeInterval(2 * 86_400)))
            return fm.fileExists(atPath: pending.path)
        }
        _ = try Request(directory: folder, now: delayed.addingTimeInterval(86_399))
        XCTAssertEqual(try Data(contentsOf: pending), png)
        _ = try Request(directory: folder, now: delayed.addingTimeInterval(86_400))
        XCTAssertFalse(fm.fileExists(atPath: pending.path))
    }

    func testFileProviderValidatesBytesAndCopiesFromTheBeginning() throws {
        let (folder, png) = try fixture()
        let batch = try Request(directory: folder)
        let source = folder.deletingLastPathComponent().appendingPathComponent("sample.jpg")
        try png.write(to: source)
        let copy = try XCTUnwrap(batch.stage(source as NSURL))
        XCTAssertEqual(copy.pathExtension, "png")
        XCTAssertEqual(try Data(contentsOf: copy), png)
        let text = folder.deletingLastPathComponent().appendingPathComponent("text.png")
        try Data("not an image".utf8).write(to: text)
        XCTAssertNil(try batch.stage(text as NSURL))
        try batch.handOff { $0 == [copy] }
    }

    func testExpiryRequiresTheExactUnmodifiedSingleLinkReceipt() throws {
        let (folder, png) = try fixture()
        let batch = try Request(directory: folder)
        let old = try XCTUnwrap(batch.stage(png as NSData))
        let edited = try XCTUnwrap(batch.stage(png as NSData))
        let linked = try XCTUnwrap(batch.stage(png as NSData))
        try batch.handOff { _ in true }
        let sibling = { folder.appendingPathComponent(UUID().uuidString + ".png") }
        let foreign = sibling(), link = sibling(), subdirectory = sibling(), duplicate = sibling()
        try png.write(to: foreign)
        try fm.createSymbolicLink(at: link, withDestinationURL: foreign)
        try fm.createDirectory(at: subdirectory, withIntermediateDirectories: false)
        try fm.copyItem(at: old, to: duplicate)
        try fm.linkItem(at: linked, to: sibling())
        try Data("new content".utf8).write(to: edited)
        _ = try Request(directory: folder, now: Date().addingTimeInterval(3_600))
        XCTAssertTrue(fm.fileExists(atPath: old.path))
        _ = try Request(directory: folder, now: Date().addingTimeInterval(2 * 86_400))
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        for file in [edited, linked, foreign, link, subdirectory, duplicate] {
            XCTAssertTrue(fm.fileExists(atPath: file.path), file.lastPathComponent)
        }
    }

    func testDirectoryReplacementCannotRedirectARequestOrItsCleanup() throws {
        let (folder, png) = try fixture()
        let batch = try Request(directory: folder)
        let copy = try XCTUnwrap(batch.stage(png as NSData))
        let old = folder.deletingLastPathComponent().appendingPathComponent("old", isDirectory: true)
        try fm.moveItem(at: folder, to: old)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try png.write(to: copy)
        XCTAssertThrowsError(try batch.handOff { _ in XCTFail("Folder changed"); return true })
        batch.cancel()
        XCTAssertEqual(try Data(contentsOf: copy), png)
        XCTAssertFalse(fm.fileExists(atPath: old.appendingPathComponent(copy.lastPathComponent).path))
        let alias = old.deletingLastPathComponent().appendingPathComponent("alias", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: folder)
        XCTAssertThrowsError(try Request(directory: alias))
    }
}
