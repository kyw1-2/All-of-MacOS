import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AOM912DataTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testPinboardCreatedDuringLoadCannotBreakAnExistingFullArchive() async throws {
        let folder = try temporaryDirectory()
        let initial = ClipboardStore(directory: folder)
        await initial.ready()
        let original = (0..<100).map { initial.createBoard(name: "Board \($0)") }
        let clip = try XCTUnwrap(initial.createTextItem("Keep this"))
        initial.pin(entryID: clip.id, boardID: original[0].id)
        await initial.flush()
        let loading = ClipboardStore(directory: folder)
        XCTAssertTrue(loading.isLoading)
        let extra = loading.createBoard(name: "During startup")
        await loading.ready()
        await loading.flush()
        let reopened = ClipboardStore(directory: folder)
        await reopened.ready()
        XCTAssertEqual(reopened.storageStatus, .ok)
        XCTAssertEqual(reopened.boards.prefix(100).map(\.id), original.map(\.id))
        XCTAssertEqual(reopened.entries.first?.pinboardIDs, [original[0].id])
        XCTAssertTrue(reopened.boards.contains { $0.id == extra.id } || loading.lastError != nil)
    }
}
