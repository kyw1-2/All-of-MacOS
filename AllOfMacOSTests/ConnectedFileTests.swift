import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ConnectedFileTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testRuleRenameMoveAndUndoReachRecordingShelfJobAndLinks() throws {
        let root = try folder()
        let source = root.appendingPathComponent("take.mp4")
        let target = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try Data([1, 2]).write(to: source)
        let old = FilesTransfer.onMoves
        defer {
            FilesTransfer.onMoves = old
            CaptureHistory.drainPendingWritesForQuit()
            try? FileManager.default.removeItem(at: root)
        }
        let shelf = FilesShelfStore(directory: root)
        let row = try XCTUnwrap(shelf.add([source]).first)
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let history = CaptureHistory(directory: root.appendingPathComponent("history", isDirectory: true))
        let entry = history.add(CaptureResult(image: try XCTUnwrap(context.makeImage()), globalRect: .zero,
                                              scale: 1, kind: .videoRecording, windowTitle: "Demo"), url: source)
        let list = AOMJobs(wakes: false)
        let job = list.start(.capture, "Recording", isOnItsOwn: true)
        job.showInFinder([source], in: root)
        job.end(AOMJobEnd(.done, "Saved"))
        let file = root.appendingPathComponent("links.json")
        let a = ItemLinks.Item(id: UUID(), title: "take.mp4", url: source.absoluteString, added: Date())
        let b = ItemLinks.Item(id: UUID(), title: "Notes", url: "https://example.org", added: Date())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(ItemLinks.linking(.init(), a, b)).write(to: file)
        let links = ItemLinks(fileURL: file)
        XCTAssertEqual(links.linked(to: source).first?.id, b.id)
        FilesTransfer.onMoves = { moves in
            shelf.follow(moves)
            history.follow(moves)
            list.follow(moves)
            links.follow(moves)
        }
        let rule = FolderRule(folderID: UUID(), name: "File recording", actions: [
            .init(kind: .rename, pattern: "After"), .init(kind: .move, folderPath: target.path),
            .init(kind: .move, folderPath: root.appendingPathComponent("missing").path)
        ])
        let executor = FolderRuleExecutor(environment: .live)
        let result = executor.run(rule, on: FolderRuleFileInfo(url: source), in: root)
        XCTAssertTrue(result.failed)
        XCTAssertEqual(result.steps.map(\.result), [.done, .done, .failed])
        let made = target.appendingPathComponent("After.mp4")
        XCTAssertEqual(entry.playableVideoURL?.path, made.path)
        XCTAssertEqual(entry.windowTitle, "Demo")
        XCTAssertEqual(shelf.items.first?.id, row.id)
        XCTAssertEqual(shelf.items.first?.path, made.path)
        XCTAssertEqual(job.finderItems.map(\.path), [made.path])
        XCTAssertEqual(links.linked(to: made).first?.id, b.id)
        XCTAssertNil(executor.undo(result.steps).failure)
        XCTAssertEqual(entry.playableVideoURL?.path, source.path)
        XCTAssertEqual(shelf.items.first?.path, source.path)
        XCTAssertEqual(job.finderItems.map(\.path), [source.path])
        XCTAssertEqual(ItemLinks(fileURL: file).linked(to: source).first?.id, b.id)
    }

    func testMoveDuringClipboardImportThenPasteUndoAndMissingFile() async throws {
        let root = try folder()
        let source = root.appendingPathComponent("one file.txt")
        let target = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        try Data([1]).write(to: source)
        let board = NSPasteboard(name: .init("ConnectedFile.\(UUID().uuidString)"))
        let old = FilesTransfer.onMoves
        defer {
            FilesTransfer.onMoves = old
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        let store = ClipboardStore(directory: root, pasteboard: board)
        await store.ready()
        FilesTransfer.onMoves = { store.follow($0) }
        store.seedIsolatedPasteboard(sourceName: "Source", sourceBundleID: "org.example.source") { board in
            let file = NSPasteboardItem()
            file.setString(source.absoluteString, forType: .fileURL)
            file.setString(source.path, forType: .string)
            file.setString("<b>Caption</b>", forType: .html)
            XCTAssertTrue(board.writeObjects([file]))
        }
        let executor = FolderRuleExecutor(environment: .live)
        let rename = try executor.perform(.init(kind: .rename, pattern: "new"), item: source,
                                          info: .init(url: source), counter: 1, interactive: false)
        await store.flush()
        let entry = try XCTUnwrap(store.entries.first)
        let renamed = try XCTUnwrap(rename.next)
        XCTAssertEqual(entry.fileURLs.first?.path, renamed.path)
        XCTAssertEqual(entry.title, renamed.lastPathComponent)
        store.rename(entryID: entry.id, title: "My title")
        let copy = await FilesFileActions.transfer([renamed], to: target, move: false)
        XCTAssertEqual(copy.done.count, 1)
        XCTAssertEqual(store.entries.first?.fileURLs.first?.path, renamed.path)
        let moved = await FilesFileActions.transfer([renamed], to: target, move: true)
        let url = try XCTUnwrap(moved.done.first?.to)
        _ = try await store.writeAsync(entryIDs: [entry.id], playSound: false)
        XCTAssertEqual(board.string(forType: .fileURL), url.absoluteString)
        XCTAssertEqual(board.string(forType: .string), url.path)
        XCTAssertEqual(board.string(forType: .html), "<b>Caption</b>")
        XCTAssertEqual(store.entries.first?.sourceBundleID, "org.example.source")
        XCTAssertEqual(store.entries.first?.title, "My title")
        let back = await FilesFileActions.moveBack(moved.done)
        XCTAssertTrue(back.failures.isEmpty)
        XCTAssertEqual(store.entries.first?.fileURLs.first?.path, renamed.path)
        try FileManager.default.removeItem(at: renamed)
        let count = board.changeCount
        XCTAssertThrowsError(try store.write(entryIDs: [entry.id], playSound: false)) { error in
            XCTAssertEqual(error.localizedDescription, ClipboardStore.StoreError.fileMissing.localizedDescription)
        }
        XCTAssertEqual(board.changeCount, count)
        await store.flush()
    }

    func testFolderMoveUpdatesChildrenOnlyAtComponentBoundaries() async throws {
        let root = try folder()
        let old = FilesTransfer.onMoves
        defer {
            FilesTransfer.onMoves = old
            try? FileManager.default.removeItem(at: root)
        }
        let shelf = FilesShelfStore(directory: root)
        FilesTransfer.onMoves = { shelf.follow($0) }
        let source = root.appendingPathComponent("A", isDirectory: true)
        let target = root.appendingPathComponent("B", isDirectory: true)
        for dir in [source, target] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false) }
        let child = source.appendingPathComponent("child")
        let sibling = root.appendingPathComponent("A2")
        for file in [child, sibling] { try Data([1]).write(to: file) }
        shelf.add([child, sibling])
        let result = await FilesFileActions.transfer([source], to: target, move: true)
        let moved = try XCTUnwrap(result.done.first?.to)
        XCTAssertEqual(shelf.items.map(\.path), [moved.appendingPathComponent("child").path, sibling.path])
        let back = await FilesFileActions.moveBack(result.done)
        XCTAssertTrue(back.failures.isEmpty)
        XCTAssertEqual(shelf.items.map(\.path), [child.path, sibling.path])
    }
}
