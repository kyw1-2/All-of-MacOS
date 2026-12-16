import SwiftUI
import XCTest
import AOMCore
@testable import AllOfMacOS

@MainActor
final class FilesRecentPresentationTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/fixtures/Downloads", isDirectory: true)

    private func file(_ name: String, from parent: URL? = nil) -> FilesRecentFile {
        FilesRecentFile(url: (parent ?? folder).appendingPathComponent(name),
                        added: Date(timeIntervalSince1970: 12_000), size: 12, isFolder: false)
    }

    func testKeyboardOnlyTargetsRenderedRowsAndNeverSubstitutesAnOpenCommand() {
        let files = (0...FilesRecentList.limit).map { file("\($0).txt") }
        func moved(_ key: KeyEquivalent, _ index: Int? = nil) -> URL? {
            FilesRecentSource.destination(for: key, selection: index.map { files[$0].url }, in: files)
        }
        XCTAssertEqual(moved(.downArrow), files[0].url)
        XCTAssertEqual(moved(.upArrow), files[7].url)
        XCTAssertEqual(moved(.downArrow, 8), files[0].url)
        XCTAssertEqual(moved(.downArrow, 7), files[7].url)
        XCTAssertEqual(moved(.upArrow, 0), files[0].url)
        XCTAssertEqual(moved(.home, 3), files[0].url)
        XCTAssertEqual(moved(.end, 3), files[7].url)
        XCTAssertNil(moved(.return))
        XCTAssertNil(moved(.space, 1))
        XCTAssertNil(FilesRecentSource.destination(for: .home, selection: nil, in: []))
    }

    func testQuickLookUsesCurrentBoundedOrderAndRevisionNotTheOldIndex() throws {
        let source = FilesRecentSource(scope: .downloads, folder: folder)
        let files = (0...FilesRecentList.limit).map { file("\($0).txt") }
        let before = try XCTUnwrap(source.targets(for: files[1], live: source, files: files, readable: true))
        XCTAssertEqual(before.index, 1)
        XCTAssertEqual(before.urls, files.prefix(8).map(\.url))
        XCTAssertNil(source.targets(for: files[8], live: source, files: files, readable: true))
        let after = try XCTUnwrap(source.targets(for: files[1], live: source,
                                                files: [files[1], files[0]], readable: true))
        XCTAssertEqual(after.index, 0)
        XCTAssertEqual(after.urls, [files[1].url, files[0].url])
        var changed = files[1]
        changed.size = 15
        XCTAssertNil(source.targets(for: files[1], live: source, files: [changed], readable: true))
        XCTAssertNil(source.targets(for: files[1], live: source, files: [files[0]], readable: true))
        XCTAssertNil(source.targets(for: files[1], live: source, files: files, readable: false))
    }

    func testSameLeafNewSourceAndStaleScreenshotFolderCannotRetargetAnAction() {
        let downloads = FilesRecentSource(scope: .downloads, folder: folder)
        let screenshots = FilesRecentSource(scope: .screenshots, folder: folder)
        let moved = FilesRecentSource(scope: .screenshots, folder: folder.appendingPathComponent("Other", isDirectory: true))
        let item = file("Document.png")
        let other = file("Document.png", from: moved.folder)
        XCTAssertTrue(downloads.contains(item))
        XCTAssertFalse(downloads.contains(other), "different parents still need per-row paths")
        XCTAssertNil(downloads.targets(for: item, live: screenshots, files: [item], readable: true))
        XCTAssertNil(screenshots.targets(for: item, live: moved, files: [item], readable: true))
        XCTAssertNil(moved.targets(for: item, live: moved, files: [item], readable: true))
        XCTAssertNil(moved.targets(for: other, live: moved, files: [other, item], readable: true))
        XCTAssertNotNil(moved.targets(for: other, live: moved, files: [other], readable: true))
    }

    func testRelinkAndUndoRequireTheExactReviewedFavoriteAndSlot() throws {
        let initial = ["/A", "/Missing", "/C"]
        let changed = try XCTUnwrap(FilesPage.relinked(initial, at: 1, from: "/Missing", to: "/New"))
        XCTAssertEqual(changed, ["/A", "/New", "/C"])
        XCTAssertEqual(FilesPage.relinked(changed, at: 1, from: "/New", to: "/Missing"), initial)
        XCTAssertNil(FilesPage.relinked(["/A"], at: 1, from: "/Missing", to: "/New"))
        XCTAssertNil(FilesPage.relinked(["/Missing", "/A"], at: 1, from: "/Missing", to: "/New"))
        XCTAssertNil(FilesPage.relinked(initial, at: 1, from: "/Missing", to: "/C"))
        XCTAssertNil(FilesPage.relinked(["/New", "/A"], at: 1, from: "/New", to: "/Missing"))
        XCTAssertNil(FilesPage.relinked(changed + ["/Missing"], at: 1, from: "/New", to: "/Missing"))
    }
}
