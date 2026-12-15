import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ClipboardFileDragTests: XCTestCase {
    private let type = NSPasteboard.PasteboardType.fileURL.rawValue

    func testOrderedWritersUseOneSnapshotWithTheOriginalEntryIdentity() throws {
        let first = "file:///fixture/A%20B.txt"
        let last = "file:///fixture/%ED%95%9C.txt"
        let items: [[String: Data]] = [
            [type: Data(first.utf8)], [:], [type: Data([0xff])],
            [type: Data("https://example.invalid".utf8)],
            [type: Data(last.utf8)], [type: Data(first.utf8)]
        ]
        let entry = ClipboardEntry(title: "Fixture", kind: .file, items: items)
        var reads = 0
        let files = try XCTUnwrap(ClipboardFileDrag(entry) { source in
            reads += 1
            return source.fileURLs
        })
        XCTAssertEqual(files.urls, entry.fileURLs)
        XCTAssertEqual(files.urls.map(\.absoluteString), [first, last, first])
        for url in files.urls {
            // Detached writers only. No pasteboard, file access, or drag session.
            let writer = files.writer(for: url)
            XCTAssertEqual(writer.string(forType: .fileURL), url.absoluteString)
            XCTAssertEqual(writer.string(forType: .init(PasteClipboardDrag.entryType)), entry.id.uuidString)
        }
        XCTAssertEqual(reads, 1)
    }

    func testEmptyAndNonFileItemsKeepTheStandardProvider() {
        XCTAssertNil(ClipboardFileDrag(ClipboardEntry(title: "Fixture", items: [])))
        let items = [[type: Data("https://example.invalid".utf8)], [type: Data([0xff])]]
        XCTAssertNil(ClipboardFileDrag(ClipboardEntry(title: "Fixture", items: items)))
    }

    func testRevisedOrExpiredFilesCannotContinueThePreviousDrag() throws {
        let items = [[type: Data("file:///fixture/a.txt".utf8)]]
        var entry = ClipboardEntry(title: "Fixture", kind: .file, items: items)
        entry.expiresAt = Date(timeIntervalSince1970: 2)
        let first = try XCTUnwrap(ClipboardFileDrag(entry))
        XCTAssertTrue(first.isValid(at: Date(timeIntervalSince1970: 1)))
        XCTAssertFalse(first.isValid(at: Date(timeIntervalSince1970: 2)))
        entry.contentRevision = UUID()
        let revised = try XCTUnwrap(ClipboardFileDrag(entry))
        XCTAssertNotEqual(first, revised)
        entry.id = UUID()
        XCTAssertNotEqual(revised, try XCTUnwrap(ClipboardFileDrag(entry)))
    }
}
