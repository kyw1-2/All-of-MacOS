import AOMCore
import AppKit
import Foundation
@testable import AllOfMacOS
import XCTest

final class BackendClipAttachment20270102Tests: XCTestCase {
    private func entry(_ text: String) -> ClipboardEntry {
        ClipboardEntry(title: "Fixture", text: text, items: [["public.utf8-plain-text": Data(text.utf8)]])
    }

    func testUnicodeTextAndFilenameDoNotUseClipboardContents() throws {
        let text = "한글 첨부\nSample notes"
        XCTAssertEqual(try ClipAttachmentExport.payload(entry(text), format: .text), Data(text.utf8))
        XCTAssertEqual(try ClipAttachmentExport.payload(entry(text), format: .markdown), Data(text.utf8))
        XCTAssertEqual(ClipAttachmentExport.filename(.png, index: 2, count: 3), "Clipboard Image 3.png")
        for name in ["", "../private", "a/b", "a:b", "a\\b", ".hidden", "a\nb"] {
            XCTAssertFalse(ClipAttachmentExport.validLeaf(name))
        }
    }

    func testProtectedItemsNeverBecomeAttachments() {
        let now = Date()
        var item = entry("Fixture text")
        XCTAssertTrue(ClipAttachmentExport.allows(item, locked: [], hidden: false, excluded: false, at: now))
        XCTAssertFalse(ClipAttachmentExport.allows(item, locked: [], hidden: true, excluded: false, at: now))
        XCTAssertFalse(ClipAttachmentExport.allows(item, locked: [], hidden: false, excluded: true, at: now))
        let board = UUID()
        item.pinboardIDs = [board]
        XCTAssertFalse(ClipAttachmentExport.allows(item, locked: [board], hidden: false, excluded: false, at: now))
        item.pinboardIDs = []
        item.burnAfterPaste = true
        XCTAssertFalse(ClipAttachmentExport.allows(item, locked: [], hidden: false, excluded: false, at: now))
        item.burnAfterPaste = false
        item.expiresAt = now
        XCTAssertFalse(ClipAttachmentExport.allows(item, locked: [], hidden: false, excluded: false, at: now))
        item.expiresAt = nil
        item.items[0]["org.nspasteboard.ConcealedType"] = Data()
        XCTAssertFalse(ClipAttachmentExport.allows(item, locked: [], hidden: false, excluded: false, at: now))
    }

    func testStagedAttachmentNeverOverwritesAnExistingFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("file.txt")
        let staged = try ClipAttachmentExport.stage(Data("new".utf8), at: target)
        defer { staged.discard() }
        try Data("old".utf8).write(to: target)
        XCTAssertThrowsError(try staged.publish())
        XCTAssertEqual(try Data(contentsOf: target), Data("old".utf8))
        XCTAssertTrue(staged.ownsLeaf())
        staged.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.temporary.path))
    }

    func testAnEditedStagingLeafIsNotPublished() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("file.txt")
        let staged = try ClipAttachmentExport.stage(Data("reviewed".utf8), at: target)
        defer { staged.discard() }
        let handle = try FileHandle(forWritingTo: staged.temporary)
        try handle.write(contentsOf: Data("edited-other".utf8))
        try handle.close()
        XCTAssertThrowsError(try staged.publish())
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testFilePromiseWritesTheSuppliedURLAndCompletesOnce() async {
        let url = URL(fileURLWithPath: "/synthetic/Clipboard Text.txt")
        let called = expectation(description: "promised file completed")
        called.assertForOverFulfill = true
        let delegate = ClipFilePromise(filename: "Clipboard Text.txt") { target in
            XCTAssertEqual(target, url)
            throw ClipAttachmentExport.Failure.changed
        }
        let provider = NSFilePromiseProvider(fileType: "public.plain-text", delegate: delegate)
        delegate.filePromiseProvider(provider, writePromiseTo: url) { error in
            XCTAssertEqual(error as? ClipAttachmentExport.Failure, .changed)
            called.fulfill()
        }
        await fulfillment(of: [called], timeout: 3)
    }
}
