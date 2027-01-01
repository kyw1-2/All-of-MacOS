import AVFoundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.2.3: the integrated audit's P1/P2 file and record bugs that 7.2.2 left
/// — B01 (Shelf Undo moves only the file it moved), B06 (Convert Video
/// reports a failed export), B08 (an unreadable focus log is kept), B09
/// (AI chat writes in order) and B10 (a partial Shelf action keeps Undo).
final class AOM723Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        // Resolved, so /var and /private/var don't make two keys for one path.
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("AOM723-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Locked folders and files from the tests below are opened up first.
        if let all = FileManager.default.enumerator(atPath: folder.path) {
            for case let path as String in all { chmod(folder.appendingPathComponent(path).path, 0o755) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    private func subfolder(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func touch(_ name: String, in directory: URL? = nil, _ text: String = "x") throws -> URL {
        let url = (directory ?? folder).appendingPathComponent(name)
        try text.write(to: url, atomically: false, encoding: .utf8)
        return url
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @MainActor
    private func waitUntil(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out waiting for \(what)"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: B01 — Shelf Undo moves only the file it moved

    func testShelfUndoLeavesADifferentFileThatTookTheName() async throws {
        let source = try subfolder("Source"), destination = try subfolder("Destination")
        let a = try touch("A.txt", in: source, "original")
        let result = await FilesFileActions.transfer([a], to: destination, move: true)
        let moved = try XCTUnwrap(result.done.first)
        XCTAssertNotNil(moved.identity, "the move records the file's device and inode")

        // The audit's steps: A is put away, and another file named A takes its place.
        try FileManager.default.moveItem(at: moved.to, to: folder.appendingPathComponent("kept A.txt"))
        try "someone else's".write(to: moved.to, atomically: false, encoding: .utf8)

        let back = await FilesFileActions.moveBack(result.done)
        XCTAssertTrue(back.done.isEmpty, "\(back)")
        XCTAssertEqual(back.failures.count, 1)
        XCTAssertTrue(back.failures.first?.reason.contains("different file") == true, "\(back.failures)")
        XCTAssertEqual(text(moved.to), "someone else's", "the other file stays where it is")
        XCTAssertFalse(exists(a), "nothing took A's old place")
    }

    func testShelfUndoRestoresParentBeforeChild() async throws {
        let parent = try subfolder("Parent"), destination = try subfolder("Destination")
        let child = try touch("메모.txt", in: parent, "original")
        let moved = await FilesFileActions.transfer([child, parent], to: destination, move: true)
        XCTAssertEqual(moved.done.count, 2)
        let back = await FilesFileActions.moveBack(moved.done)
        XCTAssertTrue(back.failures.isEmpty, "\(back.failures)")
        XCTAssertEqual(text(child), "original")
    }

    func testShelfUndoSkipsChildWhenParentWasReplaced() async throws {
        let parent = try subfolder("Parent"), destination = try subfolder("Destination")
        let child = try touch("child.txt", in: parent)
        let moved = await FilesFileActions.transfer([child, parent], to: destination, move: true)
        XCTAssertEqual(moved.done.count, 2)
        _ = try subfolder("Parent")
        let back = await FilesFileActions.moveBack(moved.done)
        XCTAssertEqual(back.failures.count, 2)
        XCTAssertFalse(exists(child))
        XCTAssertTrue(exists(destination.appendingPathComponent("child.txt")))
    }

    func testShelfUndoStillMovesTheSameFileBack() async throws {
        let source = try subfolder("Source"), destination = try subfolder("Destination")
        let a = try touch("A.txt", in: source, "original")
        let result = await FilesFileActions.transfer([a], to: destination, move: true)
        let moved = try XCTUnwrap(result.done.first)
        // Edited in place: the same file, so Undo still takes it back.
        let handle = try FileHandle(forWritingTo: moved.to)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" + edit".utf8))
        try handle.close()

        let back = await FilesFileActions.moveBack(result.done)
        XCTAssertEqual(back.done.count, 1, "\(back.failures)")
        XCTAssertEqual(text(a), "original + edit")
        XCTAssertFalse(exists(moved.to))
    }

    // MARK: B10 — a partial Shelf action keeps Undo for what worked

    @MainActor
    func testShelfMoveThatPartlyFailsKeepsUndoForTheFilesThatMoved() async throws {
        let source = try subfolder("Source"), destination = try subfolder("Destination")
        let store = FilesShelfStore(directory: folder)
        let controller = FilesShelfPanelController(store: store)
        let a = try touch("a.txt", in: source), b = try touch("b.txt", in: source)
        let items = store.add([a, b])
        try FileManager.default.removeItem(at: b)   // b can't move

        controller.runTransfer(items, to: destination, move: true)
        try await waitUntil("the move") { controller.model.progress == nil && controller.model.message != nil }
        let message = try XCTUnwrap(controller.model.message)
        XCTAssertEqual(message.tone, .danger)
        XCTAssertTrue(message.text.hasPrefix("Moved 1 of 2 items to Destination."), message.text)
        XCTAssertTrue(message.text.contains("“b.txt”"), message.text)
        XCTAssertEqual(message.undoTitle, "Undo", "before 7.2.3 a failure dropped the Undo of a.txt")
        XCTAssertEqual(store.items(Set([items[0].id])).first?.path,
                       FilesPath.key(destination.appendingPathComponent("a.txt").path))

        controller.model.undo?()
        try await waitUntil("the undo") { controller.model.message?.text == "Moved 1 item back" }
        XCTAssertTrue(exists(a))
        XCTAssertEqual(store.items(Set([items[0].id])).first?.path, FilesPath.key(a.path))
    }

    @MainActor
    func testShelfUndoThatCantMoveBackSaysWhereTheFileIs() async throws {
        let source = try subfolder("Source"), destination = try subfolder("Destination")
        let store = FilesShelfStore(directory: folder)
        let controller = FilesShelfPanelController(store: store)
        let a = try touch("a.txt", in: source, "moved")
        let items = store.add([a])
        controller.runTransfer(items, to: destination, move: true)
        try await waitUntil("the move") { controller.model.message?.undoTitle == "Undo" }

        _ = try touch("a.txt", in: source, "new")   // a's old place is taken
        controller.model.undo?()
        try await waitUntil("the undo") { controller.model.message?.tone == .danger }
        let text = try XCTUnwrap(controller.model.message?.text)
        XCTAssertTrue(text.contains("is back in its old folder"), text)
        XCTAssertTrue(text.hasSuffix("It's still in Destination"), text)
        XCTAssertEqual(store.items.first?.path, FilesPath.key(destination.appendingPathComponent("a.txt").path),
                       "the shelf item still names the file where it is")
    }

    @MainActor
    func testTransferMessages() {
        let moved = FilesTransfer.Move(from: URL(fileURLWithPath: "/a/x"), to: URL(fileURLWithPath: "/b/x"))
        let failed = FilesTransfer.Failure(url: URL(fileURLWithPath: "/a/y"), reason: "it no longer exists")
        XCTAssertEqual(FilesShelfPanelController.transferMessage(FilesTransfer(done: [moved]), move: true, total: 1, folderName: "B").text,
                       "Moved 1 item to B")
        let partial = FilesShelfPanelController.transferMessage(FilesTransfer(done: [moved], failures: [failed, failed]),
                                                                move: false, total: 3, folderName: "B")
        XCTAssertEqual(partial.text, "Copied 1 of 3 items to B. Couldn't copy “y” (and 1 more) because it no longer exists")
        XCTAssertEqual(partial.tone, .danger)
        XCTAssertEqual(FilesShelfPanelController.transferMessage(FilesTransfer(failures: [failed]), move: true, total: 1, folderName: "B").text,
                       "Couldn't move “y” because it no longer exists")
    }

    /// Undo of a removal brings received files out of the Trash. One that
    /// can't come back is named where it is; the rest come back as before.
    func testShelfUndoOfARemovalKeepsTrackOfFilesLeftInTheTrash() async throws {
        let received = try subfolder("Received"), trash = try subfolder("Trash")
        let r1 = try touch("r1.png", in: received), r2 = try touch("r2.png", in: received)
        let items = [r1, r2].map { FilesShelfItem(path: FilesPath.key($0.path), added: Date(), received: true) }
        let removed = items.enumerated().map { (index: $0.offset, item: $0.element) }
        // A stand-in Trash: the tests never touch the real one.
        var trashed: [FilesTransfer.Move] = []
        for url in [r1, r2] {
            let place = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: place)
            trashed.append(.init(from: url, to: place, identity: FolderRulesSafety.identity(place)))
        }
        _ = try touch("r2.png", in: received, "a new r2")

        let back = await FilesFileActions.moveBack(trashed)
        XCTAssertEqual(back.done.count, 1)
        XCTAssertEqual(back.failures.count, 1)
        let restored = FilesShelfPanelController.itemsToRestore(removed, trashed: trashed, putBack: back)
        XCTAssertEqual(restored.map(\.item.path), [FilesPath.key(r1.path), FilesPath.key(trash.appendingPathComponent("r2.png").path)],
                       "r2's item names the file in the Trash, not the new r2")
        XCTAssertEqual(restored.map(\.item.id), items.map(\.id))

        try FileManager.default.removeItem(at: trash.appendingPathComponent("r2.png"))
        XCTAssertEqual(FilesShelfPanelController.itemsToRestore(removed, trashed: trashed, putBack: back).map(\.item.id), [items[0].id],
                       "an item whose file is gone stays off")
    }

    func testShelfRemovalLookupPreservesFirstMatchOrderAndLiveIdentity() throws {
        let source = try touch("source"), alias = folder.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        XCTAssertEqual(FilesPath.key(alias.path), FilesPath.key(source.path))
        let kept = try touch("kept"), back = try touch("restored")
        let replaced = try touch("different"), unknown = try touch("unknown"), unrelated = try touch("unrelated")
        let firstID = try XCTUnwrap(FolderRulesSafety.identity(kept))
        let done = folder.appendingPathComponent("done")
        let missing = folder.appendingPathComponent("missing"), changed = folder.appendingPathComponent("changed")
        let unchecked = folder.appendingPathComponent("unchecked")
        let moved: [FilesTransfer.Move] = [
            .init(from: alias, to: kept, identity: firstID),
            .init(from: source, to: back), // the earlier equivalent source wins
            .init(from: done, to: back),
            .init(from: missing, to: folder.appendingPathComponent("gone")),
            .init(from: changed, to: replaced, identity: firstID),
            .init(from: unchecked, to: unknown, identity: nil)
        ]
        let receipt = FilesTransfer.Move(from: back, to: done)
        let result = FilesTransfer(done: [receipt, receipt])
        let rows = [done, source, unrelated, alias, missing, changed, unchecked].enumerated().map {
            (index: 20 - $0.offset, item: FilesShelfItem(path: $0.element.path, added: Date(), received: $0.offset != 2))
        }
        let batch = FilesShelfPanelController.itemsToRestore(rows, trashed: moved, putBack: result)
        let singles = rows.flatMap { FilesShelfPanelController.itemsToRestore([$0], trashed: moved, putBack: result) }
        XCTAssertEqual(batch.map(\.index), [20, 19, 18, 17, 14])
        XCTAssertEqual(batch.map(\.item.id), [0, 1, 2, 3, 6].map { rows[$0].item.id })
        XCTAssertEqual(batch.map(\.item.path), [done.path, FilesPath.key(kept.path), unrelated.path,
                                              FilesPath.key(kept.path), FilesPath.key(unknown.path)])
        XCTAssertEqual(batch.map(\.item), singles.map(\.item))
        XCTAssertEqual(batch.map(\.index), singles.map(\.index))
        XCTAssertEqual(FilesShelfPanelController.itemsToRestore(rows, trashed: [], putBack: result).map(\.item),
                       rows.map(\.item))
        XCTAssertTrue(FilesShelfPanelController.itemsToRestore([], trashed: moved, putBack: result).isEmpty)
    }

    /// Already-canonical, inert URLs isolate the number of path resolutions.
    /// No system Trash, real file metadata, timers or original quadratic runs.
    func testLargeShelfRemovalUndoResolvesAtMostFourKeysPerReturnedRow() {
        let time = Date(timeIntervalSince1970: 1)
        for count in [1_000, 10_000, 50_000] {
            let moves: [FilesTransfer.Move] = (0..<count).map { i in
                .init(from: URL(fileURLWithPath: "/AOM-Test/Received/\(i)", isDirectory: false),
                      to: URL(fileURLWithPath: "/AOM-Test/Trash/\(i)", isDirectory: false))
            }
            let rows = moves.reversed().enumerated().map {
                (index: $0.offset * 2, item: FilesShelfItem(path: $0.element.from.path, added: time, received: true))
            }
            let returned = FilesTransfer(done: moves.map { .init(from: $0.to, to: $0.from) })
            var calls = 0
            let restored = FilesShelfPanelController.itemsToRestore(rows, trashed: moves, putBack: returned) {
                calls += 1
                return $0
            }
            XCTAssertTrue(restored.elementsEqual(rows) { $0.index == $1.index && $0.item == $1.item })
            XCTAssertLessThanOrEqual(calls, 4 * count)
            print("SHELF_UNDO_KEYS n=\(count) restored=\(restored.count) pathKeyCalls=\(calls)")
        }
    }

    // MARK: B06 — Convert Video reports a failed export

    /// A real ten-frame H.264 movie.
    private func makeMovie(_ name: String) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame * 20), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    func testConvertVideoToAFolderItCantWriteFails() async throws {
        let movie = try await makeMovie("clip.mov")
        let locked = try subfolder("Locked")
        XCTAssertEqual(chmod(locked.path, 0o555), 0)
        let destination = locked.appendingPathComponent("clip.mp4")
        do {
            try await MacMagicSystemToolService.shared.convertVideo(url: movie, to: destination)
            XCTFail("an export that wrote nothing was reported as converted")
        } catch {}
        XCTAssertFalse(exists(destination))
    }

    func testConvertVideoOfAFileThatIsNoVideoFailsAndLeavesNothing() async throws {
        let fake = try touch("fake.mov", "not a movie")
        let destination = folder.appendingPathComponent("fake.mp4")
        do {
            try await MacMagicSystemToolService.shared.convertVideo(url: fake, to: destination)
            XCTFail("a file with no video was reported as converted")
        } catch {}
        XCTAssertFalse(exists(destination))
    }

    // MARK: B08 — an unreadable Focus file is kept, never replaced

    @MainActor
    func testUnreadableFocusListsAndActivityAreSetAsideToo() throws {
        let directory = try subfolder("Focus")
        let damaged = Data("not json".utf8)
        try damaged.write(to: directory.appendingPathComponent(FocusListsStore.fileName))
        try damaged.write(to: directory.appendingPathComponent(FocusActivityStore.fileName))

        let lists = FocusListsStore(directory: directory)
        let activity = FocusActivityStore(directory: directory)
        let listsCopy = try XCTUnwrap(lists.problem?.file), activityCopy = try XCTUnwrap(activity.problem?.file)
        lists.addIdleRule(for: FocusAppRef(bundleID: "com.example.chat", name: "Chat"))
        activity.clear()
        FocusStorage.flush()
        XCTAssertEqual(try Data(contentsOf: listsCopy), damaged)
        XCTAssertEqual(try Data(contentsOf: activityCopy), damaged)
        XCTAssertEqual(FocusListsStore(directory: directory).lists.idleRules.map(\.bundleID), ["com.example.chat"])
    }

    // MARK: B09 — AI chat writes in order, the newest state last

    private func record(_ title: String, size: Int = 1) -> AOMAIChatHistory.Record {
        AOMAIChatHistory.Record(id: UUID(), title: title, date: Date(), model: nil,
                                messages: [.init(role: "user", text: title),
                                           .init(role: "assistant", text: String(repeating: "answer ", count: size))])
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        func add(_ value: Int) { lock.withLock { values.append(value) } }
        var all: [Int] { lock.withLock { values } }
    }

    @MainActor
    func testDeletedChatStaysDeletedWhenAnEarlierSaveIsSlow() throws {
        let url = folder.appendingPathComponent("AI/chats.json")
        let history = AOMAIChatHistory(url: url)
        let writer = try XCTUnwrap(history.writer)
        let keep = record("keep"), doomed = record("doomed", size: 50_000), later = record("later")
        let started = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        let calls = Calls()
        writer.beforeWrite = { generation in
            calls.add(generation)
            if generation == 2 { started.signal(); gate.wait() }
        }

        history.save(keep)                 // 1
        history.save(doomed)               // 2: the big list, held mid-write
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        history.delete(doomed.id)          // 3: superseded before it starts
        history.save(later)                // 4: the newest state
        gate.signal()
        history.flush()

        XCTAssertEqual(AOMAIChatHistory(url: url).records.map(\.id), [later.id, keep.id],
                       "before 7.2.3 the held save could finish last and bring the deleted chat back")
        XCTAssertFalse(calls.all.contains(3), "a write superseded before it started is skipped: \(calls.all)")
        XCTAssertEqual(calls.all.last, 4)
    }

    @MainActor
    func testChatHistoryDeleteIsTheLastWrite() throws {
        let url = folder.appendingPathComponent("AI/chats.json")
        let history = AOMAIChatHistory(url: url)
        let chats = (0..<20).map { record("chat \($0)", size: 2_000) }
        for chat in chats { history.save(chat) }
        history.delete(chats[19].id)
        history.flush()
        let reopened = AOMAIChatHistory(url: url)
        XCTAssertEqual(reopened.records.count, 19)
        XCTAssertFalse(reopened.records.contains { $0.id == chats[19].id })
    }
}

extension AOM723Tests {
    func testConvertedVideoKeepsAChangedDestination() async throws {
        let movie = try await makeMovie("clip.mov")
        let destination = try touch("result.mp4", "old")
        let slot = AOMFileSlot(destination)
        let replacement = Data("another movie".utf8)
        try replacement.write(to: destination, options: .atomic)
        do {
            try await MacMagicSystemToolService.shared.convertVideo(url: movie, over: slot, preset: AVAssetExportPresetHighestQuality)
            XCTFail("Replaced a different video")
        } catch let error as AOMFileSlot.Failure {
            XCTAssertEqual(error, .changed("result.mp4"))
        }
        XCTAssertEqual(try Data(contentsOf: destination), replacement)
    }
}
